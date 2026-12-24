import { randomUUID } from "node:crypto"
import { mkdirSync, rmSync } from "node:fs"
import { enableCompileCache } from "node:module"
import { homedir, tmpdir } from "node:os"
import path from "node:path"
import { app } from "electron"
import { debugBuild, memoryLogInterval } from "@opencode/gui-plugins/debug/options"
import { APP_ID, APP_NAME, APP_USER_MODEL_ID, CHANNEL } from "../constants"
import { debuggingSwitches } from "../diagnostics/options"
import { applySmoothScrolling } from "../native/smooth-scrolling"

const testOnboarding = process.env.OPENCODE_TEST_ONBOARDING === "1"

const jsCallStackFeature = "DocumentPolicyIncludeJSCallStacksInCrashReports"

// LingxiCode：configureApplication() 为打包版本设置的专用状态目录，见该函数中的说明。
let dedicatedStateHome: string | undefined

/** LingxiCode：后台服务的登记文件所在的状态目录；未打包运行和测试模式下为 undefined。 */
export function dedicatedState() {
  return dedicatedStateHome
}

// Runs synchronously from the entry module, before Chromium is ready: command-line switches only
// take effect before ready, the single-instance lock is scoped to userData, and the early window
// needs userData to find the persisted window list and state.
export function configureApplication() {
  try {
    process.chdir(homedir())
  } catch {}

  process.env.OPENCODE_DISABLE_EMBEDDED_WEB_UI = "true"

  app.setName(APP_NAME)
  app.setAppUserModelId(APP_USER_MODEL_ID)
  app.commandLine.appendSwitch("proxy-bypass-list", "<-loopback>")
  const features = app.commandLine.getSwitchValue("enable-features")
  app.commandLine.appendSwitch("enable-features", features ? `${jsCallStackFeature},${features}` : jsCallStackFeature)

  const build = { packaged: app.isPackaged, channel: CHANNEL }

  const debug = debuggingSwitches(build, process.env.OPENCODE_DESKTOP_REMOTE_DEBUGGING_PORT,
    app.commandLine.hasSwitch("remote-debugging-port") ? app.commandLine.getSwitchValue("remote-debugging-port") : undefined,
    app.commandLine.hasSwitch("remote-debugging-pipe"))

  for (const name of ["remote-debugging-port", "remote-debugging-pipe", "remote-debugging-address"]) app.commandLine.removeSwitch(name)

  if (debug.pipe) app.commandLine.appendSwitch("remote-debugging-pipe")

  if (debug.port !== undefined) {
    app.commandLine.appendSwitch("remote-debugging-port", debug.port)
    app.commandLine.appendSwitch("remote-debugging-address", "127.0.0.1")
  }

  // Precise heap sizes need a launch switch. The debug bar's toggle starts the log without one.
  if (debugBuild(build) && memoryLogInterval(process.env.OPENCODE_DESKTOP_MEMORY_LOG) !== undefined)
    app.commandLine.appendSwitch("enable-precise-memory-info")

  const testRoot = createTestRoot()
  const customUserData = debugBuild(build) && !testRoot ? process.env.OPENCODE_DESKTOP_USER_DATA : undefined
  app.setPath(
    "userData",
    customUserData ?? (testRoot ? path.join(testRoot, "desktop") : path.join(app.getPath("appData"), APP_ID)),
  )

  if (customUserData) {
    app.setPath("sessionData", path.join(customUserData, "session"))
  }

  // LingxiCode：企业内网离线版为后台服务使用专用的状态目录。
  // 上游把后台服务的登记文件放在所有 OpenCode 实例共用的位置（~/.local/state/opencode/service.json）。
  // 应用启动时，如果那里登记着一个版本相同的服务，就直接使用它，不再启动自己的命令行程序；
  // 而那个服务可能是别的程序（例如上游的桌面版）启动的，不会读取企业配置。
  // 这里把状态目录指向应用自己的数据目录，登记文件随之放在 %APPDATA%\ai.lingxicode.desktop\state 下，
  // 应用只会连接自己启动的服务。测试模式的状态目录由 createTestRoot() 指定，这里不作改动。
  if (!testRoot && app.isPackaged) {
    const state = path.join(app.getPath("userData"), "state")
    mkdirSync(state, { recursive: true })
    process.env.XDG_STATE_HOME = state
    dedicatedStateHome = state
  }

  // Reads the settings store, so it runs once userData is set.
  applySmoothScrolling()

  if (testRoot) {
    app.setPath("sessionData", path.join(testRoot, "session"))

    if (testOnboarding) app.setPath("documents", path.join(testRoot, "documents"))
  }

  // V8 bytecode for the main bundle survives between launches, like the renderer's code cache.
  enableCompileCache(path.join(app.getPath("userData"), "compile-cache"))
}

export function acquireApplicationLock() {
  if (app.requestSingleInstanceLock()) return true
  app.quit()

  return false
}

function createTestRoot() {
  const root = testOnboarding
    ? path.join(tmpdir(), `opencode-onboarding-${randomUUID()}`)
    : process.env.OPENCODE_DESKTOP_TEST_ROOT

  if (!root) return undefined

  if (testOnboarding) rmSync(root, { recursive: true, force: true })

  for (const dir of ["data", "config", "cache", "state", "desktop", "session", "documents"])
    mkdirSync(path.join(root, dir), { recursive: true })

  if (testOnboarding) process.env.OPENCODE_DB = ":memory:"

  process.env.XDG_DATA_HOME = path.join(root, "data")
  process.env.XDG_CONFIG_HOME = path.join(root, "config")
  process.env.XDG_CACHE_HOME = path.join(root, "cache")
  process.env.XDG_STATE_HOME = path.join(root, "state")

  return root
}
