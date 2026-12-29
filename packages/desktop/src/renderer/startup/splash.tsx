import { Splash } from "@opencode/ui/logo"
import { Logo } from "@opencode/ui/logo"
import type { Platform } from "@opencode/app/desktop"
import { onMount, Show } from "solid-js"
import "./splash.css"

export function LoadingSplash(props: {
  deep: boolean
  firstLaunch: boolean
  platform: Platform
  drawingPaused: boolean
  onDrawStart: () => void
  onDrawEnd: () => void
}) {
  onMount(() => {
    // LingxiCode：上游的首启动画面是 OpenCode 字标的手写描边动画，动画结束（onAnimationEnd）
    // 后才开始淡出、显示主界面，并且窗口需要在可见并获得焦点后才开始绘制。替换为 LingxiCode
    // 的静态标志后没有动画，挂载后立即依次发出开始与结束事件，让画面直接进入淡出流程。
    props.onDrawStart()
    props.onDrawEnd()
  })

  const titlebarHeight = () => {
    const zoom = props.platform.webviewZoom?.() ?? 1

    if (props.platform.os === "macos") return `max(36px, ${36 / zoom}px)`

    if (props.platform.os === "windows")
      return `max(36px, env(titlebar-area-height, ${44 / Math.min(Math.max(zoom, 0.25), 1)}px))`

    return "36px"
  }

  return (
    <Show
      when={props.firstLaunch}
      fallback={
        <div
          data-component="startup-splash"
          class="h-dvh w-screen flex flex-col items-center justify-center"
          classList={{
            "bg-v2-background-bg-deep": props.deep,
            "bg-v2-background-bg-base": !props.deep,
          }}
        >
          <Splash class="w-16 h-20 opacity-50 animate-pulse" />
        </div>
      }
    >
      <div
        data-component="first-launch-splash"
        data-drawing={props.drawingPaused ? "pending" : "running"}
        aria-hidden="true"
        class="h-dvh w-screen bg-v2-background-bg-base"
        style={{
          // Match the default session's titlebar, panel insets, and wordmark position.
          "padding-block-start": `calc(${titlebarHeight()} + ${props.platform.os === "windows" ? 1 : 8}px)`,
          "padding-block-end": "8px",
          "padding-inline": "32px",
        }}
      >
        <div class="relative size-full">
          <div class="absolute inset-x-0 top-[25.375%]">
            <div class="mx-auto w-full max-w-[720px]">
              {/* LingxiCode：淡色大字的标志（图形加 LINGXI CODE 字样），沿用上游首启动画面的位置和呈现。 */}
              <Logo class="mx-auto block w-4/5 text-v2-icon-icon-faint opacity-50" />
            </div>
          </div>
        </div>
      </div>
    </Show>
  )
}
