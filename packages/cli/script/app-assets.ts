import { $ } from "bun"
import { existsSync } from "node:fs"
import { rm } from "node:fs/promises"
import path from "node:path"
import { promisify } from "node:util"
import { brotliCompress, constants } from "node:zlib"
import { AppArchive } from "../src/app-archive"
import { collectFiles } from "./files"

type AppFile = readonly [key: string, body: Buffer]
// 压缩结果对应的版本号、通道和网页界面内容的指纹
type ArchiveRecord = { channel: string; version: string; fingerprint: string }

// LingxiCode 新增：网页界面的复用机制。
// 上游每次构建都会重新编译并压缩网页界面，在本机合计约四分钟。这里做了两项调整：
// 1. 压缩：网页界面的内容没有变化时，直接使用已有的压缩结果，不再重复压缩。这一项默认启用。
// 2. 编译：默认每次都重新编译；带 --reuse-web-ui 时，已有有效的编译结果就不再编译。
// 判断已有的编译结果是否有效，看三件事：上次是否正常完成、版本号和通道是否一致、内容是否完整。
// 为此，压缩结果写入成功之后会生成一份记录文件（压缩结果的文件名加 .json），保存版本号、通道和
// 所有文件内容的指纹。编译没有正常完成时，不会走到写记录这一步。
// 没有传入 archivePath 的调用保持上游的行为：每次都编译并压缩，不使用记录文件。
async function readAppFiles(dist: string): Promise<AppFile[]> {
  if (!existsSync(dist)) return []
  const keys = (await collectFiles(dist))
    .map((key) => key.replaceAll(path.sep, "/"))
    .filter((key) => !key.endsWith(".map"))
    .toSorted()
  return Promise.all(
    keys.map(async (key) => {
      const body = Buffer.from(await Bun.file(path.join(dist, key)).arrayBuffer())
      return [key, body] as const
    }),
  )
}

// 指纹覆盖所有会进入压缩结果的文件：文件名带内容哈希的资源，以及文件名不带哈希的入口文件等。
function fingerprint(files: ReadonlyArray<AppFile>) {
  const hash = new Bun.CryptoHasher("sha256")
  for (const [key, body] of files) hash.update(key).update("\0").update(body).update("\0")
  return hash.digest("hex")
}

// 读取记录文件。文件不存在或内容损坏时返回 undefined，此时按没有记录处理，重新压缩。
async function readRecord(file: string): Promise<ArchiveRecord | undefined> {
  const text = await Bun.file(file).text().catch(() => undefined)
  if (!text) return
  try {
    const record = JSON.parse(text)
    if (
      typeof record?.channel === "string" &&
      typeof record?.version === "string" &&
      typeof record?.fingerprint === "string"
    ) {
      return record
    }
  } catch {
    // 内容不是有效的记录，按没有记录处理
  }
  return
}

type Options = { skipBuild?: boolean; reuseBuild?: boolean; archivePath?: string }

// 两种调用方式：
// - 传入 archivePath：压缩结果写入这个位置，内容没有变化时直接使用已有的压缩结果，不返回数据
// - 不传入 archivePath：每次都编译并压缩，返回压缩结果，与上游的行为一致
export async function buildAppArchive(
  channel: string,
  version: string,
  options: Options & { archivePath: string },
): Promise<undefined>
export async function buildAppArchive(channel: string, version: string, options?: Options): Promise<Uint8Array>
export async function buildAppArchive(
  channel: string,
  version: string,
  options?: Options,
): Promise<Uint8Array | undefined> {
  if (options?.skipBuild) {
    const empty = AppArchive.encode([])
    // 上游的做法是写入一份空的网页界面。这里同时删除记录文件，
    // 避免之后把这份空内容当成可以复用的压缩结果。
    if (options.archivePath) {
      await Bun.write(options.archivePath, empty)
      await rm(`${options.archivePath}.json`, { force: true })
    }
    return empty
  }
  const root = path.resolve(import.meta.dirname, "../../app")
  const dist = path.join(root, "dist")
  const archivePath = options?.archivePath
  const recordPath = archivePath ? `${archivePath}.json` : undefined
  const record = recordPath ? await readRecord(recordPath) : undefined
  const sameRelease = record?.channel === channel && record?.version === version

  let files: AppFile[] | undefined
  if (options?.reuseBuild && record && sameRelease) {
    files = await readAppFiles(dist)
    if (files.length === 0 || fingerprint(files) !== record.fingerprint) files = undefined
    else console.log("  LingxiCode：网页界面没有变化，跳过编译")
  }
  if (!files) {
    if (options?.reuseBuild) {
      console.log("  LingxiCode：已有的网页界面编译结果不可用（首次构建，或版本号、内容有变化），重新编译")
    }
    await $`bun run build`.cwd(root).env({
      ...process.env,
      OPENCODE_CHANNEL: channel,
      VITE_OPENCODE_SERVER_MODE: "origin",
      VITE_OPENCODE_VERSION: version,
    })
    files = await readAppFiles(dist)
  }
  const current = fingerprint(files)

  if (archivePath && record && sameRelease && record.fingerprint === current) {
    if (await Bun.file(archivePath).exists()) {
      console.log("  LingxiCode：网页界面没有变化，使用已有的压缩结果")
      return
    }
  }
  console.log("  LingxiCode：正在压缩网页界面，需要几分钟")
  const archive = AppArchive.encode(
    await Promise.all(
      files.map(async ([key, body]) => {
        // Independent entries let the server materialize only assets the browser requests.
        return [key, await compress(body, channel)] as const
      }),
    ),
  )
  if (archivePath) {
    await Bun.write(archivePath, archive)
    const next: ArchiveRecord = { channel, version, fingerprint: current }
    await Bun.write(`${archivePath}.json`, JSON.stringify(next))
    return
  }
  return archive
}

// The assets compress once per release, so they take brotli's best quality: about 11% smaller than quality 6 for the
// web UI. Each runs on the thread pool, which keeps the build to about a minute. Beta builds on every push and only
// bundles the CLI into the desktop app, so it keeps quality 6, which takes a few seconds.
function compress(body: Buffer, channel: string) {
  return promisify(brotliCompress)(body, {
    params: {
      [constants.BROTLI_PARAM_QUALITY]: channel === "beta" ? 6 : 11,
      [constants.BROTLI_PARAM_SIZE_HINT]: body.length,
    },
  })
}
