import { intro, outro } from "@clack/prompts"
import { Effect } from "effect"
import { Commands } from "../commands"
import { Runtime } from "../../framework/runtime"

export default Runtime.handler(
  Commands.commands.upgrade,
  Effect.fn("cli.upgrade")(
    function* () {
      intro("Upgrade")
      // LingxiCode：企业内网离线版不联网升级，新版本由管理员统一分发。
      outro("LingxiCode 企业版由管理员统一升级，请联系管理员获取新版本。")
      return
      /* 上游原有的升级流程需要联网，LingxiCode 不使用，保留在此备查：
      const updater = yield* Updater.Service
      const method = Option.getOrUndefined(input.method) ?? (yield* updater.method())
      if (!method)
        return yield* Effect.fail(
          (yield* updater.managed(Option.getOrUndefined(input.target))) ??
            new Error("Could not detect the installation method. Pass --method to choose how to upgrade OpenCode."),
        )

      log.info(`Using method: ${method}`)
      const target = Option.getOrUndefined(input.target) ?? (yield* updater.latest(method))
      const version = target.trim().replace(/^v/, "")
      if (version === OPENCODE_VERSION) {
        log.warn(`OpenCode upgrade skipped: ${version} is already installed`)
        outro("Done")
        return
      }

      log.info(`From ${OPENCODE_VERSION} → ${version}`)
      const progress = spinner()
      progress.start("Upgrading...")
      yield* updater.upgrade(method, target).pipe(
        Effect.tap(() => Effect.sync(() => progress.stop("Upgrade complete"))),
        Effect.tapCause(() => Effect.sync(() => progress.stop("Upgrade failed", 1))),
      )
      outro("Done")

      上面的流程之外，上游还有一段错误处理，以及为它服务的三个辅助函数
      （formatUpgradeError、field、wrap），在基线版本 4e517ca4 的同名文件中。
      */
    },
  ),
)
