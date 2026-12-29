import { describe, expect, test } from "bun:test"
import {
  createDesktopNativeBundle,
  DESKTOP_NATIVE_ENGLISH,
  DESKTOP_NATIVE_KEYS,
  DESKTOP_NATIVE_LOCALES,
  DESKTOP_NATIVE_LOCALE_TAGS,
  detectDesktopNativeLocale,
  DESKTOP_NATIVE_MAX_PAYLOAD_BYTES,
  formatDesktopNativeMessage,
  parseDesktopNativeBundle,
} from "./desktop-native"

describe("desktop native translations", () => {
  test.each([
    ["en", "Install CLI…", "Support Forum", "CLI Installed", "Default Project"],
    ["zh", "安装 CLI...", "支持论坛", "CLI 已安装", "默认项目"],
    ["zht", "安裝 CLI...", "支援論壇", "CLI 已安裝", "預設專案"],
  ] as const)(
    "keeps %s native labels attached to their actions",
    async (locale, install, support, installed, project) => {
      const { dict } = await import(`./${locale}`)
      const bundle = createDesktopNativeBundle(locale, (key) => dict[key] ?? DESKTOP_NATIVE_ENGLISH[key])

      // LingxiCode：应用菜单标题已改为 LingxiCode（各语言文件的 desktop.menu.app 已替换）
      expect(bundle.messages["desktop.menu.app"]).toBe("LingxiCode")
      expect(bundle.messages["desktop.menu.installCli"]).toBe(install)
      expect(bundle.messages["desktop.menu.supportForum"]).toBe(support)
      expect(bundle.messages["desktop.cli.installed.title"]).toBe(installed)
      expect(bundle.messages["desktop.onboarding.defaultProject"]).toBe(project)
      expect(bundle.messages["desktop.picker.error.sizeLimit"]).toContain("{{limit}}")
      expect(parseDesktopNativeBundle(bundle)).toEqual(bundle)
    },
  )

  test("accepts the exact typed bundle", () => {
    const bundle = createDesktopNativeBundle("en", (key) => DESKTOP_NATIVE_ENGLISH[key])
    expect(parseDesktopNativeBundle(bundle)).toEqual(bundle)
  })

  test("rejects unsupported locales and mismatched key sets", () => {
    const bundle = createDesktopNativeBundle("en", (key) => DESKTOP_NATIVE_ENGLISH[key])
    expect(parseDesktopNativeBundle({ ...bundle, locale: "en-US" })).toBeUndefined()
    expect(
      parseDesktopNativeBundle({
        ...bundle,
        messages: Object.fromEntries(DESKTOP_NATIVE_KEYS.slice(1).map((key) => [key, bundle.messages[key]])),
      }),
    ).toBeUndefined()
    expect(parseDesktopNativeBundle({ ...bundle, messages: { ...bundle.messages, extra: "no" } })).toBeUndefined()
    expect(
      parseDesktopNativeBundle({
        ...bundle,
        messages: { ...bundle.messages, [DESKTOP_NATIVE_KEYS[0]]: "x".repeat(DESKTOP_NATIVE_MAX_PAYLOAD_BYTES) },
      }),
    ).toBeUndefined()
    expect(
      parseDesktopNativeBundle({ ...bundle, messages: { ...bundle.messages, [DESKTOP_NATIVE_KEYS[0]]: 1 } }),
    ).toBeUndefined()
  })

  test("interpolates native templates without changing unknown placeholders", () => {
    expect(formatDesktopNativeMessage("{{known}} {{unknown}}", { known: "yes" })).toBe("yes {{unknown}}")
  })
})

describe("desktop native locale detection", () => {
  test("follows preference order and skips invalid or unsupported tags", () => {
    // LingxiCode：语言精简为 en、zh、zht 后，不再支持的语言返回 undefined
    expect(detectDesktopNativeLocale(["not_a_locale", "zh-CN"])).toBe("zh")
    expect(detectDesktopNativeLocale(["eo", "zh-TW"])).toBe("zht")
  })

  test.each([
    [["zh-TW"], "zht"],
    [["zh-SG"], "zh"],
    [["en-GB"], "en"],
    // LingxiCode：不再支持的语言回退英文
    [["pa-PK"], "en"],
    [["pa-IN", "fr"], "en"],
    [["az-Cyrl", "de"], "en"],
    [["sr-Cyrl"], "en"],
    [["sr-Latn", "en"], "en"],
    [["uz-Latn"], "en"],
    [["no"], "en"],
    [["nb-NO"], "en"],
    [["nn-NO"], "en"],
    [["he"], "en"],
    [["he-IL"], "en"],
  ])("uses Unicode likely subtags to map %p to %p", (tags, locale) => {
    expect<string | undefined>(detectDesktopNativeLocale([...tags])).toBe(locale)
  })
})

describe("desktop native ICU data", () => {
  test("accepts every locale in standard Intl formatters", () => {
    for (const locale of DESKTOP_NATIVE_LOCALES) {
      const tag = DESKTOP_NATIVE_LOCALE_TAGS[locale]
      expect(() => new Intl.Locale(tag), `${locale} locale`).not.toThrow()
      expect(() => new Intl.NumberFormat(tag), `${locale} number`).not.toThrow()
      expect(() => new Intl.DateTimeFormat(tag), `${locale} date`).not.toThrow()
      expect(() => new Intl.PluralRules(tag), `${locale} plural`).not.toThrow()
      expect(() => new Intl.ListFormat(tag), `${locale} list`).not.toThrow()
      expect(() => new Intl.DisplayNames(tag, { type: "language" }), `${locale} names`).not.toThrow()
      expect(() => new Intl.Segmenter(tag), `${locale} segmenter`).not.toThrow()
    }
  })
})
