import Foundation
import MiaoYanCore

@MainActor
enum I18n {
    #if DEBUG
        /// Lets tests render a language the language menu does not offer
        /// (Spanish follows the system language only).
        static var overrideBundle: Bundle?
    #endif

    static func resolvedBundle(
        storedLanguage: Int?,
        preferredLanguages: [String] = Locale.preferredLanguages,
        in hostBundle: Bundle = .main
    ) -> Bundle {
        if let stored = storedLanguage,
            let lang = LanguageType(rawValue: stored),
            let path = hostBundle.path(forResource: lang.code, ofType: "lproj"),
            let b = Bundle(path: path)
        {
            return b
        }
        let code = LanguageType.systemLocalization(preferredLanguages: preferredLanguages, in: hostBundle)
        if let path = hostBundle.path(forResource: code, ofType: "lproj"), let b = Bundle(path: path) {
            return b
        }
        return hostBundle
    }

    private static var bundle: Bundle {
        #if DEBUG
            if let overrideBundle { return overrideBundle }
        #endif
        let stored = UserDefaults.standard.object(forKey: "defaultLanguage") as? Int
        return resolvedBundle(storedLanguage: stored)
    }

    static func str(_ key: String) -> String {
        NSLocalizedString(key, tableName: "Localizable", bundle: bundle, value: key, comment: "")
    }

    /// "Words: 12", with the full-width colon Chinese and Japanese use
    /// (the "%@: %@" key is "%@：%@" there) and the space French puts before it.
    static func labeled(_ key: String, _ value: String) -> String {
        String(format: str("%@: %@"), str(key), value)
    }

    /// The interface language with the system's region, for numbers and
    /// durations. Read from the `.lproj` folder the strings come from: a
    /// bundle made from that folder answers `["en"]` for its own
    /// `preferredLocalizations`, so Show Info read "3 min" and `1,234` in
    /// every language.
    static var currentLocale: Locale {
        let url = bundle.bundleURL
        let language = url.pathExtension == "lproj" ? url.deletingPathExtension().lastPathComponent : Bundle.main.preferredLocalizations.first ?? "en"
        return NoteListDate.displayLocale(language: language)
    }

    /// A counted string. English, Spanish, German and French take their
    /// singular and plural from Localizable.stringsdict (`1 note`,
    /// `2 notes`); the other languages have one form and read the .strings
    /// value.
    static func count(_ key: String, _ n: Int) -> String {
        let locale = bundle.preferredLocalizations.first.map(Locale.init(identifier:)) ?? .current
        return String(format: str(key), locale: locale, n)
    }
}
