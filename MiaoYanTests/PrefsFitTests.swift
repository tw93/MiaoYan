import XCTest

@testable import MiaoYan

/// Every settings row keeps its title and description on one line at the
/// window's fixed width, in every interface language, Spanish included
/// although only the system language reaches it.
final class PrefsFitTests: XCTestCase {
    @MainActor
    func testEveryRowFitsInEveryLanguage() throws {
        let previousLanguage = UserDefaults.standard.object(forKey: "defaultLanguage")
        defer {
            I18n.overrideBundle = nil
            if let previousLanguage {
                UserDefaults.standard.set(previousLanguage, forKey: "defaultLanguage")
            } else {
                UserDefaults.standard.removeObject(forKey: "defaultLanguage")
            }
        }
        let spanish = try XCTUnwrap(Bundle.main.path(forResource: "es", ofType: "lproj").flatMap(Bundle.init(path:)))
        for language in ["zh-Hans", "en", "ja", "zh-Hant", "es", "de", "fr", "ko"] {
            if let type = [LanguageType.Chinese, .English, .Japanese, .ChineseTC, .German, .French, .Korean].first(where: { $0.code == language }) {
                UserDefaultsManagement.defaultLanguage = type.rawValue
                I18n.overrideBundle = nil
            } else {
                I18n.overrideBundle = spanish
            }
            let pages: [NSViewController] = [
                GeneralPrefsViewController(), EditorPrefsViewController(), TypographyPrefsViewController(),
            ]
            for page in pages {
                let window = NSWindow(
                    contentRect: NSRect(x: 0, y: 0, width: PrefsMetrics.windowWidth, height: 600),
                    styleMask: [.titled], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.contentViewController = page
                window.setContentSize(NSSize(width: PrefsMetrics.windowWidth, height: 600))
                page.view.layoutSubtreeIfNeeded()
                let rows = Self.rows(in: page.view)
                XCTAssertFalse(rows.isEmpty, "\(language) \(type(of: page))")
                for row in rows {
                    // A middle-truncated detail is the user's own path, not copy:
                    // it is meant to shorten, and its length depends on the Mac.
                    for label in [row.titleLabel, row.detailLabel]
                    where !label.isHidden && !label.stringValue.isEmpty && label.lineBreakMode != .byTruncatingMiddle {
                        XCTAssertGreaterThanOrEqual(
                            label.frame.width + 0.5, label.intrinsicContentSize.width,
                            "\(language) \(type(of: page)): \(label.stringValue)")
                    }
                }
                window.orderOut(nil)
            }
        }
    }

    @MainActor
    func testAboutLinksFitAndReachTheirActionsInEveryLanguage() throws {
        let storyboard = NSStoryboard(name: "Main", bundle: nil)
        defer { I18n.overrideBundle = nil }
        for language in ["zh-Hans", "en", "ja", "zh-Hant", "es", "de", "fr", "ko"] {
            I18n.overrideBundle = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:)))
            let controller = try XCTUnwrap(storyboard.instantiateController(withIdentifier: "About") as? AboutWindowController)
            let view = try XCTUnwrap(controller.window?.contentView)
            view.layoutSubtreeIfNeeded()
            let buttons = Self.buttons(in: view)
            XCTAssertEqual(buttons.map(\.action), [#selector(AppDelegate.openMobileApp(_:)), #selector(AppDelegate.showOpenSourceLicenses(_:))])
            for button in buttons {
                XCTAssertTrue(button.target === NSApp.delegate)
                let frame = button.convert(button.bounds, to: view)
                XCTAssertTrue(view.bounds.contains(frame), "\(language): \(frame) in \(view.bounds)")
                XCTAssertGreaterThanOrEqual(frame.width + 0.5, button.intrinsicContentSize.width, language)
            }
        }
    }

    /// The iPhone and iPad app is offered in Settings beside the note
    /// location, where people decide where their notes live, and its button
    /// opens the App Store page; nothing else in the app brings it up unasked.
    @MainActor
    func testGeneralSettingsOfferTheIPhoneAndIPadApp() throws {
        let page = GeneralPrefsViewController()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: PrefsMetrics.windowWidth, height: 600),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = page
        defer { window.orderOut(nil) }
        let rows = Self.rows(in: page.view)
        let index = try XCTUnwrap(rows.firstIndex { $0.titleLabel.stringValue == I18n.str("MiaoYan for iPhone and iPad") })
        XCTAssertEqual(rows.first?.titleLabel.stringValue, I18n.str("Note Location"))
        XCTAssertEqual(index, 1, "right under the note location")
        let buttons = Self.buttons(in: rows[index])
        XCTAssertEqual(buttons.map(\.action), [#selector(AppDelegate.openMobileApp(_:))])
    }

    @MainActor
    func testMobileSyncGuideGeneratesQRCodeAndDetectsICloudPath() {
        let qr = MobileSyncViewController.makeQRCodeImage(for: "https://apps.apple.com/app/miaoyan/id6759252269", size: 148)
        XCTAssertNotNil(qr)
        XCTAssertEqual(qr?.size.width, 148)
        XCTAssertEqual(qr?.size.height, 148)
        XCTAssertTrue(MobileSyncViewController.isStorageInICloud(path: "/Users/tw93/Library/Mobile Documents/com~apple~CloudDocs/MiaoYan"))
        XCTAssertFalse(MobileSyncViewController.isStorageInICloud(path: "/Users/tw93/Documents/MiaoYan"))
        XCTAssertFalse(MobileSyncViewController.isStorageInICloud(path: nil))
    }

    @MainActor
    private static func buttons(in view: NSView) -> [NSButton] {
        view.subviews.flatMap { subview -> [NSButton] in
            (subview as? NSButton).map { [$0] } ?? buttons(in: subview)
        }
    }

    @MainActor
    private static func rows(in view: NSView) -> [PrefsRowView] {
        view.subviews.flatMap { subview -> [PrefsRowView] in
            if let row = subview as? PrefsRowView { return [row] }
            return rows(in: subview)
        }
    }
}
