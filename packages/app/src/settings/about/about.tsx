import { createEffect, createMemo, createSignal, onCleanup, untrack } from "solid-js"
import { writeClipboard } from "@opencode/session-ui/copy"
import { Dialog, DialogBody, DialogHeader, DialogTitleGroup } from "@opencode/ui/dialog"
import { useDialog } from "@opencode/ui/context/dialog"
import { Logo } from "@opencode/ui/logo"
import { Tooltip } from "@opencode/ui/tooltip"
import { useLanguage } from "@/runtime/i18n/language"
import { usePlatform } from "@/runtime/platform/platform"
import { showToast } from "@/shell/notifications/toast"
import { MIT_LICENSE_NOTICE, MIT_LICENSE_TEXT } from "./license"
import {
  INITIAL_ABOUT_COPY_STATE,
  selectAboutCopyView,
  transitionAboutCopy,
  type AboutCopyEffect,
  type AboutCopyEvent,
} from "./machine"

// LingxiCode：企业内网离线版的“关于”页面。上游的页面展示作者名单、插图作者、首次发布
// 的地点、网站、商标声明等介绍性内容；精简为图标、名称、版本号、来源说明，以及 MIT
// 许可证要求的版权声明和许可全文（见 license.ts）。第三方软件的声明入口保留，它们的
// 许可证要求分发时附带声明，目前通过那个对话框提供。
export function SettingsAbout(props: { active: boolean }) {
  const language = useLanguage()
  const platform = usePlatform()
  const dialog = useDialog()
  const [copyState, setCopyState] = createSignal(INITIAL_ABOUT_COPY_STATE)
  const copy = createMemo(() => selectAboutCopyView(copyState()))
  const version = () => platform.version ?? language.t("settings.about.devVersion")
  const versionLabel = () => language.t("settings.about.version", { version: version() })
  let copyTimer: ReturnType<typeof setTimeout> | undefined

  const dispatchCopy = (event: AboutCopyEvent) =>
    untrack(() => {
      const previous = copyState()
      const next = transitionAboutCopy(previous, event)

      if (next.state !== previous) setCopyState(next.state)
      next.effects.forEach(runCopyEffect)
    })

  function runCopyEffect(effect: AboutCopyEffect) {
    if (effect.type === "timer.clear") return clearTimeout(copyTimer)

    if (effect.type === "timer.schedule") {
      clearTimeout(copyTimer)
      copyTimer = setTimeout(() => dispatchCopy({ type: effect.event, attempt: effect.attempt }), effect.delayMs)

      return
    }

    if (effect.type === "toast.failed")
      return showToast({ variant: "error", title: language.t("settings.about.copyVersionFailed") })

    const attempt = effect.attempt
    // Plain-HTTP LAN origins have no `navigator.clipboard`; `writeClipboard` falls back to a selected textarea there.
    void Promise.try(() =>
      platform.writeClipboardText ? platform.writeClipboardText(effect.text).then(() => true) : writeClipboard(effect.text),
    ).then(
      (written) => dispatchCopy({ type: written ? "copy.succeeded" : "copy.failed", attempt }),
      () => dispatchCopy({ type: "copy.failed", attempt }),
    )
  }

  createEffect(() => {
    if (!props.active) dispatchCopy({ type: "hidden" })
  })
  onCleanup(() => dispatchCopy({ type: "disposed" }))

  const showLicense = () => {
    void dialog.show(() => (
      <Dialog size="large">
        <DialogHeader>
          <DialogTitleGroup title="MIT License" description={MIT_LICENSE_NOTICE} />
        </DialogHeader>
        <DialogBody>
          <div class="settings-notices-scroll" data-scrollable>
            <div class="settings-notices">
              <pre>{MIT_LICENSE_TEXT}</pre>
            </div>
          </div>
        </DialogBody>
      </Dialog>
    ))
  }

  const showNotices = async () => {
    // The license texts load only when someone reads them.
    const loaded = await import("./notices/dialog").catch(() => undefined)

    if (!loaded) {
      showToast({ variant: "error", title: language.t("settings.about.notices.loadFailed") })

      return
    }

    void dialog.show(() => <loaded.default />)
  }

  return (
    <div class="settings-about-content">
      <div class="settings-about-version-line">
        <Tooltip
          value={language.t(copy().copied ? "common.copied" : "ui.message.copy")}
          placement="top"
          forceOpen={copy().forceOpen}
        >
          <button
            type="button"
            class="settings-about-version"
            disabled={copy().disabled}
            aria-label={language.t(copy().copied ? "common.copied" : "ui.message.copy")}
            onClick={() => dispatchCopy({ type: "copy.requested", text: versionLabel() })}
          >
            <span>
              {language.rich("settings.about.version", {
                version: <bdi dir="ltr">{version()}</bdi>,
              })}
            </span>
          </button>
        </Tooltip>
      </div>

      <Logo class="settings-about-logo" />

      <p>{language.t("settings.about.basedOn")}</p>

      <p class="settings-about-faint">
        <bdi dir="ltr">{MIT_LICENSE_NOTICE}</bdi>
      </p>

      <div class="settings-about-details">
        <p>
          {/* 许可名称按原文显示，不翻译 */}
          <button type="button" class="settings-about-link" onClick={showLicense}>
            MIT License
          </button>
        </p>
        <p>
          <button type="button" class="settings-about-link" onClick={() => void showNotices()}>
            {language.t("settings.about.notices.title")}
          </button>
        </p>
      </div>
    </div>
  )
}
