import { access, unlink } from "node:fs/promises"
import http from "node:http"
import { delimiter, dirname, join } from "node:path"
import { getCACertificates, setDefaultCACertificates } from "node:tls"
import { app, shell } from "electron"
import { Effect, Path } from "effect"
import { dedicatedState } from "./configure"
import { APP_USER_MODEL_ID } from "../constants"
import { isCollidingDevShortcut } from "../identity"
import { DesktopPaths } from "../paths"
import { getUserShell, loadShellEnv } from "../service/shell-env"
import { registerRendererProtocol, setDockIcon, setProtocolReporter } from "../windows"
import { scoped } from "../native/logging"
import { applySpellcheck, spellcheckMenuItems } from "../native/spellcheck"
import { nativeT } from "../native/translations"

// electron-context-menu attaches to every existing and future window, so it can load once the first
// window is up instead of holding up startup with its dependency tree.
export const installContextMenu = Effect.gen(function* () {
  const { default: contextMenu } = yield* Effect.promise(() => import("electron-context-menu"))
  contextMenu({
    showSaveImageAs: true,
    showLookUpSelection: false,
    showSearchWithGoogle: false,
    // Getters, because electron-context-menu reads the labels each time the menu opens.
    labels: {
      get cut() {
        return nativeT("desktop.menu.cut")
      },
      get copy() {
        return nativeT("desktop.menu.copy")
      },
      get paste() {
        return nativeT("desktop.menu.paste")
      },
      get selectAll() {
        return nativeT("desktop.menu.selectAll")
      },
    },
    append: (_actions, params) => (params.isEditable ? spellcheckMenuItems() : []),
  })
})

export const prepareApplicationEnvironment = Effect.gen(function* () {
  yield* loadSystemCertificates
  yield* loadProxyEnvironment
})

export const preferApplicationEnvironment = Effect.gen(function* () {
  const shell = process.platform === "win32" ? null : getUserShell()
  const shellEnv = shell ? yield* loadShellEnv(shell) : null
  yield* Effect.sync(() => {
    // LingxiCode：专用状态目录由 configureApplication() 设置，这里保留它（见该函数中的说明）。
    if (!shellEnv?.XDG_STATE_HOME && process.env.XDG_STATE_HOME !== dedicatedState())
      delete process.env.XDG_STATE_HOME
    Object.assign(process.env, {
      ...shellEnv,
      OPENCODE_EXPERIMENTAL_ICON_DISCOVERY: "true",
      OPENCODE_EXPERIMENTAL_FILEWATCHER: "true",
      OPENCODE_CLIENT: "desktop",
      // LingxiCode：企业内网离线版需要的环境变量，仅打包版本设置。
      ...(app.isPackaged ? enterpriseEnvironment() : {}),
    })
  })
})

// LingxiCode：企业内网离线版需要的环境变量，与命令行版启动脚本（lingxicode.bat）设置的相同。
// 桌面版启动命令行程序时把这些变量原样传给它，使用者不需要做任何设置。
// - OPENCODE_CONFIG_DIR：配置目录，即应用包顶层的 config 目录。企业配置，以及将来的代理、命令、技能、
//   插件都放在这里，命令行程序会自动加载。
// - OPENCODE_PARSERS_DIR：语法解析器目录（resources\parsers）。
// - PATH：开头加上 resources\bin，命令行程序由此找到文件搜索工具，不再尝试联网下载。
// - OPENCODE_DISABLE_*：禁止自动更新、联网获取模型列表、显示免费模型。
// - NPM_CONFIG_*：禁止联网安装依赖。
function enterpriseEnvironment(): Record<string, string> {
  const resources = process.resourcesPath
  const environment: Record<string, string> = {
    OPENCODE_CONFIG_DIR: join(dirname(process.execPath), "config"),
    OPENCODE_PARSERS_DIR: join(resources, "parsers"),
    PATH: [join(resources, "bin"), process.env.PATH ?? ""].filter(Boolean).join(delimiter),
    OPENCODE_DISABLE_AUTOUPDATE: "true",
    OPENCODE_DISABLE_MODELS_FETCH: "true",
    OPENCODE_DISABLE_FREE_MODELS: "1",
    NPM_CONFIG_FETCH_RETRIES: "0",
  }

  // 与启动脚本一致：这两个变量在已经设置时，保留使用者原有的设置。
  if (process.env.NPM_CONFIG_OFFLINE === undefined) environment.NPM_CONFIG_OFFLINE = "true"
  if (process.env.NPM_CONFIG_AUDIT === undefined) environment.NPM_CONFIG_AUDIT = "false"

  return environment
}

export const prepareDesktop = Effect.gen(function* () {
  const path = yield* Path.Path
  const paths = yield* DesktopPaths.resolve

  if (app.isPackaged || process.env.OPENCODE_DESKTOP_DISABLE_PROTOCOL_REGISTRATION !== "1")
    app.setAsDefaultProtocolClient("opencode")
  const runFork = Effect.runForkWith(yield* Effect.context())
  setProtocolReporter((level, message, data) =>
    runFork(scoped("protocol", level === "error" ? Effect.logError(message, data) : Effect.logWarning(message, data))),
  )
  registerRendererProtocol(paths.rendererRoot)
  setDockIcon(path, paths)
  applySpellcheck()
  yield* removeCollidingDevShortcut
})

// Earlier unpackaged dev runs shared `ai.opencode.desktop.dev`, so Electron's Windows toast
// activator wrote a Start Menu `Electron.lnk` that shadows the installed OpenCode Dev shortcut and
// routes notification clicks to bare `electron.exe`. Remove it if it still claims this channel's AUMID.
const removeCollidingDevShortcut = Effect.gen(function* () {
  if (process.platform !== "win32" || !app.isPackaged) return

  const path = yield* Path.Path

  const shortcutPath = path.join(
    app.getPath("appData"),
    "Microsoft",
    "Windows",
    "Start Menu",
    "Programs",
    "Electron.lnk",
  )

  const exists = yield* Effect.tryPromise(() => access(shortcutPath)).pipe(
    Effect.as(true),
    Effect.orElseSucceed(() => false),
  )

  if (!exists) return

  const shortcut = yield* Effect.try(() => shell.readShortcutLink(shortcutPath)).pipe(
    Effect.orElseSucceed(() => undefined),
  )

  if (!shortcut || !isCollidingDevShortcut(shortcut, APP_USER_MODEL_ID, process.execPath)) return

  yield* Effect.tryPromise(() => unlink(shortcutPath)).pipe(
    Effect.andThen(
      Effect.logInfo("removed colliding Electron Start Menu shortcut", {
        shortcutPath,
        target: shortcut.target,
        appUserModelID: APP_USER_MODEL_ID,
      }),
    ),
    Effect.catch((error) => Effect.logWarning("failed to remove colliding Electron Start Menu shortcut", { error })),
  )
})

export const loadProxyEnvironment = Effect.gen(function* () {
  yield* Effect.try(() => {
    ensureLoopbackNoProxy()
    // SAFETY: Electron 41.2 ships a Node with http.setGlobalProxyFromEnv, which the current @types/node lacks.
    const proxyAwareHttp = http as typeof http & { setGlobalProxyFromEnv(): void }
    proxyAwareHttp.setGlobalProxyFromEnv()
  }).pipe(Effect.catch((error) => Effect.logWarning("failed to load proxy environment", { error })))
})

const loadSystemCertificates = Effect.try({
  try: () => {
    setDefaultCACertificates([...new Set([...getCACertificates("default"), ...getCACertificates("system")])])
  },
  catch: (error) => error,
}).pipe(Effect.catch((error) => Effect.logWarning("failed to load system certificates", { error })))

// Bun reads lowercase `no_proxy` alone whenever it is set, so both spellings get the same merged list.
function ensureLoopbackNoProxy() {
  const noProxy = [
    ...new Set(
      [process.env.NO_PROXY, process.env.no_proxy, "127.0.0.1,localhost,::1"].flatMap((value) =>
        (value ?? "").split(",").flatMap((entry) => entry.trim() || []),
      ),
    ),
  ].join(",")

  process.env.NO_PROXY = noProxy
  process.env.no_proxy = noProxy
}
