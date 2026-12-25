import AppKit
import Combine
import ServiceManagement

@MainActor
final class Preferences: ObservableObject {
    enum DisplayMode: String, CaseIterable {
        case scaleLeft, scaleRight, scaleCenter, scaleFill, stretchFill
    }

    enum Appearance: String, CaseIterable {
        case automatic, light, dark
    }

    enum Language: String, CaseIterable {
        case system, english, simplifiedChinese, traditionalChinese, japanese
        case german, spanish, french, korean, portuguese

        var localeIdentifier: String {
            switch self {
            case .system: Locale.current.identifier
            case .english: "en"
            case .simplifiedChinese: "zh-Hans"
            case .traditionalChinese: "zh-Hant"
            case .japanese: "ja"
            case .german: "de"
            case .spanish: "es"
            case .french: "fr"
            case .korean: "ko"
            case .portuguese: "pt-PT"
            }
        }

        static func preferred(for identifiers: [String]) -> Self {
            for identifier in identifiers {
                let locale = Locale.Language(identifier: identifier)
                switch locale.languageCode?.identifier {
                case "en": return .english
                case "zh":
                    return locale.script?.identifier == "Hant"
                        || ["HK", "MO", "TW"].contains(locale.region?.identifier)
                        ? .traditionalChinese : .simplifiedChinese
                case "yue": return .traditionalChinese
                case "ja": return .japanese
                case "de": return .german
                case "es": return .spanish
                case "fr": return .french
                case "ko": return .korean
                case "pt": return .portuguese
                default: continue
                }
            }
            return .english
        }
    }

    private enum Key {
        static let showsMenuBarIcon = "showsMenuBarIcon"
        static let togglesSingleWindowOnDockClick = "togglesSingleWindowOnDockClick"
        static let showsWindowOnThumbnailHover = "showsWindowOnThumbnailHover"
        static let windowSizeScale = "windowSizeScale"
        static let titleFontSize = "titleFontSize"
        static let previewDelayMilliseconds = "previewDelayMilliseconds"
        static let dismissalDelayMilliseconds = "dismissalDelayMilliseconds"
        static let displayMode = "displayMode"
        static let language = "language"
        static let appearance = "appearance"
    }

    static let windowSizeScales = (5...20).map { Double($0) / 10 }
    static let titleFontSizes = Array(12...22)
    static let defaultTitleFontSize = 13
    static let defaultPreviewDelayMilliseconds = 150
    static let previewDelayOptions = [0, 100, defaultPreviewDelayMilliseconds, 200, 300, 500, 750, 1_000]
    static let defaultDismissalDelayMilliseconds = 190
    static let dismissalDelayOptions = [0, 100, defaultDismissalDelayMilliseconds, 300, 500, 750, 1_000]

    private let defaults: UserDefaults
    private let loginItem = SMAppService.mainApp

    var onChange: (() -> Void)?

    @Published private(set) var launchAtLoginStatus: SMAppService.Status
    @Published var showsMenuBarIcon: Bool {
        didSet { save(showsMenuBarIcon, for: Key.showsMenuBarIcon) }
    }
    @Published var togglesSingleWindowOnDockClick: Bool {
        didSet { save(togglesSingleWindowOnDockClick, for: Key.togglesSingleWindowOnDockClick) }
    }
    @Published var showsWindowOnThumbnailHover: Bool {
        didSet { save(showsWindowOnThumbnailHover, for: Key.showsWindowOnThumbnailHover) }
    }
    @Published var windowSizeScale: Double {
        didSet { save(windowSizeScale, for: Key.windowSizeScale) }
    }
    @Published var titleFontSize: Int {
        didSet { save(titleFontSize, for: Key.titleFontSize) }
    }
    @Published var previewDelayMilliseconds: Int {
        didSet { save(previewDelayMilliseconds, for: Key.previewDelayMilliseconds) }
    }
    @Published var dismissalDelayMilliseconds: Int {
        didSet { save(dismissalDelayMilliseconds, for: Key.dismissalDelayMilliseconds) }
    }
    @Published var displayMode: DisplayMode {
        didSet { save(displayMode.rawValue, for: Key.displayMode) }
    }
    @Published var language: Language {
        didSet { save(language.rawValue, for: Key.language) }
    }
    @Published var appearance: Appearance {
        didSet { save(appearance.rawValue, for: Key.appearance) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        launchAtLoginStatus = loginItem.status
        showsMenuBarIcon = defaults.bool(forKey: Key.showsMenuBarIcon)
        togglesSingleWindowOnDockClick = defaults.bool(forKey: Key.togglesSingleWindowOnDockClick)
        showsWindowOnThumbnailHover = defaults.object(forKey: Key.showsWindowOnThumbnailHover) == nil
            || defaults.bool(forKey: Key.showsWindowOnThumbnailHover)
        let storedScale = defaults.double(forKey: Key.windowSizeScale)
        windowSizeScale = Self.windowSizeScales.contains(storedScale) ? storedScale : 1
        let storedTitleSize = defaults.integer(forKey: Key.titleFontSize)
        titleFontSize = Self.titleFontSizes.contains(storedTitleSize) ? storedTitleSize : Self.defaultTitleFontSize
        let storedDelay = defaults.object(forKey: Key.previewDelayMilliseconds) as? Int
        previewDelayMilliseconds = Self.previewDelayOptions.first { $0 == storedDelay }
            ?? Self.defaultPreviewDelayMilliseconds
        let storedDismissalDelay = defaults.object(forKey: Key.dismissalDelayMilliseconds) as? Int
        dismissalDelayMilliseconds = Self.dismissalDelayOptions.first { $0 == storedDismissalDelay }
            ?? Self.defaultDismissalDelayMilliseconds
        displayMode = DisplayMode(rawValue: defaults.string(forKey: Key.displayMode) ?? "") ?? .scaleCenter
        language = Language(rawValue: defaults.string(forKey: Key.language) ?? "") ?? .system
        appearance = Appearance(rawValue: defaults.string(forKey: Key.appearance) ?? "") ?? .automatic
    }

    var resolvedAppearance: NSAppearance? {
        switch appearance {
        case .automatic: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }

    var launchAtLoginRequested: Bool {
        launchAtLoginStatus == .enabled || launchAtLoginStatus == .requiresApproval
    }

    func refreshLoginItemStatus() {
        let status = loginItem.status
        if status != launchAtLoginStatus {
            launchAtLoginStatus = status
        }
    }

    func setLaunchAtLogin(_ requested: Bool) throws {
        refreshLoginItemStatus()
        guard requested != launchAtLoginRequested else { return }
        defer { refreshLoginItemStatus() }
        if requested {
            try loginItem.register()
        } else {
            try loginItem.unregister()
        }
    }

    func text(
        _ english: String,
        _ simplifiedChinese: String,
        traditionalChinese: String? = nil,
        japanese: String? = nil
    ) -> String {
        let resolvedLanguage = language == .system ? Language.preferred(for: Locale.preferredLanguages) : language
        switch resolvedLanguage {
        case .simplifiedChinese: return simplifiedChinese
        case .traditionalChinese: return traditionalChinese ?? simplifiedChinese
        case .japanese: return japanese ?? english
        case .system, .english: return english
        case .german, .spanish, .french, .korean, .portuguese:
            return LocalizedStrings.translation(for: english, language: resolvedLanguage) ?? english
        }
    }

    private func save(_ value: Any, for key: String) {
        defaults.set(value, forKey: key)
        onChange?()
    }
}
