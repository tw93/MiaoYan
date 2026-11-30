import Foundation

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
        if let first = preferredLanguages.first {
            let code: String
            if first.hasPrefix("zh-Hans") {
                code = "zh-Hans"
            } else if first.hasPrefix("zh-Hant") || first.hasPrefix("zh-HK") || first.hasPrefix("zh-TW") {
                code = "zh-Hant"
            } else if first.hasPrefix("ja") {
                code = "ja"
            } else if first.hasPrefix("es") {
                code = "es"
            } else {
                code = "en"
            }
            if let path = hostBundle.path(forResource: code, ofType: "lproj"),
                let b = Bundle(path: path)
            {
                return b
            }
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
    /// (the "%@: %@" key is "%@：%@" there).
    static func labeled(_ key: String, _ value: String) -> String {
        String(format: str("%@: %@"), str(key), value)
    }

    static var currentLocale: Locale {
        bundle.preferredLocalizations.first.map(Locale.init(identifier:)) ?? .current
    }

    /// A counted string. English and Spanish take their singular and plural
    /// from Localizable.stringsdict (`1 note`, `2 notes`); the other
    /// languages have one form and read the .strings value.
    static func count(_ key: String, _ n: Int) -> String {
        let locale = bundle.preferredLocalizations.first.map(Locale.init(identifier:)) ?? .current
        return String(format: str(key), locale: locale, n)
    }
}
