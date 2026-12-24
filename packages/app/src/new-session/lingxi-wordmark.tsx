import { Logo } from "@opencode/ui/logo"

/**
 * LingxiCode：新会话页面顶部显示的标志。
 *
 * 上游在这个位置显示的是围绕 OpenCode 字样制作的动画字标（见 wordmark.tsx，带有小角色和图钉板）。
 * 它们依赖 OpenCode 字母的形状，这里改为显示 LingxiCode 的标志。
 *
 * 外层的结构、样式类和标记与上游的字标组件保持一致，页面中依赖这些标记的样式继续有效。
 */
export function NewSessionLingxiWordmark(props: { ref: (element: HTMLDivElement) => void }) {
  return (
    <div
      data-component="new-session-wordmark"
      aria-hidden="true"
      class="pointer-events-none mx-auto w-full max-w-[720px] text-v2-background-bg-inverse"
    >
      <div ref={props.ref} data-slot="wordmark-box" class="relative mx-auto aspect-[234/42] w-4/5">
        <Logo class="absolute inset-0 size-full" />
      </div>
    </div>
  )
}
