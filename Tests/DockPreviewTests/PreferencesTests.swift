import AppKit
import Testing
@testable import DockPreview

struct PreferencesTests {
    @Test @MainActor
    func savedPreferencesReload() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let preferences = Preferences(defaults: defaults)
        #expect(preferences.previewDelayMilliseconds == 150)
        #expect(preferences.dismissalDelayMilliseconds == 190)
        #expect(preferences.titleFontSize == 13)
        #expect(preferences.showsWindowOnThumbnailHover)
        var changeCount = 0
        preferences.onChange = { changeCount += 1 }
        preferences.showsMenuBarIcon = true
        preferences.togglesSingleWindowOnDockClick = true
        preferences.showsWindowOnThumbnailHover = false
        preferences.windowSizeScale = try #require(Preferences.windowSizeScales.last)
        preferences.titleFontSize = 16
        preferences.previewDelayMilliseconds = 0
        preferences.dismissalDelayMilliseconds = 0
        preferences.displayMode = .scaleRight
        preferences.language = .traditionalChinese
        preferences.appearance = .dark

        #expect(changeCount == 10)
        let restored = Preferences(defaults: defaults)
        #expect(restored.showsMenuBarIcon)
        #expect(restored.togglesSingleWindowOnDockClick)
        #expect(!restored.showsWindowOnThumbnailHover)
        #expect(restored.windowSizeScale == preferences.windowSizeScale)
        #expect(restored.titleFontSize == 16)
        #expect(restored.previewDelayMilliseconds == 0)
        #expect(restored.dismissalDelayMilliseconds == 0)
        #expect(restored.displayMode == .scaleRight)
        #expect(restored.language == .traditionalChinese)
        #expect(restored.resolvedAppearance?.name == .darkAqua)
        #expect(restored.text("Settings", "设置", traditionalChinese: "設定") == "設定")
    }

    @Test
    func systemLanguageResolvesSupportedLocales() {
        #expect(Preferences.Language.preferred(for: ["zh-Hant"]) == .traditionalChinese)
        #expect(Preferences.Language.preferred(for: ["zh-TW"]) == .traditionalChinese)
        #expect(Preferences.Language.preferred(for: ["zh-CN"]) == .simplifiedChinese)
        #expect(Preferences.Language.preferred(for: ["ja-JP"]) == .japanese)
        #expect(Preferences.Language.preferred(for: ["de-DE"]) == .german)
        #expect(Preferences.Language.preferred(for: ["es-MX"]) == .spanish)
        #expect(Preferences.Language.preferred(for: ["fr-CA"]) == .french)
        #expect(Preferences.Language.preferred(for: ["ko-KR"]) == .korean)
        #expect(Preferences.Language.preferred(for: ["it-IT", "pt-PT"]) == .portuguese)
        #expect(Preferences.Language.preferred(for: ["it-IT"]) == .english)
    }

    @Test @MainActor
    func selectedLanguageUpdatesSettingsMenuAndPreviewText() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = Preferences(defaults: defaults)

        for language in [.german, .spanish, .french, .korean, .portuguese] as [Preferences.Language] {
            preferences.language = language
            let keys = ["DockPreview Settings", "Settings…", "Preview delay", "Dismissal delay",
                        "Peek at window on thumbnail hover", "Allow…", "Loading windows…"]
            for key in keys {
                #expect(preferences.text(key, "测试文字", japanese: "テスト") != key)
            }
        }
        #expect(Preferences(defaults: defaults).language == .portuguese)
    }
}
