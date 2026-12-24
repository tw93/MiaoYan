import Cocoa

import Foundation

// MARK: - Note Types
public enum NoteType: String, CaseIterable {
    case markdown = "md"

    public var tag: Int { 1 }
    public var uti: String { "net.daringfireball.markdown" }
    public var fileExtension: String { rawValue }
}

public enum NoteContainer: Int, CaseIterable {
    case none = 0x01

    public var uti: String { "" }
    public var tag: Int { rawValue }
}

// MARK: - UI Types
enum SidebarItemType: Int {
    case All = 0x01
    case Trash = 0x02
    case Category = 0x03
    /// The MiaoYan lockup at the top of the sidebar, a mark rather than a
    /// place: it cannot be selected, and All Notes sits under it.
    case Brand = 0x04
    /// Files opened from Finder that live outside the library, listed while
    /// the app runs so opening one no longer swaps the library away. The row
    /// shows only when such a file is open, just above the Trash.
    case Opened = 0x05
}

public enum AppearanceType: Int {
    case System = 0x00
    case Light = 0x01
    case Dark = 0x02
    case Custom = 0x03
}

// MARK: - Sorting Types
public enum SortDirection: String {
    case asc
    case desc
}

public enum SortBy: String {
    case none
    case modificationDate
    case creationDate
    case title
}

// MARK: - Attribute Types
enum NoteAttribute {
    static let highlight = NSAttributedString.Key(rawValue: "com.tw93.search.highlight")
    static let autoLink = NSAttributedString.Key(rawValue: "com.tw93.link.autodetected")

    static let all = Set<NSAttributedString.Key>([
        highlight,
        autoLink,
    ])
}

extension NSAttributedString.Key {
    public static var codeBlock: NSAttributedString.Key {
        NSAttributedString.Key(rawValue: AppIdentifier.codeBlockKey)
    }

    public static var codeLanguage: NSAttributedString.Key {
        NSAttributedString.Key(rawValue: AppIdentifier.codeLanguageKey)
    }

    public static let markHighlight = NSAttributedString.Key(rawValue: "com.tw93.miaoyan.mark.highlight")
}

// MARK: - Utility Types

enum LanguageType: Int {
    case Chinese = 0x00
    case English = 0x01
    case Japanese = 0x02
    case ChineseTC = 0x03
    case German = 0x04
    case French = 0x05
    case Korean = 0x06

    @MainActor
    var description: String {
        switch self.rawValue {
        case 0x00: return "简体中文"
        case 0x01: return "English"
        case 0x02: return "日本語"
        case 0x03: return "繁體中文"
        case 0x04: return "Deutsch"
        case 0x05: return "Français"
        case 0x06: return "한국어"
        default: return "简体中文"
        }
    }

    /// The language chosen in MiaoYan's settings, else the system's. Read
    /// from UserDefaults directly so the preview's background render can ask.
    nonisolated static var current: LanguageType {
        if let stored = UserDefaults.standard.object(forKey: "defaultLanguage") as? Int,
            let language = LanguageType(rawValue: stored)
        {
            return language
        }
        return systemDefault
    }

    nonisolated static var systemDefault: LanguageType {
        switch systemLocalization() {
        case "zh-Hans": return .Chinese
        case "zh-Hant": return .ChineseTC
        case "ja": return .Japanese
        case "de": return .German
        case "fr": return .French
        case "ko": return .Korean
        default: return .English
        }
    }

    /// The interface language macOS picks for this app from the whole list of
    /// preferred languages, as it does for the storyboard's menus, so toasts
    /// and settings agree with them: `["ca-ES", "es-ES"]` is Spanish and
    /// `["it", "ja"]` Japanese, where reading only the first gave English.
    /// English when none of the list is one the app has.
    nonisolated static func systemLocalization(
        preferredLanguages: [String] = Locale.preferredLanguages, in bundle: Bundle = .main
    ) -> String {
        let others = bundle.localizations.filter { $0 != "Base" && $0 != "en" }.sorted()
        return Bundle.preferredLocalizations(from: ["en"] + others, forPreferences: preferredLanguages).first ?? "en"
    }

    /// The preview's `<html lang>`. WebKit picks CJK glyph forms by it, so
    /// a Japanese reader's kanji were drawn in Chinese forms without it. Only
    /// the CJK languages set one: a page in English would start hyphenating
    /// (`hyphens: auto` in the typography stylesheet), which it never did.
    nonisolated var documentLanguage: String? {
        switch self {
        case .Chinese: return "zh-Hans"
        case .ChineseTC: return "zh-Hant"
        case .Japanese: return "ja"
        case .Korean: return "ko"
        case .English, .German, .French: return nil
        }
    }

    var code: String {
        switch self.rawValue {
        case 0x00: return "zh-Hans"
        case 0x01: return "en"
        case 0x02: return "ja"
        case 0x03: return "zh-Hant"
        case 0x04: return "de"
        case 0x05: return "fr"
        case 0x06: return "ko"
        default: return "zh-Hans"
        }
    }
}

@MainActor
final class EditorSessionState {
    var preview: Bool {
        get { UserDefaultsManagement.preview }
        set { UserDefaultsManagement.preview = newValue }
    }

    var presentation: Bool {
        get { UserDefaultsManagement.presentation }
        set { UserDefaultsManagement.presentation = newValue }
    }

    var magicPPT: Bool {
        get { UserDefaultsManagement.magicPPT }
        set { UserDefaultsManagement.magicPPT = newValue }
    }

    var splitViewMode: Bool {
        get { UserDefaultsManagement.splitViewMode }
        set { UserDefaultsManagement.splitViewMode = newValue }
    }

    var isOnExport: Bool {
        get { UserDefaultsManagement.isOnExport }
        set { UserDefaultsManagement.isOnExport = newValue }
    }

    var isOnExportPPT: Bool {
        get { UserDefaultsManagement.isOnExportPPT }
        set { UserDefaultsManagement.isOnExportPPT = newValue }
    }

    var isOnExportHtml: Bool {
        get { UserDefaultsManagement.isOnExportHtml }
        set { UserDefaultsManagement.isOnExportHtml = newValue }
    }

    var fullScreen: Bool {
        get { UserDefaultsManagement.fullScreen }
        set { UserDefaultsManagement.fullScreen = newValue }
    }

    var isWillFullScreen: Bool {
        get { UserDefaultsManagement.isWillFullScreen }
        set { UserDefaultsManagement.isWillFullScreen = newValue }
    }

    var shouldShowPreview: Bool {
        preview || magicPPT || presentation || splitViewMode
    }
}

@MainActor
final class AppContext {
    static let shared = AppContext()

    let storage: Storage
    let sessionState: EditorSessionState
    weak var viewController: ViewController?

    private init() {
        storage = Storage.sharedInstance()
        sessionState = EditorSessionState()
    }

    func bind(viewController: ViewController?) {
        self.viewController = viewController
    }
}
