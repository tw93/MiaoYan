import AppKit
import SwiftUI
import XCTest

@testable import MiaoYan

final class PrefsWindowControllerTests: XCTestCase {
    @MainActor
    func testFontMenuPreviewsWithoutWritingAndRestoresOnClose() throws {
        let controller = TypographyPrefsViewController()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: PrefsMetrics.windowWidth, height: 520),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = controller
        window.setContentSize(NSSize(width: PrefsMetrics.windowWidth, height: 520))
        defer { window.orderOut(nil) }
        func descendants(_ view: NSView) -> [NSView] {
            view.subviews.flatMap { [$0] + descendants($0) }
        }
        let views = descendants(controller.view)
        let popups = views.compactMap { $0 as? NSPopUpButton }
        let sample = try XCTUnwrap(views.compactMap { $0 as? NSTextField }.first { $0.maximumNumberOfLines == 2 })
        let initial = sample.attributedStringValue
        let size = UserDefaultsManagement.fontSize
        let code = UserDefaultsManagement.codeFontName
        let sizeMenu = try XCTUnwrap(popups.first { $0.action == NSSelectorFromString("editorFontSizeChanged:") }?.menu)
        let points = size == 28 ? 12 : 28
        let item = try XCTUnwrap(sizeMenu.item(withTag: points))
        sizeMenu.delegate?.menu?(sizeMenu, willHighlight: item)
        let attributes = sample.attributedStringValue.attributes(at: 0, effectiveRange: nil)
        XCTAssertEqual((attributes[.font] as? NSFont)?.pointSize, CGFloat(points))
        XCTAssertEqual((attributes[.paragraphStyle] as? NSParagraphStyle)?.minimumLineHeight, NSTextStorage.editorParagraphStyle(fontSize: points).minimumLineHeight)
        XCTAssertEqual(UserDefaultsManagement.fontSize, size)
        sizeMenu.delegate?.menuDidClose?(sizeMenu)
        XCTAssertEqual(sample.attributedStringValue, initial)
        let codeMenu = try XCTUnwrap(popups.first { $0.action == NSSelectorFromString("codeFontChanged:") }?.menu)
        let menlo = try XCTUnwrap(codeMenu.items.first { $0.representedObject as? String == "Menlo" })
        codeMenu.delegate?.menu?(codeMenu, willHighlight: menlo)
        XCTAssertEqual((sample.attributedStringValue.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.familyName, "Menlo")
        XCTAssertEqual(UserDefaultsManagement.codeFontName, code)
        codeMenu.delegate?.menuDidClose?(codeMenu)
        XCTAssertEqual(sample.attributedStringValue, initial)
    }

    @MainActor
    func testFontMenusRefreshInstalledFamiliesWithoutChangingSelection() throws {
        let controller = TypographyPrefsViewController()
        func popups(in view: NSView) -> [NSPopUpButton] {
            view.subviews.flatMap { child in
                if let popup = child as? NSPopUpButton { return [popup] }
                return popups(in: child)
            }
        }
        let fontPopups = popups(in: controller.view).filter { popup in
            popup.itemArray.contains { $0.representedObject is String }
        }
        XCTAssertEqual(fontPopups.count, 4)
        for popup in fontPopups {
            let menu = try XCTUnwrap(popup.menu)
            let selected = try XCTUnwrap(popup.selectedItem?.representedObject as? String)
            let existing = Set(menu.items.compactMap { $0.representedObject as? String })
            let missing = try XCTUnwrap(
                menu.items.first { item in
                    guard let family = item.representedObject as? String else { return false }
                    return family != selected
                })
            // Model a menu built before an installed face became available.
            // Opening that same menu must refresh it, without rebuilding the
            // preferences controller or changing the user's chosen family.
            menu.removeItem(missing)
            menu.delegate?.menuNeedsUpdate?(menu)
            XCTAssertEqual(Set(menu.items.compactMap { $0.representedObject as? String }), existing)
            XCTAssertEqual(popup.selectedItem?.representedObject as? String, selected)
        }
    }

    @MainActor
    func testFontMigrationPreservesCustomFaces() throws {
        let defaults = UserDefaults.standard
        let keys = ["fontName", "windowFontName", "previewFontName", "codeFont", "hasMigratedSystemFonts_v1", "hasMigratedCodeFontDefault_v1", "hasMigratedCodeFontToText_v1", "hasMigratedFontDefaults_v2"]
        let saved = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, saved) {
                if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
        }
        defaults.set(false, forKey: "hasMigratedSystemFonts_v1")
        defaults.set(true, forKey: "hasMigratedCodeFontDefault_v1")
        defaults.set(true, forKey: "hasMigratedCodeFontToText_v1")
        defaults.set(true, forKey: "hasMigratedFontDefaults_v2")
        defaults.set("TsangerJinKai02-W04", forKey: "fontName")
        defaults.set("TsangerJinKai02-W04", forKey: "windowFontName")
        defaults.set("Helvetica", forKey: "previewFontName")
        defaults.set("Menlo", forKey: "codeFont")

        UserDefaultsManagement.migrateFontDefaultsIfNeeded()

        // Stored text faces are left alone whichever version wrote them.
        XCTAssertEqual(UserDefaults.standard.string(forKey: "fontName"), "TsangerJinKai02-W04")
        XCTAssertEqual(UserDefaults.standard.string(forKey: "windowFontName"), "TsangerJinKai02-W04")
        XCTAssertEqual(UserDefaultsManagement.previewFontName, "Helvetica")
        XCTAssertEqual(UserDefaultsManagement.codeFontName, "Menlo")
    }

    @MainActor
    func testAMissingChosenFaceIsKeptAndRendersTheFallback() {
        let defaults = UserDefaults.standard
        let original = defaults.object(forKey: "fontName")
        defer {
            if let original { defaults.set(original, forKey: "fontName") } else { defaults.removeObject(forKey: "fontName") }
        }

        // Absent right now, as a face is before it is installed or while a font
        // manager has yet to activate it. The choice must survive being read.
        defaults.set("NoSuchFace-Regular", forKey: "fontName")
        XCTAssertEqual(UserDefaultsManagement.fontName, "NoSuchFace-Regular")
        XCTAssertEqual(defaults.string(forKey: "fontName"), "NoSuchFace-Regular")
        XCTAssertEqual(UserDefaultsManagement.noteFont.fontName, NSFont.systemFont(ofSize: CGFloat(UserDefaultsManagement.fontSize)).fontName)

        // A fresh install starts on its first-run face by name, and a stored
        // system face stays even where TsangerJinKai02 is installed.
        defaults.removeObject(forKey: "fontName")
        XCTAssertEqual(UserDefaultsManagement.fontName, FontConfiguration.firstRunTextFont())
        defaults.set(FontConfiguration.fallbackFont, forKey: "fontName")
        XCTAssertEqual(UserDefaultsManagement.fontName, FontConfiguration.fallbackFont)
    }

    /// Both windows read fonts migrated before either opens.
    func testFontMigrationRunsAtLaunchForEitherWindow() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let delegate = try String(contentsOf: root.appendingPathComponent("Controllers/AppDelegate.swift"), encoding: .utf8)
        let start = try XCTUnwrap(delegate.range(of: "func applicationWillFinishLaunching("))
        let end = try XCTUnwrap(delegate.range(of: "\n    }\n", range: start.upperBound..<delegate.endIndex))
        XCTAssertTrue(delegate[start.upperBound..<end.lowerBound].contains("UserDefaultsManagement.migrateFontDefaultsIfNeeded()"))
        let controller = try String(contentsOf: root.appendingPathComponent("Controllers/ViewController.swift"), encoding: .utf8)
        XCTAssertFalse(controller.contains("migrateFontDefaultsIfNeeded()"), "runs once, at launch")
    }

    @MainActor
    func testTheDefaultFaceWaitingToBeInstalledSelectsItsRow() throws {
        guard !FontCatalog.isInstalled(family: FontCatalog.retiredBundledFamily) else {
            throw XCTSkip("TsangerJinKai02 is installed here, so there is no waiting row")
        }
        let defaults = UserDefaults.standard
        let original = defaults.object(forKey: "previewFontName")
        defaults.set(FontCatalog.retiredBundledFace, forKey: "previewFontName")
        defer {
            if let original { defaults.set(original, forKey: "previewFontName") } else { defaults.removeObject(forKey: "previewFontName") }
        }

        let controller = TypographyPrefsViewController()
        func popups(in view: NSView) -> [NSPopUpButton] {
            view.subviews.flatMap { child in
                if let popup = child as? NSPopUpButton { return [popup] }
                return popups(in: child)
            }
        }
        let preview = try XCTUnwrap(popups(in: controller.view).first { $0.action == NSSelectorFromString("previewFontChanged:") })
        XCTAssertEqual(preview.selectedItem?.tag, 9001, "The not-installed row, not an orphan copy of the name")
        XCTAssertEqual(preview.itemArray.filter { $0.representedObject as? String == FontCatalog.retiredBundledFace }.count, 1)
    }

    @MainActor
    func testShippedMenloCodeFontMovesToFollowText() {
        let defaults = UserDefaults.standard
        let keys = ["codeFont", "hasMigratedSystemFonts_v1", "hasMigratedCodeFontDefault_v1", "hasMigratedCodeFontToText_v1", "hasMigratedFontDefaults_v2"]
        let saved = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, saved) {
                if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
        }
        for key in ["hasMigratedSystemFonts_v1", "hasMigratedCodeFontDefault_v1", "hasMigratedFontDefaults_v2"] {
            defaults.set(true, forKey: key)
        }

        // Menlo was written by an earlier migration, so it is not a choice.
        defaults.set(false, forKey: "hasMigratedCodeFontToText_v1")
        defaults.set("Menlo", forKey: "codeFont")
        UserDefaultsManagement.migrateFontDefaultsIfNeeded()
        XCTAssertEqual(UserDefaultsManagement.codeFontName, FontConfiguration.followTextFont)
        XCTAssertTrue(UserDefaultsManagement.codeFollowsText)

        // Any other face was picked by someone and stays.
        defaults.set(false, forKey: "hasMigratedCodeFontToText_v1")
        defaults.set("Monaco", forKey: "codeFont")
        UserDefaultsManagement.migrateFontDefaultsIfNeeded()
        XCTAssertEqual(UserDefaultsManagement.codeFontName, "Monaco")
    }

    func testWindowAppearanceDoesNotOverwriteTheSavedPreviewMode() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("Controllers/ViewController.swift"), encoding: .utf8)
        let start = try XCTUnwrap(source.range(of: "override func viewDidAppear()"))
        let end = try XCTUnwrap(source.range(of: "private func installLiveResizeObserverIfNeeded", range: start.upperBound..<source.endIndex))
        let appearance = String(source[start.upperBound..<end.lowerBound])
        XCTAssertNil(appearance.range(of: #"sessionPreviewMode\s*=\s*false"#, options: .regularExpression))
        XCTAssertTrue(appearance.contains("enablePreview()"))
    }

    /// A launch by a double-clicked file returns from viewDidAppear before the
    /// saved preview is restored; with preview saved the body stayed blank
    /// until the preview button was clicked twice (#584). openFromFinder
    /// restores it once the file is selected and filled.
    func testAColdOpenFromFinderRestoresTheSavedPreview() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("Controllers/ViewController.swift"), encoding: .utf8)
        let start = try XCTUnwrap(source.range(of: "func openFromFinder(_ urls: [URL])"))
        let end = try XCTUnwrap(source.range(of: "private var declinedOpenedFolders", range: start.upperBound..<source.endIndex))
        let body = String(source[start.upperBound..<end.lowerBound])
        let fill = try XCTUnwrap(body.range(of: "self.editArea.fill(note: note, options: .silent)"))
        let after = String(body[fill.upperBound...])
        XCTAssertNotNil(
            after.range(of: #"if\s+opensAtLaunch,\s*self\.sessionPreviewMode\s*\{\s*self\.enablePreview\(\)"#, options: .regularExpression),
            "a cold open from Finder must enable the saved preview after the file is filled")
        XCTAssertNotNil(body.range(of: #"let\s+opensAtLaunch\s*=\s*self\.storageOutlineView\.isLaunch"#, options: .regularExpression))
    }

    @MainActor
    func testPreferencesWindowTracksAlwaysOnTopSetting() {
        let originalValue = UserDefaultsManagement.alwaysOnTop
        UserDefaultsManagement.alwaysOnTop = true

        let controller = PrefsWindowController()
        controller.show()

        defer {
            controller.window?.orderOut(nil)
            UserDefaultsManagement.alwaysOnTop = originalValue
            NotificationCenter.default.post(name: .alwaysOnTopChanged, object: nil)
        }

        XCTAssertEqual(controller.window?.level, .floating)

        UserDefaultsManagement.alwaysOnTop = false
        NotificationCenter.default.post(name: .alwaysOnTopChanged, object: nil)

        XCTAssertEqual(controller.window?.level, .normal)
    }

    /// Always On Top lives in the View menu alone (its settings row went on
    /// 2026-12-24), so the menu has to show whether it is on, a choice stored
    /// by an older version included.
    @MainActor
    func testTheViewMenuShowsWhetherTheWindowStaysOnTop() throws {
        let stored = UserDefaults.standard.object(forKey: "alwaysOnTop")
        defer {
            UserDefaults.standard.set(stored, forKey: "alwaysOnTop")
            NotificationCenter.default.post(name: .alwaysOnTopChanged, object: nil)
        }
        let menus = try XCTUnwrap(NSApp.mainMenu).items.compactMap(\.submenu)
        let item = try XCTUnwrap(menus.flatMap(\.items).first { $0.identifier?.rawValue == "viewMenu.alwaysOnTop" })
        UserDefaults.standard.set(true, forKey: "alwaysOnTop")
        item.menu?.update()
        XCTAssertEqual(item.state, .on)

        NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item)
        item.menu?.update()
        XCTAssertEqual(item.state, .off)
        XCTAssertEqual(UserDefaults.standard.object(forKey: "alwaysOnTop") as? Bool, false)
    }

    /// Early versions could store 3 for a Custom appearance no setting has
    /// offered for years: the panes were forced white and the text grey while
    /// the Appearance row read System. It follows the system now, and so does any value
    /// a later version may write.
    @MainActor
    func testAStoredAppearanceThisVersionDoesNotOfferFollowsTheSystem() throws {
        let appDelegate = try XCTUnwrap(NSApp.delegate as? AppDelegate)
        let stored = UserDefaults.standard.object(forKey: "appearanceType")
        defer {
            UserDefaults.standard.set(stored, forKey: "appearanceType")
            appDelegate.applyAppearance()
        }
        for value in [3, 9] {
            UserDefaults.standard.set(value, forKey: "appearanceType")
            XCTAssertEqual(UserDefaultsManagement.appearanceType, .System, "\(value)")
            appDelegate.applyAppearance()
            XCTAssertNil(NSApp.appearance, "\(value)")
            XCTAssertEqual(AppEnvironment.current.userData.isDark, NSApp.effectiveAppearance.isDark, "\(value)")
            XCTAssertEqual(Theme.textColor, Theme.Ink.primary, "\(value)")
            XCTAssertEqual(Theme.paneBackgroundColor, Theme.backgroundColor, "\(value)")

            let page = GeneralPrefsViewController()
            let dropdowns = Self.dropdowns(in: page.view)
            XCTAssertTrue(dropdowns.contains { $0.selectedItem?.title == I18n.str("System") }, "\(value)")
        }
    }

    @MainActor
    private static func dropdowns(in view: NSView) -> [PrefsDropdown] {
        view.subviews.flatMap { subview in (subview as? PrefsDropdown).map { [$0] } ?? dropdowns(in: subview) }
    }

    /// ⌘W then reopening the storyboard window used to leave Always on Top
    /// and live appearance changes without an observer: windowWillClose
    /// removed both and makeNew() never added them back.
    func testClosingTheStoryboardWindowKeepsItsObservers() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("Controllers/MainWindowController.swift"), encoding: .utf8)
        let start = try XCTUnwrap(source.range(of: "func windowWillClose("))
        let end = try XCTUnwrap(source.range(of: "\n    func ", range: start.upperBound..<source.endIndex))
        let close = String(source[start.upperBound..<end.lowerBound])
        XCTAssertFalse(close.contains("removeObserver"))
    }

    /// The iCloud library sits in a folder named after the bundle id, and a
    /// reader took `iCloud~com~tw93~miaoyan` in Settings for the developer's
    /// own iCloud account (2026-11-26). Settings names it as Finder does.
    /// With no name from the system, only MiaoYan's own container reads as
    /// MiaoYan; another app's container in the path keeps its id.
    func testOnlyMiaoYansOwnContainerIsCalledMiaoYan() {
        XCTAssertEqual(GeneralPrefsViewController.containerTitle("iCloud~com~tw93~miaoyan", systemName: "iCloud~com~tw93~miaoyan"), "MiaoYan")
        XCTAssertEqual(GeneralPrefsViewController.containerTitle("iCloud~md~obsidian", systemName: "iCloud~md~obsidian"), "iCloud~md~obsidian")
        XCTAssertEqual(GeneralPrefsViewController.containerTitle("iCloud~md~obsidian", systemName: "Obsidian"), "Obsidian")
    }

    func testNoteLocationNamesICloudFoldersAsFinderDoes() {
        let homes = ["/Users/me"]
        func shown(_ path: String) -> String {
            GeneralPrefsViewController.displayPath(path, homes: homes, iCloudDrive: "iCloud Drive") {
                $0 == "iCloud~com~tw93~miaoyan" ? "MiaoYan" : "Other"
            }
        }
        let container = "/Users/me/Library/Mobile Documents/iCloud~com~tw93~miaoyan"
        XCTAssertEqual(shown(container + "/Documents"), "iCloud Drive/MiaoYan")
        XCTAssertEqual(shown(container + "/Documents/Work/Plans"), "iCloud Drive/MiaoYan/Work/Plans")
        XCTAssertEqual(shown("/Users/me/Library/Mobile Documents/iCloud~md~obsidian/Documents/Vault"), "iCloud Drive/Other/Vault")
        XCTAssertEqual(shown("/Users/me/Library/Mobile Documents/com~apple~CloudDocs/Notes"), "iCloud Drive/Notes")
        XCTAssertEqual(shown("/Users/me/Library/Mobile Documents/com~apple~CloudDocs"), "iCloud Drive")
        XCTAssertEqual(shown(container + "/Library"), "~/Library/Mobile Documents/iCloud~com~tw93~miaoyan/Library")
        XCTAssertEqual(shown("/Users/me/Documents/Notes"), "~/Documents/Notes")
        XCTAssertEqual(shown("/Users/me"), "~")
        XCTAssertEqual(shown("/Volumes/Disk/Notes"), "/Volumes/Disk/Notes")
        for path in [container + "/Documents", "/Users/me/Documents"] {
            XCTAssertFalse(shown(path).contains("tw93"))
        }
    }

    @MainActor
    func testDropdownRowsAlignFlushWithSwitchAndButtonRows() {
        let dropdown = PrefsDropdown()
        dropdown.addOption("System", value: "system")
        let dropdownRow = PrefsRowView(title: "Theme", detail: "Appearance mode", controls: [dropdown])
        let buttonRow = PrefsRowView(
            title: "Storage", detail: "Notes folder", controls: [PrefsPillButton(title: "Change", target: nil, action: nil)])
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 480, height: 140))
        dropdownRow.frame = NSRect(x: 0, y: 70, width: 480, height: 64)
        buttonRow.frame = NSRect(x: 0, y: 0, width: 480, height: 64)
        container.addSubview(dropdownRow)
        container.addSubview(buttonRow)
        container.layoutSubtreeIfNeeded()

        let dropdownControlRight = dropdown.convert(dropdown.bounds, to: dropdownRow).maxX
        XCTAssertEqual(dropdownControlRight, dropdownRow.bounds.maxX, accuracy: 0.5)
    }

    @MainActor
    func testSystemAppearanceClearsStaleDarkStateWhenSwitchingFromDarkToSystem() throws {
        let appDelegate = try XCTUnwrap(NSApp.delegate as? AppDelegate)
        let previousType = UserDefaultsManagement.appearanceType
        let previousAppAppearance = NSApp.appearance
        let previousDark = AppEnvironment.current.userData.isDark
        defer {
            UserDefaultsManagement.appearanceType = previousType
            NSApp.appearance = previousAppAppearance
            AppEnvironment.current.userData.isDark = previousDark
        }

        UserDefaultsManagement.appearanceType = .Dark
        appDelegate.applyAppearance()
        XCTAssertTrue(AppEnvironment.current.userData.isDark)

        // Simulate clicking Settings > Appearance > System from inside a dark
        // drawing context while macOS itself is in its live system appearance.
        let opposite = NSAppearance(named: .darkAqua)
        opposite?.performAsCurrentDrawingAppearance {
            UserDefaultsManagement.appearanceType = .System
            appDelegate.applyAppearance()
        }

        XCTAssertNil(NSApp.appearance)
        XCTAssertEqual(AppEnvironment.current.userData.isDark, NSApp.effectiveAppearance.isDark)
    }

    @MainActor
    func testEditTextViewSystemAppearanceDoesNotDropBackToBackDarkToLightSwitch() throws {
        let previousType = UserDefaultsManagement.appearanceType
        let previousDark = AppEnvironment.current.userData.isDark
        let previousNote = EditTextView.note
        defer {
            UserDefaultsManagement.appearanceType = previousType
            AppEnvironment.current.userData.isDark = previousDark
            EditTextView.note = previousNote
        }

        UserDefaultsManagement.appearanceType = .System
        let vc = try XCTUnwrap(ViewController.shared())
        let editor = EditTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        editor.viewDelegate = vc

        let project = try XCTUnwrap(AppEnvironment.current.storage.getRootProject())
        let noteURL = project.url.appendingPathComponent("appearance-repro.md")
        try "# Repro\n".write(to: noteURL, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: noteURL) }
        let note = Note(url: noteURL, with: project)
        EditTextView.note = note

        editor.appearance = NSAppearance(named: .darkAqua)
        editor.applySystemAppearance()
        XCTAssertTrue(AppEnvironment.current.userData.isDark)

        // A real Dark -> Light flip arriving immediately (<0.3s) must never be
        // silently swallowed by a time-only debounce.
        editor.appearance = NSAppearance(named: .aqua)
        editor.applySystemAppearance()
        XCTAssertFalse(AppEnvironment.current.userData.isDark)

        // Even with no active note selected, a system switch must still update isDark.
        EditTextView.note = nil
        editor.appearance = NSAppearance(named: .darkAqua)
        editor.applySystemAppearance()
        XCTAssertTrue(AppEnvironment.current.userData.isDark)
    }

    @MainActor
    func testPreviewBackgroundFollowsLiveSystemAppearanceEvenIfCachedIsDarkIsStale() throws {
        let appDelegate = try XCTUnwrap(NSApp.delegate as? AppDelegate)
        let previousType = UserDefaultsManagement.appearanceType
        let previousDark = AppEnvironment.current.userData.isDark
        defer {
            UserDefaultsManagement.appearanceType = previousType
            AppEnvironment.current.userData.isDark = previousDark
        }

        UserDefaultsManagement.appearanceType = .System
        let systemIsDark = NSApp.effectiveAppearance.isDark
        AppEnvironment.current.userData.isDark = !systemIsDark

        let project = try XCTUnwrap(AppEnvironment.current.storage.getRootProject())
        let noteURL = project.url.appendingPathComponent("preview-appearance-repro.md")
        try "# Repro\n".write(to: noteURL, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: noteURL) }
        let note = Note(url: noteURL, with: project)
        let preview = MPreviewView(frame: NSRect(x: 0, y: 0, width: 400, height: 300), note: note, closure: {})

        appDelegate.syncSystemAppearanceIfNeeded()
        preview.updateAppearance()

        let expected = systemIsDark ? Theme.previewDarkBackgroundColor : Theme.backgroundColor
        XCTAssertEqual(AppEnvironment.current.userData.isDark, systemIsDark)
        XCTAssertEqual(preview.determineBackgroundColor(), expected)
    }

    @MainActor
    func testPrefsControlsWireAccessibilityMetadata() {
        let toggle = PrefsSwitch(target: nil, action: nil)
        let dropdown = PrefsDropdown()
        dropdown.addOption("System", value: "system")
        let button = PrefsPillButton(title: "Change", target: nil, action: nil)

        let switchRow = PrefsRowView(title: "Auto Save", detail: "Save edits automatically", controls: [toggle])
        XCTAssertEqual(toggle.accessibilitySubrole(), .switch)
        XCTAssertTrue((toggle.accessibilityTitleUIElement() as? NSTextField) === switchRow.titleLabel)
        XCTAssertEqual(toggle.accessibilityLabel(), "Auto Save")

        let mixedRow = PrefsRowView(title: "Language", detail: "Interface language", controls: [button, dropdown])
        XCTAssertTrue((dropdown.accessibilityTitleUIElement() as? NSTextField) === mixedRow.titleLabel)
        XCTAssertEqual(dropdown.accessibilityLabel(), "Language")
        XCTAssertTrue((button.accessibilityTitleUIElement() as? NSTextField) === mixedRow.titleLabel)
        XCTAssertEqual(button.title, "Change")

        let tabBar = PrefsTabBar(titles: ["General", "Editor", "Typography"])
        XCTAssertEqual(tabBar.accessibilityRole(), .tabGroup)
        XCTAssertEqual(tabBar.accessibilityChildren()?.count, 3)
        XCTAssertEqual(tabBar.accessibilityTabs()?.count, 3)
    }
}
