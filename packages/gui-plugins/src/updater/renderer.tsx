import { type Plugin } from "@opencode/plugin/gui"
import { webUpdates } from "./web"
import type definition from "./index"

const setup: Plugin.Setup<typeof definition> = (ctx) => {
  // LingxiCode：企业内网离线版不自动更新，也不使用“新特性”提示。上游在这里为桌面版注册更新相关的界面入口
  // （设置中的“更新”页、标题栏的更新按钮、“检查更新”命令），并在启动时访问 https://opencode.ai/changelog.json
  // 下载发布亮点、弹出“新特性”窗口。内网环境访问不到这些地址，启动时会一直等待到超时，所以桌面版不再注册
  // 任何内容。网页版（通过浏览器访问命令行程序）的更新提示保持不变。
  if (ctx.desktop) return

  return webUpdates(ctx)
}

export default setup
