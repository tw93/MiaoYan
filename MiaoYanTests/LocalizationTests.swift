import MiaoYanCore
import XCTest

@testable import MiaoYan

final class LocalizationTests: XCTestCase {

    @MainActor
    private func withLanguage<T>(_ code: String, _ body: () throws -> T) throws -> T {
        let bundle = try XCTUnwrap(Bundle.main.path(forResource: code, ofType: "lproj").flatMap(Bundle.init(path:)))
        I18n.overrideBundle = bundle
        defer { I18n.overrideBundle = nil }
        return try body()
    }

    /// English and Spanish used to show "1 note(s)"; their stringsdict
    /// picks the singular or the plural.
    @MainActor
    func testCountedStringsTakeSingularAndPlural() throws {
        let key = "Move %d note(s) to the system Trash?"
        try withLanguage("en") {
            XCTAssertEqual(I18n.count(key, 1), "Move 1 note to the system Trash?")
            XCTAssertEqual(I18n.count(key, 3), "Move 3 notes to the system Trash?")
            XCTAssertEqual(I18n.count("Moved %d unused attachment(s) to Trash", 1), "Moved 1 unused attachment to the Trash")
        }
        try withLanguage("es") {
            XCTAssertEqual(I18n.count(key, 1), "¿Mover 1 nota a la Papelera del sistema?")
            XCTAssertEqual(I18n.count(key, 2), "¿Mover 2 notas a la Papelera del sistema?")
        }
        try withLanguage("de") {
            XCTAssertEqual(I18n.count(key, 1), "1 Notiz in den Papierkorb des Systems legen?")
            XCTAssertEqual(I18n.count(key, 2), "2 Notizen in den Papierkorb des Systems legen?")
        }
        try withLanguage("fr") {
            XCTAssertEqual(I18n.count(key, 1), "Placer 1 note dans la corbeille du système\u{202F}?")
            XCTAssertEqual(I18n.count(key, 2), "Placer 2 notes dans la corbeille du système\u{202F}?")
        }
        try withLanguage("ko") {
            XCTAssertEqual(I18n.count(key, 3), "메모 3개를 시스템 휴지통으로 이동하겠습니까?")
        }
        try withLanguage("zh-Hans") {
            XCTAssertEqual(I18n.count(key, 3), "将 3 篇笔记移到系统废纸篓？")
        }
    }

    /// The info panel's labels joined with an ASCII colon in every language.
    @MainActor
    func testLabelsUseTheLanguagesColon() throws {
        try withLanguage("en") { XCTAssertEqual(I18n.labeled("Words", "5"), "Words: 5") }
        try withLanguage("fr") { XCTAssertEqual(I18n.labeled("Words", "5"), "Mots\u{202F}: 5") }
        for code in ["zh-Hans", "zh-Hant", "ja"] {
            try withLanguage(code) {
                let label = I18n.labeled("Words", "5")
                XCTAssertTrue(label.hasSuffix("\u{FF1A}5"), "\(code): \(label)")
            }
        }
    }

    /// Show Info formats its counts and reading time in the interface
    /// language: a bundle made from an `.lproj` answers `["en"]` for its own
    /// localizations, and every language read "3 min".
    @MainActor
    func testShowInfoFormatsInTheInterfaceLanguage() throws {
        let stats = NoteStatistics.measure(String(repeating: "word ", count: 900))
        for (code, language) in [("zh-Hans", "zh"), ("ja", "ja"), ("es", "es"), ("de", "de"), ("fr", "fr"), ("ko", "ko"), ("en", "en")] {
            try withLanguage(code) {
                let locale = I18n.currentLocale
                XCTAssertTrue(locale.identifier.hasPrefix(language), "\(code): \(locale.identifier)")
                if language == "zh" || language == "ja" {
                    XCTAssertFalse(stats.formattedReadingTime(locale: locale).contains("min"), "\(code)")
                }
            }
        }
    }

    /// The list's dates: a locale made from the app's language alone
    /// had no region and no clock, so an English interface in China or
    /// Britain printed `10:06 PM` beside a 22:06 menu bar clock (I-60).
    @MainActor
    func testTheListDateKeepsTheSystemsRegionAndClock() {
        let shown = Locale.components(fromIdentifier: Note.listDateLocale.identifier)
        let system = Locale.components(fromIdentifier: Locale.current.identifier)
        let region = NSLocale.Key.countryCode.rawValue
        XCTAssertNotNil(system[region], "the test machine names a region")
        XCTAssertEqual(shown[region], system[region])
        let systemHour = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current) ?? ""
        let shownHour = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: Note.listDateLocale) ?? ""
        XCTAssertEqual(shownHour.contains("H"), systemHour.contains("H"), "12 or 24-hour as the system shows it")
    }

    @MainActor
    func testRestoreFailureCountsInEnglish() throws {
        let key = "Couldn't restore %d note(s) from the Trash"
        try withLanguage("en") {
            XCTAssertEqual(I18n.count(key, 1), "Couldn't restore 1 note from the Trash")
            XCTAssertEqual(I18n.count(key, 2), "Couldn't restore 2 notes from the Trash")
        }
    }

    /// The whole preferred list decides, as AppKit decides the menus: a
    /// language the app lacks hands over to the next one, not to English.
    func testTheSystemLanguageIsReadFromTheWholePreferredList() {
        for (preferred, expected) in [
            (["ca-ES", "es-ES"], "es"), (["it", "ja"], "ja"), (["zh-HK"], "zh-Hant"), (["en-CN", "zh-Hans-CN"], "en"),
            (["zh-Hans-CN"], "zh-Hans"), (["it"], "en"), (["pt-BR", "de-AT"], "de"), (["fr-CA"], "fr"), (["ko-KR", "en"], "ko"),
        ] {
            XCTAssertEqual(LanguageType.systemLocalization(preferredLanguages: preferred), expected, "\(preferred)")
        }
    }

    @MainActor
    func testSystemSpanishResolvesSpanishBundleWhenDefaultLanguageUnset() throws {
        let esBundle = I18n.resolvedBundle(storedLanguage: nil, preferredLanguages: ["es-ES", "en"])
        XCTAssertEqual(
            NSLocalizedString("Upload to S3 or R2", tableName: "Localizable", bundle: esBundle, value: "Upload to S3 or R2", comment: ""),
            "Subir a S3 o R2"
        )
        XCTAssertEqual(
            NSLocalizedString("Set Up", tableName: "Localizable", bundle: esBundle, value: "Set Up", comment: ""),
            "Configurar"
        )
        try withLanguage("ja") {
            XCTAssertEqual(I18n.str("Words"), "語数")
            XCTAssertEqual(I18n.str("Characters"), "文字数")
        }
    }
}
