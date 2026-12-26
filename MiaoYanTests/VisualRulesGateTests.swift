import JavaScriptCore
import XCTest

@testable import MiaoYan

/// The app follows the family's visual standard (Kata `sumi`): alerts carry
/// no left stripe and a quote only its thin warm bar, nothing glows, and motion eases out at 0.12s
/// for feedback on the control under the pointer and 0.25s for what the
/// window shows, in the preview CSS and through `Theme.Motion` in Swift.
final class VisualRulesGateTests: XCTestCase {
    private let sheets = ["typography.css", "base.css", "theme-light.css", "theme-dark.css", "tocbot.css"]

    private func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    private func css(_ name: String) throws -> String {
        try source("Resources/DownView.bundle/css/\(name)")
    }

    /// The quote bar is a 3px rounded pill drawn by `::before` in a warm grey
    /// that starts and stops with the text, not the 4px full-height border it
    /// replaced (maintainer's pick, 2026-10-25).
    func testQuoteBarIsTheThinRoundedPill() throws {
        let text = try css("typography.css")
        let rule = try XCTUnwrap(text.range(of: #"\.heti blockquote::before\s*\{[^}]*\}"#, options: .regularExpression))
        let body = String(text[rule])
        XCTAssertNotNil(body.range(of: #"width:\s*3px"#, options: .regularExpression), body)
        XCTAssertNotNil(body.range(of: #"border-radius:\s*1\.5px"#, options: .regularExpression), body)
        XCTAssertNotNil(body.range(of: #"background:\s*var\(--quote-bar\)"#, options: .regularExpression), body)
        for name in ["theme-light.css", "theme-dark.css"] {
            XCTAssertNotNil(try css(name).range(of: #"--quote-bar:\s*#"#, options: .regularExpression), name)
        }
    }

    /// The preview shares one reading rhythm with the iPhone reader, tw93.fun
    /// and Weekly (maintainer 2026-11-04): 1.64 line height, the 30/24/20
    /// heading ladder as em of the body, a heading's next block pulled up to
    /// it, monospace code blocks a step down, and MiaoYan green links.
    func testPreviewSharesTheFamilyReadingRhythm() throws {
        let typography = try css("typography.css")
        let base = try css("base.css")
        let core = try XCTUnwrap(typography.range(of: #"\n\.heti \{[^}]*\}"#, options: .regularExpression))
        XCTAssertNotNil(typography[core].range(of: "line-height: 1.64;"), String(typography[core]))
        for (heading, size) in [("h1", "1.76em"), ("h2", "1.41em"), ("h3", "1.18em")] {
            let rule = try XCTUnwrap(typography.range(of: #"\.heti \#(heading) \{[^}]*\}"#, options: .regularExpression), heading)
            XCTAssertNotNil(typography[rule].range(of: "font-size: \(size);"), String(typography[rule]))
        }
        let pull = try XCTUnwrap(
            typography.range(
                of: #"#write :is\(h1, h2, h3, h4, h5, h6\) \+ :not\(h1, h2, h3, h4, h5, h6\) \{[^}]*\}"#,
                options: .regularExpression))
        XCTAssertNotNil(typography[pull].range(of: "margin-block-start: 0;"), String(typography[pull]))
        // CJK emphasis is marked with its lang and never slanted (Emphasis.markCJK).
        XCTAssertNotNil(typography.range(of: ".heti em:not([lang]) {"))
        XCTAssertNil(typography.range(of: ".heti em:not(:lang(zh))"))
        // Only CJK emphasis is bold: a bold rule for every `em` drew `*word*` as `***word***`.
        let everyEm = try XCTUnwrap(typography.range(of: #"\n\.heti em \{[^}]*\}"#, options: .regularExpression))
        XCTAssertNil(typography[everyEm].range(of: "font-weight"))
        // Links are told apart by the green alone; an underline at rest read ugly
        // (maintainer 2026-11-04).
        let link = try XCTUnwrap(typography.range(of: #"\n\.heti a,\n\.heti a:hover \{[^}]*\}"#, options: .regularExpression))
        XCTAssertNotNil(typography[link].range(of: "text-decoration: none;"), String(typography[link]))
        for css in [typography, base] { XCTAssertNil(css.range(of: "text-decoration: underline")) }
        let code = try XCTUnwrap(typography.range(of: #"\.heti pre code \{[^}]*\}"#, options: .regularExpression))
        XCTAssertNotNil(typography[code].range(of: "font-size: 0.86em;"), String(typography[code]))
        for name in sheets {
            XCTAssertNil(try css(name).range(of: "line-height: 1.74"), name)
        }
        XCTAssertNotNil(try css("theme-light.css").range(of: "--link-color: #1C5D33;"))
        XCTAssertNotNil(try css("theme-dark.css").range(of: "--link-color: #54C59F;"))
    }

    func testQuotesAndAlertsHaveNoLeftStripe() throws {
        let stripe = #"border-left\s*:\s*[1-9]"#
        for name in sheets {
            XCTAssertNil(try css(name).range(of: stripe, options: .regularExpression), name)
        }
        // PDF export restyles quotes on top of the preview.
        XCTAssertNil(try source("Business/HtmlManager.swift").range(of: stripe, options: .regularExpression))
    }

    /// No interface text is below 12pt: the note list's dates were 11pt in
    /// both windows of the time until 2026-11-06, while AGENTS.md already named the floor.
    @MainActor
    func testListDatesMeetTheTwelvePointFloor() {
        XCTAssertGreaterThanOrEqual(UserDefaultsManagement.dateFontSize, 12)
    }

    /// macOS turns every scroll view to the legacy track when a mouse is
    /// attached while the app runs; a style set once at launch left thick
    /// tracks beside the note list (maintainer 2026-12-01). Each goes back to
    /// overlay after the change, and one made later at the next window pass.
    @MainActor
    func testAScrollViewTheSystemTurnsLegacyGoesBackToOverlay() throws {
        try XCTSkipIf(OverlayScrollers.alwaysShown, "this Mac shows scroll bars Always")
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        scroll.hasVerticalScroller = true
        window.contentView?.addSubview(scroll)
        window.orderBack(nil)

        scroll.scrollerStyle = .legacy
        NotificationCenter.default.post(name: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(scroll.scrollerStyle, .overlay, "the change left the legacy track")

        let later = NSScrollView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        later.hasVerticalScroller = true
        later.scrollerStyle = .legacy
        window.contentView?.addSubview(later)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        NotificationCenter.default.post(name: NSWindow.didUpdateNotification, object: window)
        XCTAssertEqual(later.scrollerStyle, .overlay, "a scroll view made later kept the legacy track")
    }

    /// The preview's scroll bars are WebKit's: where the system would draw
    /// the legacy track, the page draws a thin thumb on no track, for the page
    /// and every inner scroller, set before the page draws.
    @MainActor
    func testThePreviewDrawsAThinThumbWhereTheSystemWouldDrawATrack() throws {
        let text = try css("base.css")
        for selector in ["html.thin-scrollers::-webkit-scrollbar,", "html.thin-scrollers ::-webkit-scrollbar {"] {
            XCTAssertTrue(text.contains(selector), selector)
        }
        let thumb = try XCTUnwrap(text.range(of: #"html\.thin-scrollers ::-webkit-scrollbar-thumb \{[^}]*\}"#, options: .regularExpression))
        XCTAssertTrue(text[thumb].contains("border-radius"))
        XCTAssertTrue(text.contains("html.thin-scrollers ::-webkit-scrollbar-corner {\n  background: transparent;"))
        XCTAssertEqual(
            MPreviewView.thinScrollersScript,
            "document.documentElement.classList.toggle('thin-scrollers', \(OverlayScrollers.replacesLegacy));")
        let preview = try source("Views/MPreviewView.swift")
        XCTAssertTrue(preview.contains("WKUserScript(source: Self.thinScrollersScript, injectionTime: .atDocumentStart"))

        // Split mode must hide the outer scrollbar even after thin-scrollers so
        // an attached mouse never paints two side-by-side scrollbars.
        let thinRange = try XCTUnwrap(text.range(of: "html.thin-scrollers::-webkit-scrollbar"))
        let splitRange = try XCTUnwrap(text.range(of: "html.miaoyan-split-mode::-webkit-scrollbar"))
        XCTAssertLessThan(thinRange.lowerBound, splitRange.lowerBound)
        XCTAssertTrue(text.contains("html.miaoyan-split-mode,\nbody.miaoyan-split-mode {\n  scrollbar-width: none !important;"))
    }

    /// The preview pane wraps a WKWebView that scrolls internally and draws its
    /// own scrollbar; enabling AppKit vertical scrollers on `previewScrollView`
    /// (or attaching `markdownView` before syncing its frame) flashed a spurious
    /// full-height NSScroller on preview switches.
    @MainActor
    func testThePreviewContainerNeverEnablesAppKitVerticalScrollers() throws {
        let controllerSource = try source("Controllers/ViewController.swift")
        XCTAssertFalse(controllerSource.contains("previewScroll.hasVerticalScroller = true"))

        let editorSource = try source("Controllers/ViewController+Editor.swift")
        XCTAssertFalse(editorSource.contains("previewScrollView?.hasVerticalScroller = true"))
        XCTAssertTrue(editorSource.contains("markdownView.superview === previewScroll.contentView"))

        let vc = try XCTUnwrap(ViewController.shared(), "the test host opened no storyboard window")
        let previewScroll = try XCTUnwrap(vc.previewScrollView)
        XCTAssertFalse(previewScroll.hasVerticalScroller)
        XCTAssertFalse(previewScroll.hasHorizontalScroller)

        let wasHidden = previewScroll.isHidden
        let previousWebView = vc.editArea.markdownView
        defer {
            vc.editArea.markdownView = previousWebView
            if let previousWebView {
                previewScroll.documentView = previousWebView
            }
            previewScroll.isHidden = wasHidden
        }

        // Simulate a stale WKWebView taller than the current preview container:
        // preparePreviewContainer must resize it to previewScroll.bounds before
        // attaching and keep AppKit scrollers off.
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("MiaoYanPreviewScroller-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let noteURL = tempDir.appendingPathComponent("sample.md")
        try "# Sample\n\nBody".write(to: noteURL, atomically: true, encoding: .utf8)
        let project = Project(url: tempDir, label: "scroller", isRoot: true)
        let note = Note(url: noteURL, with: project)
        note.load()

        let oversizedFrame = NSRect(x: 0, y: 0, width: max(previewScroll.bounds.width, 400), height: previewScroll.bounds.height + 240)
        let webView = MPreviewView(frame: oversizedFrame, note: note, closure: nil)
        vc.editArea.markdownView = webView
        vc.preparePreviewContainer(hidden: true)

        XCTAssertFalse(previewScroll.hasVerticalScroller)
        XCTAssertFalse(previewScroll.hasHorizontalScroller)
        XCTAssertTrue(previewScroll.documentView === webView)
        XCTAssertTrue(webView.superview === previewScroll.contentView)
        XCTAssertEqual(webView.frame, previewScroll.bounds)
    }

    /// Floating layers share one radius, and none of them uses a translucent
    /// `.hudWindow` material any more.
    func testFloatingLayersShareOneRadiusAndNoFrost() throws {
        XCTAssertTrue(try source("Views/Toast.swift").contains("cornerRadius: CGFloat = Theme.Metrics.floatingCornerRadius"))
        for path in ["Views/Toast.swift", "Views/ImagePreviewWindow.swift"] {
            XCTAssertFalse(try source(path).contains("material = .hudWindow"), path)
        }
    }

    /// Exports take the preview's green; an orange `--primary-color` from an
    /// older theme sat in the export CSS until 2026-11-06.
    func testExportCSSHasNoOrangeAccent() throws {
        XCTAssertFalse(try source("Business/HtmlManager.swift").lowercased().contains("#fd8258"))
    }

    /// WebKit before 15.4 (macOS 12.0 to 12.2, under the 12.0 deployment
    /// target) cannot parse `:has()`, and one selector it cannot parse drops
    /// the whole rule: `pre:has(.language-mermaid)` in a shared list took the
    /// diagram boxes' background and padding with it. A `:has()` selector is
    /// a rule of its own.
    func testAHasSelectorIsARuleOfItsOwn() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/DownView.bundle/css")
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { $0.hasSuffix(".css") && !$0.hasSuffix(".min.css") }
            .sorted()
        XCTAssertTrue(names.contains("diagrams.css"), "\(names)")
        let prelude = try NSRegularExpression(pattern: #"([^{};]+)\{"#)
        var checked = 0
        var shared: [String] = []
        for name in names {
            let text = try css(name).replacingOccurrences(of: #"/\*[\s\S]*?\*/"#, with: "", options: .regularExpression)
            for match in prelude.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                let selectors = (text as NSString).substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !selectors.hasPrefix("@"), selectors.contains(":has(") else { continue }
                checked += 1
                var depth = 0
                var count = 1
                for character in selectors {
                    if character == "(" {
                        depth += 1
                    } else if character == ")" {
                        depth -= 1
                    } else if character == ",", depth == 0 {
                        count += 1
                    }
                }
                if count > 1 { shared.append("\(name): \(selectors)") }
            }
        }
        XCTAssertGreaterThan(checked, 0, "the sheets still hold :has() rules, so the check reads real ones")
        XCTAssertEqual(shared, [])
    }

    func testNothingGlows() throws {
        for name in sheets {
            let text = try css(name)
            XCTAssertNil(text.range(of: "linear-gradient", options: .caseInsensitive), name)
            // A zero-offset blur is a glow; a floating layer's shadow drops.
            for line in text.components(separatedBy: .newlines) where line.contains("box-shadow") {
                XCTAssertNil(line.range(of: #"(:|,)\s*0\s+0\s+[1-9]"#, options: .regularExpression), "\(name): \(line)")
            }
        }
    }

    func testSwiftAnimationsUseThemeMotion() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let patterns = [
            #"context\.duration\s*=\s*[0-9]"#, #"easeOut\(duration:\s*[0-9]"#, #"easeInOut|\.easeIn\b|name:\s*\.easeIn\b"#,
        ]
        for folder in ["Controllers", "Views", "Helpers"] {
            let files = FileManager.default.enumerator(at: root.appendingPathComponent(folder), includingPropertiesForKeys: nil)
            while let url = files?.nextObject() as? URL {
                guard url.pathExtension == "swift" else { continue }
                let lines = try String(contentsOf: url, encoding: .utf8).components(separatedBy: .newlines)
                for (index, line) in lines.enumerated() {
                    for pattern in patterns where line.range(of: pattern, options: .regularExpression) != nil {
                        XCTFail("\(folder)/\(url.lastPathComponent):\(index + 1): \(line.trimmingCharacters(in: .whitespaces))")
                    }
                }
            }
        }
    }

    func testMotionEasesOutAtTwoDurations() throws {
        for name in sheets {
            for line in try css(name).components(separatedBy: .newlines) where line.contains("transition:") {
                let parts = line.split(separator: ":", maxSplits: 1)[1].split(separator: ",")
                for part in parts {
                    let words = part.split(whereSeparator: \.isWhitespace).map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: ";")) }
                    XCTAssertTrue(words.contains("ease-out"), "\(name): \(line)")
                    XCTAssertTrue(words.contains("0.12s") || words.contains("0.25s"), "\(name): \(line)")
                }
            }
        }
    }

    /// Mermaid, PlantUML and Markmap take their colours from theme-config.js,
    /// which kept the cool greys from before the warm paper palette, so a
    /// PlantUML diagram painted a bluish box inside the warm --diagram-bg.
    /// Its backgrounds now are the sheets' own values; diagram text in dark
    /// stays #E7E9EA (maintainer 2026-11-05).
    func testDiagramPaletteIsTheWarmPaper() throws {
        let context = try XCTUnwrap(JSContext())
        context.evaluateScript("var window = this;")
        context.evaluateScript(try source("Resources/DownView.bundle/js/theme-config.js"))
        func variable(_ sheet: String, _ name: String) throws -> String {
            let text = try css(sheet)
            let range = try XCTUnwrap(text.range(of: name + #":\s*#[0-9A-Fa-f]{6}"#, options: .regularExpression), "\(sheet) \(name)")
            return String(text[range].suffix(7)).lowercased()
        }
        for (dark, sheet) in [(false, "theme-light.css"), (true, "theme-dark.css")] {
            let colors = try XCTUnwrap(context.evaluateScript("ThemeColors.getThemeColors(\(dark))").toDictionary() as? [String: String])
            XCTAssertEqual(colors["diagramBg"]?.lowercased(), try variable(sheet, "--diagram-bg"), sheet)
            XCTAssertEqual(colors["codeBg"]?.lowercased(), try variable(sheet, "--code-bg"), sheet)
            XCTAssertEqual(colors["background"]?.lowercased(), try variable(sheet, "--bg-color"), sheet)
            XCTAssertEqual(colors["primaryColor"]?.lowercased(), try variable(sheet, "--mermaid-node-bg"), sheet)
            let skin = try XCTUnwrap(context.evaluateScript("ThemeColors.getPlantUMLSkinparams(\(dark))").toString())
            XCTAssertTrue(skin.contains("skinparam backgroundColor \(colors["diagramBg"] ?? "")"), "PlantUML paints no box of its own")
        }
        XCTAssertEqual(context.evaluateScript("ThemeColors.getThemeColors(true).textColor").toString(), "#E7E9EA")
        let cool = ["#2f353d", "#323a42", "#23282d", "#282e33", "#f7f7f7", "#d0d7e2", "#f0f3f6", "#49515a", "#252b31", "#2c3238", "#30363d", "#1f2933", "#f6f8fa", "#e8e8e8"]
        for file in ["Resources/DownView.bundle/js/theme-config.js", "Resources/DownView.bundle/css/diagrams.css"] {
            let text = try source(file).lowercased()
            for grey in cool { XCTAssertFalse(text.contains(grey), "\(file): \(grey)") }
        }
    }

    /// The page sets its own PlantUML colours, so the note's `skinparam` is
    /// taken out; a block lost its first line only and drew a syntax error.
    func testAWholeSkinparamBlockIsTakenOut() throws {
        let context = try XCTUnwrap(JSContext())
        context.evaluateScript("var sent; var window = { plantumlEncoder: { encode: function(text) { sent = text; return ''; } } };")
        context.evaluateScript("var document = { addEventListener: function() {}, readyState: 'loading' };")
        context.evaluateScript(try source("Resources/DownView.bundle/js/diagram-handler.js") + "\nvar handler = window.DiagramHandler || DiagramHandler;")
        func sent(_ diagram: String) throws -> String {
            context.setObject(diagram, forKeyedSubscript: "diagram" as NSString)
            context.evaluateScript("handler.plantumlImageURL({ dataset: { originalContent: diagram } }, false)")
            return try XCTUnwrap(context.objectForKeyedSubscript("sent").toString())
        }
        let block = "@startuml\nskinparam class {\n  BackgroundColor<<x>> red\n  Arrow {\n    Color blue\n  }\n}\nskinparam shadowing false\nclass A {\n  skinparam: int\n}\n@enduml"
        XCTAssertEqual(try sent(block), "\n@startuml\nclass A {\n  skinparam: int\n}\n@enduml")
        XCTAssertEqual(try sent("skinparam class { BackgroundColor red }\nA -> B: set skinparam x"), "\nA -> B: set skinparam x")
        XCTAssertEqual(try sent("skinparam class {\nclass A"), "\nclass A", "a block never closed does not take the diagram with it")
    }

    /// Every document icon Info.plist names ships in the app. `Markdown.icns` was deleted in 2020 while
    /// the plist kept naming it, so Finder drew `.md` files as a blank page for years.
    func testEveryDeclaredDocumentIconShipsInTheBundle() throws {
        let types = try XCTUnwrap(Bundle.main.infoDictionary?["CFBundleDocumentTypes"] as? [[String: Any]])
        XCTAssertFalse(types.isEmpty)
        for type in types {
            guard let icon = type["CFBundleTypeIconFile"] as? String else { continue }
            let name = (icon as NSString).deletingPathExtension
            XCTAssertNotNil(Bundle.main.url(forResource: name, withExtension: "icns"), "\(icon).icns is declared but not bundled")
        }
    }

    @MainActor
    func testDestructiveAlertClearsReturnKeyEquivalent() {
        let safe = MiaoYanAlert.make(message: "Save changes?", buttons: ["Save", "Cancel"])
        XCTAssertEqual(safe.buttons.first?.keyEquivalent, "\r")
        XCTAssertEqual(safe.buttons.last?.keyEquivalent, "\u{1b}")

        let destructive = MiaoYanAlert.make(
            message: "Move to Trash?",
            style: .warning,
            buttons: ["Move to Trash", "Cancel"],
            returnConfirms: false
        )
        XCTAssertEqual(destructive.buttons.first?.keyEquivalent, "")
        XCTAssertEqual(destructive.buttons.last?.keyEquivalent, "\u{1b}")
    }

    @MainActor
    func testOverlayScrollersApplyRespectsAlwaysShown() {
        let defaults = UserDefaults.standard
        let original = defaults.object(forKey: "AppleShowScrollBars")
        defer {
            if let original {
                defaults.set(original, forKey: "AppleShowScrollBars")
            } else {
                defaults.removeObject(forKey: "AppleShowScrollBars")
            }
        }

        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 200, height: 120))
        scroll.hasVerticalScroller = true

        defaults.set("Always", forKey: "AppleShowScrollBars")
        scroll.scrollerStyle = .legacy
        OverlayScrollers.apply(to: scroll)
        XCTAssertEqual(scroll.scrollerStyle, .legacy)

        defaults.set("Automatic", forKey: "AppleShowScrollBars")
        OverlayScrollers.apply(to: scroll)
        XCTAssertEqual(scroll.scrollerStyle, .overlay)
    }

    @MainActor
    func testMotionDurationRespectsReduceMotion() {
        let previous = Theme.Motion.reducesMotion
        defer { Theme.Motion.reducesMotion = previous }

        Theme.Motion.reducesMotion = { false }
        XCTAssertEqual(Theme.Motion.duration(Theme.Motion.feedback), Theme.Motion.feedback)
        XCTAssertEqual(Theme.Motion.duration(Theme.Motion.change), Theme.Motion.change)

        Theme.Motion.reducesMotion = { true }
        XCTAssertEqual(Theme.Motion.duration(Theme.Motion.feedback), 0)
        XCTAssertEqual(Theme.Motion.duration(Theme.Motion.change), 0)
    }

    private func srgbLuminance(_ color: NSColor) throws -> Double {
        let srgb = try XCTUnwrap(color.usingColorSpace(.sRGB))
        func linearize(_ channel: CGFloat) -> Double {
            let value = Double(channel)
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linearize(srgb.redComponent)
            + 0.7152 * linearize(srgb.greenComponent)
            + 0.0722 * linearize(srgb.blueComponent)
    }

    private func contrastRatio(_ first: NSColor, _ second: NSColor) throws -> Double {
        let lum1 = try srgbLuminance(first)
        let lum2 = try srgbLuminance(second)
        return (max(lum1, lum2) + 0.05) / (min(lum1, lum2) + 0.05)
    }

    private func srgbColor(_ hex: UInt32) -> NSColor {
        NSColor(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }

    /// Dark `Theme.Ink.tertiary` sits over raised dark surfaces (Settings cards `#282724`
    /// and selected rows `#2E2D2B`), so it must clear WCAG AA 4.5:1 on both while staying
    /// clearly quieter than `Theme.Ink.secondary`.
    @MainActor
    func testDarkTertiaryInkClearsWCAGAAOnRaisedDarkSurfaces() throws {
        let dark = try XCTUnwrap(NSAppearance(named: .darkAqua))
        let tertiary = Theme.Ink.tertiary.resolvedColor(for: dark)
        let secondary = Theme.Ink.secondary.resolvedColor(for: dark)
        let cardSurface = Theme.Settings.cardSurface.resolvedColor(for: dark)
        let selectionSurface = srgbColor(0x2E2D2B)
        let darkPaper = Theme.paper.resolvedColor(for: dark)

        XCTAssertGreaterThanOrEqual(try contrastRatio(tertiary, cardSurface), 4.5)
        XCTAssertGreaterThanOrEqual(try contrastRatio(tertiary, srgbColor(0x282724)), 4.5)
        XCTAssertGreaterThanOrEqual(try contrastRatio(tertiary, selectionSurface), 4.5)
        XCTAssertLessThan(try contrastRatio(tertiary, darkPaper), try contrastRatio(secondary, darkPaper) - 1.5)
    }

    /// Main menu items carry unique shortcuts and dialog-opening actions carry a trailing ellipsis
    /// across the base storyboard and every translated `Main.strings`.
    func testMainMenuHasNoShortcutCollisionsAndConsistentEllipses() throws {
        let storyboard = try source("Resources/Localization/Base.lproj/Main.storyboard")
        let document = try XMLDocument(xmlString: storyboard)
        let mainMenu = try XCTUnwrap(try document.nodes(forXPath: "//menu[@key='mainMenu']").first as? XMLElement)
        let menuItems = try mainMenu.nodes(forXPath: ".//menuItem").compactMap { $0 as? XMLElement }

        var seenShortcuts: [String: String] = [:]
        for item in menuItems {
            let title = item.attribute(forName: "title")?.stringValue ?? ""
            let rawKey =
                item.attribute(forName: "keyEquivalent")?.stringValue
                ?? item.elements(forName: "string").first { $0.attribute(forName: "key")?.stringValue == "keyEquivalent" }?.stringValue?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                ?? ""
            guard !rawKey.isEmpty else { continue }

            var modifiers: Set<String> = []
            if let mask = item.elements(forName: "modifierMask").first {
                for mod in ["control", "option", "shift", "command"] where mask.attribute(forName: mod)?.stringValue == "YES" {
                    modifiers.insert(mod)
                }
            } else {
                modifiers.insert("command")
            }
            if rawKey.count == 1, rawKey == rawKey.uppercased(), rawKey != rawKey.lowercased() {
                modifiers.insert("shift")
            }
            let signature = "\(rawKey.lowercased())|\(modifiers.sorted().joined(separator: "+"))"
            if let previous = seenShortcuts[signature] {
                XCTFail("Duplicate mainMenu shortcut \(signature): '\(previous)' and '\(title)'")
            }
            seenShortcuts[signature] = title
        }

        let ellipsisIDs = ["BWp-m7-ySj", "imP-fl-mn1"]
        for itemID in ellipsisIDs {
            let item = try XCTUnwrap(menuItems.first { $0.attribute(forName: "id")?.stringValue == itemID }, itemID)
            let title = try XCTUnwrap(item.attribute(forName: "title")?.stringValue, itemID)
            XCTAssertTrue(title.hasSuffix("\u{2026}"), "Base.lproj \(itemID) missing ellipsis: \(title)")
        }

        for locale in ["de", "es", "fr", "ja", "ko", "zh-Hans", "zh-Hant"] {
            let table = try source("Resources/Localization/\(locale).lproj/Main.strings")
            for itemID in ellipsisIDs {
                let pattern = "\"\(NSRegularExpression.escapedPattern(for: itemID))\\.title\"\\s*=\\s*\"([^\"]*)\";"
                let regex = try NSRegularExpression(pattern: pattern)
                let match = try XCTUnwrap(regex.firstMatch(in: table, range: NSRange(table.startIndex..., in: table)), "\(locale) \(itemID)")
                let valueRange = try XCTUnwrap(Range(match.range(at: 1), in: table))
                let value = String(table[valueRange])
                XCTAssertTrue(value.hasSuffix("\u{2026}"), "\(locale) \(itemID) missing ellipsis: \(value)")
            }
        }
    }
}
