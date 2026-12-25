import { Plugin } from "@opencode/plugin/gui"
import en from "./i18n/en"
import zh from "./i18n/zh"
import zht from "./i18n/zht"
import pair from "./icons/pair.svg?raw"

export default Plugin.define({ icons: { pair }, i18n: { en, zh, zht } })
