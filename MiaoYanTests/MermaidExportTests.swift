import Network
import PDFKit
import WebKit
import XCTest

@testable import MiaoYan

@available(macOS 12.0, *)
final class MermaidExportTests: XCTestCase {
    private var tempDirectory: URL!
    private var downViewBundleURL: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MiaoYan Mermaid Export Tests \(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)

        downViewBundleURL = try XCTUnwrap(
            Bundle.main.url(forResource: "DownView", withExtension: "bundle"),
            "DownView.bundle must be present in the test host app")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDirectory)
        try super.tearDownWithError()
    }

    @MainActor
    func testRenderedMermaidSurvivesExportReloadWithoutOrphanError() async throws {
        let webView = makeWebView()
        let sourceURL = try writePage(
            named: "source",
            mermaid: """
                flowchart LR
                A["Normal diagram A"] --> B["Normal diagram B"]
                """)

        webView.loadFileURL(sourceURL, allowingReadAccessTo: URL(fileURLWithPath: "/"))
        try await waitForMermaid(in: webView, expectedURL: sourceURL, expectedPage: "source")

        let initialState = try await readState(from: webView)
        XCTAssertEqual(initialState.rendered, "true")
        XCTAssertEqual(initialState.diagramSVGCount, 1)
        XCTAssertEqual(initialState.orphanErrorContainerCount, 0)

        let rawRenderedHTML = try await webView.evaluateJavaScript("document.documentElement.outerHTML")
        let renderedHTML = try XCTUnwrap(rawRenderedHTML as? String)
        let reloadHTML = renderedHTML.replacingOccurrences(
            of: "data-miaoyan-test-page=\"source\"",
            with: "data-miaoyan-test-page=\"export-reload\"")
        XCTAssertNotEqual(reloadHTML, renderedHTML)
        let reloadURL = tempDirectory.appendingPathComponent("export-reload.html")
        try reloadHTML.write(to: reloadURL, atomically: true, encoding: .utf8)

        webView.loadFileURL(reloadURL, allowingReadAccessTo: URL(fileURLWithPath: "/"))
        try await waitForMermaid(
            in: webView,
            expectedURL: reloadURL,
            expectedPage: "export-reload")

        let reloadedState = try await readState(from: webView)
        XCTAssertEqual(reloadedState.rendered, "true")
        XCTAssertEqual(reloadedState.diagramSVGCount, 1)
        XCTAssertEqual(reloadedState.orphanErrorContainerCount, 0)
        XCTAssertEqual(reloadedState.errorNodeCount, 0)
    }

    @MainActor
    func testInvalidMermaidFallsBackWithoutOrphanError() async throws {
        let webView = makeWebView()
        let sourceURL = try writePage(
            named: "invalid-source",
            mermaid: "flowchart ??? definitely invalid")

        webView.loadFileURL(sourceURL, allowingReadAccessTo: URL(fileURLWithPath: "/"))
        try await waitForMermaid(
            in: webView,
            expectedURL: sourceURL,
            expectedPage: "invalid-source")

        let state = try await readState(from: webView)
        XCTAssertEqual(state.rendered, "failed")
        XCTAssertTrue(state.hasSourceFallback)
        XCTAssertEqual(state.diagramSVGCount, 0)
        XCTAssertEqual(state.orphanErrorContainerCount, 0)
        XCTAssertEqual(state.errorNodeCount, 0)
    }

    @MainActor
    func testRepeatedImageExportPreparesWideTablesEveryTime() async throws {
        let previousPPT = UserDefaultsManagement.magicPPT
        let previousExportPPT = UserDefaultsManagement.isOnExportPPT
        UserDefaultsManagement.magicPPT = false
        UserDefaultsManagement.isOnExportPPT = false
        defer {
            UserDefaultsManagement.magicPPT = previousPPT
            UserDefaultsManagement.isOnExportPPT = previousExportPPT
        }
        let project = Project(url: tempDirectory, label: "export-test", isRoot: true)
        let noteURL = tempDirectory.appendingPathComponent("wide-table.md")
        let token = String(repeating: "W", count: 100)
        try "| First | Second |\n| --- | --- |\n| \(token) | \(token) |".write(to: noteURL, atomically: true, encoding: .utf8)
        let note = Note(url: noteURL, with: project)
        let preview = ExportTestPreviewView(frame: CGRect(x: 0, y: 0, width: 600, height: 400), note: note, closure: nil)
        let page = """
            <!doctype html><html><head>
            <link rel="stylesheet" href="\(downViewBundleURL.appendingPathComponent("css/typography.css").absoluteString)">
            <link rel="stylesheet" href="\(downViewBundleURL.appendingPathComponent("css/base.css").absoluteString)">
            <script src="\(downViewBundleURL.appendingPathComponent("js/common.js").absoluteString)"></script>
            </head><body><div class="heti" id="write">
            <table><thead><tr><th>First</th><th>Second</th></tr></thead>
            <tbody><tr><td>\(token)</td><td>\(token)</td></tr></tbody></table>
            </div><script>MiaoYanCommon.wrapWideTables();</script></body></html>
            """
        let pageURL = tempDirectory.appendingPathComponent("wide-table.html")
        try page.write(to: pageURL, atomically: true, encoding: .utf8)
        preview.loadFileURL(pageURL, allowingReadAccessTo: URL(fileURLWithPath: "/"))
        let controller = ExportTestViewController()
        controller.view = NSView(frame: preview.frame)
        defer { controller.toastDismiss() }

        let deadline = Date().addingTimeInterval(10)
        var hasTable = false
        while Date() < deadline {
            hasTable = (try? await preview.evaluateJavaScript("!!document.querySelector('.table-scroll > table')") as? Bool) == true
            if hasTable { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTAssertTrue(hasTable)
        guard hasTable else { return }

        let geometry = """
            (function() {
                const wrapper = document.querySelector('.table-scroll');
                const table = wrapper.querySelector('table');
                return { overflow: getComputedStyle(wrapper).overflowX,
                         layout: getComputedStyle(table).tableLayout,
                         wrapperWidth: wrapper.getBoundingClientRect().width,
                         tableWidth: table.getBoundingClientRect().width };
            })()
            """
        let originalRaw = try await preview.evaluateJavaScript(geometry)
        let original = try XCTUnwrap(originalRaw as? [String: Any])
        XCTAssertGreaterThan(try XCTUnwrap(original["tableWidth"] as? Double), try XCTUnwrap(original["wrapperWidth"] as? Double))

        for attempt in 1...2 {
            var cleanupAction: (() -> Void)?
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                preview.performExport(viewController: controller) { cleanup in
                    cleanupAction = cleanup
                    continuation.resume()
                }
            }
            let cleanup = try XCTUnwrap(cleanupAction)
            let stateRaw = try await preview.evaluateJavaScript(geometry)
            let state = try XCTUnwrap(stateRaw as? [String: Any])
            cleanup()
            XCTAssertEqual(state["overflow"] as? String, "visible", "Export \(attempt)")
            XCTAssertEqual(state["layout"] as? String, "fixed", "Export \(attempt)")
            XCTAssertLessThanOrEqual(try XCTUnwrap(state["tableWidth"] as? Double), try XCTUnwrap(state["wrapperWidth"] as? Double) + 1, "Export \(attempt)")
            let restoredRaw = try await preview.evaluateJavaScript(geometry)
            let restored = try XCTUnwrap(restoredRaw as? [String: Any])
            XCTAssertEqual(restored["overflow"] as? String, "auto")
        }
    }

    /// A system light/dark switch changed only the body class of a preview
    /// it did not reload, so `html` and `#write` kept
    /// the old theme, diagrams kept their old palette, and the native
    /// layers around the page kept the old paper.
    @MainActor
    func testAppearanceSwitchRethemesThePageInPlace() async throws {
        let previousType = UserDefaultsManagement.appearanceType
        let previousDark = UserDataService.instance.isDark
        UserDefaultsManagement.appearanceType = .System
        UserDataService.instance.isDark = false
        defer {
            UserDefaultsManagement.appearanceType = previousType
            UserDataService.instance.isDark = previousDark
        }
        let project = Project(url: tempDirectory, label: "appearance-test", isRoot: true)
        let note = Note(url: tempDirectory.appendingPathComponent("a.md"), with: project)
        let preview = ExportTestPreviewView(frame: CGRect(x: 0, y: 0, width: 600, height: 400), note: note, closure: nil)
        let js = downViewBundleURL.appendingPathComponent("js", isDirectory: true)
        let scripts = ["mermaid.min.js", "plantuml-encoder.min.js", "theme-config.js", "common.js", "theme-manager.js", "diagram-handler.js"]
            .map { "<script src=\"\(js.appendingPathComponent($0).absoluteString)\"></script>" }.joined()
        let page = """
            <!doctype html><html><head><meta charset="utf-8">\(scripts)</head><body>
            <div class="markdown-body heti" id="write">
            <pre><code class="language-mermaid">flowchart LR
            A --> B</code></pre>
            <pre><code class="language-plantuml">Alice -> Bob: Hi</code></pre>
            </div>
            <script>\(Self.plantumlStub)</script>
            <script>
            DiagramHandler.initializeMermaid().then(function() { DiagramHandler.initializePlantUML(); window.__ready = true; });
            </script></body></html>
            """
        let pageURL = tempDirectory.appendingPathComponent("appearance.html")
        try page.write(to: pageURL, atomically: true, encoding: .utf8)
        preview.loadFileURL(pageURL, allowingReadAccessTo: URL(fileURLWithPath: "/"))
        try await waitFor(preview, "window.__ready === true")

        let state = """
            (function() {
                const write = document.getElementById('write');
                const svg = document.querySelector('.language-mermaid svg');
                const node = window.ThemeColors.getThemeColors(true).primaryColor.toLowerCase();
                return {
                    marked: [document.documentElement, document.body, write].filter((el) => el.classList.contains('darkmode')).length,
                    nodeVariable: document.documentElement.style.getPropertyValue('--mermaid-node-bg').trim().toLowerCase() === node,
                    svgDark: !!svg && svg.outerHTML.toLowerCase().includes(node),
                    plantuml: Array.from(document.querySelectorAll('img.plantuml-image'), (img) => img.getAttribute('src'))
                };
            })();
            """
        let lightRaw = try await preview.evaluateJavaScript(state)
        let light = try XCTUnwrap(lightRaw as? [String: Any])
        XCTAssertEqual(light["marked"] as? Int, 0)
        XCTAssertEqual(light["svgDark"] as? Bool, false)

        UserDataService.instance.isDark = true
        preview.updateAppearance()
        try await waitFor(preview, "document.querySelector('.language-mermaid[data-processed=\"true\"] svg') !== null && document.documentElement.classList.contains('darkmode')")
        let darkRaw = try await preview.evaluateJavaScript(state)
        let dark = try XCTUnwrap(darkRaw as? [String: Any])
        XCTAssertEqual(dark["marked"] as? Int, 3, "html, body and #write")
        XCTAssertEqual(dark["nodeVariable"] as? Bool, true)
        XCTAssertEqual(dark["svgDark"] as? Bool, true, "the flowchart is drawn again in the dark palette")
        XCTAssertEqual(light["plantuml"] as? [String], [Self.plantumlLight])
        // The light image stays until the dark one has loaded.
        try await waitFor(preview, "document.querySelector('img.plantuml-image').getAttribute('src') === \(HtmlManager.jsStringLiteral(Self.plantumlDark))")
        let afterRaw = try await preview.evaluateJavaScript(state)
        let after = try XCTUnwrap(afterRaw as? [String: Any])
        XCTAssertEqual(after["plantuml"] as? [String], [Self.plantumlDark], "the PlantUML image is asked for again with the dark skin")
        XCTAssertEqual(rgb(preview.value(forKey: "underPageBackgroundColor") as? NSColor), resolved(Theme.previewDarkBackgroundColor, in: preview))
        XCTAssertEqual(rgb(preview.layer?.backgroundColor.flatMap(NSColor.init(cgColor:))), resolved(Theme.previewDarkBackgroundColor, in: preview))

        UserDataService.instance.isDark = false
        preview.updateAppearance()
        try await waitFor(preview, "!document.documentElement.classList.contains('darkmode')")
        XCTAssertEqual(rgb(preview.value(forKey: "underPageBackgroundColor") as? NSColor), resolved(Theme.backgroundColor, in: preview))
        XCTAssertEqual(rgb(preview.layer?.backgroundColor.flatMap(NSColor.init(cgColor:))), resolved(Theme.backgroundColor, in: preview))
    }

    /// A light or dark switch in the storyboard window loaded the preview
    /// again (the editor's `applySystemAppearance` refilled it), which put
    /// the reader back at the top of the note. A page already showing the
    /// note now switches in place.
    @MainActor
    func testStoryboardAppearanceSwitchKeepsThePreviewPage() async throws {
        let previous = (
            type: UserDefaultsManagement.appearanceType, dark: UserDataService.instance.isDark,
            preview: UserDefaultsManagement.preview, split: UserDefaultsManagement.splitViewMode,
            presentation: UserDefaultsManagement.presentation, ppt: UserDefaultsManagement.magicPPT,
            note: EditTextView.note
        )
        // The modes are one setting underneath: turning PPT off resets it.
        UserDefaultsManagement.appearanceType = .System
        UserDataService.instance.isDark = false
        UserDefaultsManagement.magicPPT = false
        UserDefaultsManagement.splitViewMode = false
        UserDefaultsManagement.preview = true
        defer {
            UserDefaultsManagement.appearanceType = previous.type
            UserDataService.instance.isDark = previous.dark
            UserDefaultsManagement.magicPPT = previous.ppt
            if !previous.ppt {
                UserDefaultsManagement.presentation = previous.presentation
                UserDefaultsManagement.preview = previous.preview
            }
            UserDefaultsManagement.splitViewMode = previous.split
            EditTextView.note = previous.note
        }
        let project = Project(url: tempDirectory, label: "appearance-test", isRoot: true)
        let noteURL = tempDirectory.appendingPathComponent("long.md")
        let paragraphs = (1...80).map { "Paragraph \($0) of a note long enough to scroll." }.joined(separator: "\n\n")
        try "# Title\n\n\(paragraphs)".write(to: noteURL, atomically: true, encoding: .utf8)
        let note = Note(url: noteURL, with: project)
        note.load()

        let preview = LoadCountingPreviewView(frame: CGRect(x: 0, y: 0, width: 600, height: 400), note: note, closure: nil)
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline, !preview.canUpdateAppearanceInPlace(showing: note) {
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTAssertTrue(preview.canUpdateAppearanceInPlace(showing: note), "the preview loaded the note")
        try await waitFor(preview, "document.readyState === 'complete' && !!window.ThemeConfig && document.querySelectorAll('#write p').length > 40")
        let scrolledRaw = try await preview.evaluateJavaScript(
            """
            window.__samePage = true;
            window.__rethemes = 0;
            const retheme = DiagramHandler.retheme.bind(DiagramHandler);
            DiagramHandler.retheme = function() { window.__rethemes += 1; return retheme(); };
            window.scrollTo(0, 900);
            window.scrollY
            """)
        let scrolled = try XCTUnwrap(scrolledRaw as? Double)
        XCTAssertGreaterThan(scrolled, 0)

        let controller = ExportTestViewController()
        let editor = EditTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        controller.editArea = editor
        controller.notesTableView = NotesTableView(frame: .zero)
        controller.notesListCustomView = NSView()
        editor.viewDelegate = controller
        editor.markdownView = preview
        EditTextView.note = note
        XCTAssertTrue(editor.isPreviewModeActive)
        let loads = preview.loads

        editor.appearance = NSAppearance(named: .darkAqua)
        editor.applySystemAppearance()
        try await waitFor(preview, "document.documentElement.classList.contains('darkmode') && document.body.classList.contains('darkmode')")
        let afterRaw = try await preview.evaluateJavaScript("({ same: window.__samePage === true, y: window.scrollY })")
        let after = try XCTUnwrap(afterRaw as? [String: Any])
        XCTAssertEqual(after["same"] as? Bool, true, "the page was not loaded again")
        XCTAssertEqual(after["y"] as? Double, scrolled, "the reader stays where they were")
        XCTAssertEqual(preview.loads, loads)
        XCTAssertTrue(UserDataService.instance.isDark)

        // MainWindowController asks the preview for the same switch again
        // after the editor did; the page draws its diagrams once.
        preview.updateAppearance()
        _ = try await preview.evaluateJavaScript("true")
        let rethemes = try await preview.evaluateJavaScript("window.__rethemes")
        XCTAssertEqual(rethemes as? Int, 1)

        // Light or Dark picked in Settings built a new preview instead.
        UserDefaultsManagement.appearanceType = .Light
        UserDataService.instance.isDark = false
        editor.applyChosenAppearance()
        XCTAssertTrue(editor.markdownView === preview, "the preview stays")
        try await waitFor(preview, "!document.documentElement.classList.contains('darkmode')")
        let chosenRaw = try await preview.evaluateJavaScript("({ same: window.__samePage === true, y: window.scrollY })")
        let chosen = try XCTUnwrap(chosenRaw as? [String: Any])
        XCTAssertEqual(chosen["same"] as? Bool, true)
        XCTAssertEqual(chosen["y"] as? Double, scrolled)
    }

    /// The find bar showed 0/0 for a query with no match but kept the count of
    /// the one before, so Return moved on to "2/3".
    @MainActor
    func testTheFindBarForgetsItsCountWhenNothingMatches() async throws {
        let project = Project(url: tempDirectory, label: "find-test", isRoot: true)
        let note = Note(url: tempDirectory.appendingPathComponent("a.md"), with: project)
        let preview = ExportTestPreviewView(frame: CGRect(x: 0, y: 0, width: 600, height: 400), note: note, closure: nil)
        let window = PdfExportController.makeOffscreenWindow(contentRect: preview.frame)
        window.contentView = preview
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        preview.loadHTMLString("<!doctype html><body><nav class=\"toc-nav\">foo</nav><div id=\"write\"><p>foo foo foo</p></div></body>", baseURL: nil)
        try await waitFor(preview, "document.readyState === 'complete' && document.querySelectorAll('p').length === 1")
        preview.showSearchBar()
        let bar = try XCTUnwrap(preview.subviews.compactMap { $0 as? PreviewSearchBar }.first)
        func shown() -> [String] {
            var stack: [NSView] = [bar]
            var texts: [String] = []
            while let view = stack.popLast() {
                if let field = view as? NSTextField { texts.append(field.stringValue) }
                stack.append(contentsOf: view.subviews)
            }
            return texts
        }
        func waitUntilShown(_ text: String) async throws {
            let deadline = Date().addingTimeInterval(5)
            while Date() < deadline, !shown().contains(text) { try await Task.sleep(nanoseconds: 25_000_000) }
            XCTAssertTrue(shown().contains(text), "\(shown()) holds \(text)")
        }
        let field = try XCTUnwrap(bar.subviews.compactMap { $0 as? NSTextField }.first { $0.isEditable })
        field.stringValue = "foo"
        bar.onSearch?("foo")
        // The contents list beside the note holds its headings again.
        try await waitUntilShown("1/3")
        preview.findPrevious()
        try await waitUntilShown("3/3")
        preview.findNext()
        try await waitUntilShown("1/3")
        field.stringValue = "fooz"
        bar.onSearch?("fooz")
        try await waitUntilShown("0/0")
        preview.findNext()
        preview.findPrevious()
        XCTAssertTrue(shown().contains("0/0"), "\(shown())")
    }

    /// A deck's PDF is drawn from the page itself, so its links to the note's
    /// own files are taken off for the drawing and put back.
    @MainActor
    func testADeckPdfCarriesNoLinkToTheNotesOwnFiles() async throws {
        let webView = makeWebView()
        webView.loadHTMLString(
            "<!doctype html><body><a href=\"miaoyan://attachment/files/a.pdf\">File</a><p><a href=\"https://miaoyan.app/\">Site</a></p></body>",
            baseURL: nil)
        try await waitFor(webView, "document.readyState === 'complete' && document.links.length === 2")
        func links() async throws -> [String] {
            let data = try await webView.pdf(configuration: WKPDFConfiguration())
            return try XCTUnwrap(PDFDocument(data: data)?.page(at: 0)).annotations.compactMap { $0.url?.absoluteString }.sorted()
        }
        let before = try await links()
        XCTAssertEqual(before, ["https://miaoyan.app/", "miaoyan://attachment/files/a.pdf"])
        _ = try await webView.evaluateJavaScript(MPreviewView.attachmentLinksOffScript)
        let during = try await links()
        XCTAssertEqual(during, ["https://miaoyan.app/"])
        _ = try await webView.evaluateJavaScript(MPreviewView.attachmentLinksOnScript + "true")
        let after = try await links()
        XCTAssertEqual(after, before)
    }

    /// Dark HTML exported by 4.11 and earlier loads theme-manager.js from the
    /// CDN and calls `ThemeConfig.applyDarkModeStyles()` before rendering;
    /// removing it as dead code broke every one of those saved pages.
    @MainActor
    func testOldDarkExportsStillFindTheirThemeCall() async throws {
        let webView = makeWebView()
        let js = downViewBundleURL.appendingPathComponent("js", isDirectory: true)
        let scripts = ["theme-config.js", "theme-manager.js"]
            .map { "<script src=\"\(js.appendingPathComponent($0).absoluteString)\"></script>" }.joined()
        let page = """
            <!doctype html><html><head><meta charset="utf-8">\(scripts)</head><body>
            <div class="markdown-body" id="write">Text</div><script>window.__ready = true;</script>
            </body></html>
            """
        let pageURL = tempDirectory.appendingPathComponent("old-dark-export.html")
        try page.write(to: pageURL, atomically: true, encoding: .utf8)
        webView.loadFileURL(pageURL, allowingReadAccessTo: URL(fileURLWithPath: "/"))
        try await waitFor(webView, "window.__ready === true")
        let dark = try await webView.evaluateJavaScript(
            """
            typeof ThemeConfig.applyDarkModeStyles === 'function'
                && (ThemeConfig.applyDarkModeStyles(), document.querySelector('.markdown-body').classList.contains('darkmode'))
            """)
        XCTAssertEqual(dark as? Bool, true)
    }

    /// A light or dark switch asked the PlantUML server for every diagram
    /// again and took the drawn image down while it did; offline, or when
    /// the request failed, the diagram turned back into source text.
    @MainActor
    func testPlantUMLRethemeKeepsTheDrawnImageUntilTheNewOneLoads() async throws {
        let webView = makeWebView()
        let js = downViewBundleURL.appendingPathComponent("js", isDirectory: true)
        let scripts = ["plantuml-encoder.min.js", "theme-config.js", "theme-manager.js", "diagram-handler.js"]
            .map { "<script src=\"\(js.appendingPathComponent($0).absoluteString)\"></script>" }.joined()
        let page = """
            <!doctype html><html><head><meta charset="utf-8">\(scripts)</head><body>
            <div class="markdown-body" id="write"><pre><code class="language-plantuml">Alice -> Bob: Hi</code></pre></div>
            <script>\(Self.plantumlStub)</script>
            <script>DiagramHandler.initializePlantUML(); window.__ready = true;</script>
            </body></html>
            """
        let pageURL = tempDirectory.appendingPathComponent("plantuml.html")
        try page.write(to: pageURL, atomically: true, encoding: .utf8)
        webView.loadFileURL(pageURL, allowingReadAccessTo: URL(fileURLWithPath: "/"))
        try await waitFor(webView, "window.__ready === true && (function(img) { return !!img && img.complete && img.naturalWidth > 0; })(document.querySelector('img.plantuml-image'))")

        let state = """
            (function() {
                const images = document.querySelectorAll('img.plantuml-image');
                const code = document.querySelector('code.language-plantuml');
                return {
                    images: images.length,
                    kept: images.length === 1 && images[0].__mark === 'light',
                    src: images.length ? images[0].getAttribute('src') : null,
                    shown: images.length === 1 && images[0].style.display !== 'none',
                    sourceShown: code.style.display !== 'none',
                    loaders: document.querySelectorAll('.diagram-loading').length
                };
            })();
            """
        let failing = tempDirectory.appendingPathComponent("missing.svg").absoluteString
        let switchRaw = try await webView.evaluateJavaScript(
            """
            window.__plantumlServe.DARK = \(HtmlManager.jsStringLiteral(failing));
            document.querySelector('img.plantuml-image').__mark = 'light';
            ThemeConfig.applyTheme(true);
            \(state)
            """)
        let switching = try XCTUnwrap(switchRaw as? [String: Any])
        XCTAssertEqual(switching["kept"] as? Bool, true, "the drawn image stays while the dark one loads")
        XCTAssertEqual(switching["loaders"] as? Int, 0)
        XCTAssertEqual(switching["sourceShown"] as? Bool, false)

        try await Task.sleep(nanoseconds: 500_000_000)
        let failedRaw = try await webView.evaluateJavaScript(state)
        let failed = try XCTUnwrap(failedRaw as? [String: Any])
        XCTAssertEqual(failed["kept"] as? Bool, true, "a failed request keeps the light image")
        XCTAssertEqual(failed["shown"] as? Bool, true)
        XCTAssertEqual(failed["sourceShown"] as? Bool, false, "the diagram does not fall back to source text")
        XCTAssertEqual(failed["src"] as? String, Self.plantumlLight)

        _ = try await webView.evaluateJavaScript("window.__plantumlServe.DARK = \(HtmlManager.jsStringLiteral(Self.plantumlDark)); DiagramHandler.retheme(); true")
        try await waitFor(webView, "document.querySelector('img.plantuml-image').getAttribute('src') === \(HtmlManager.jsStringLiteral(Self.plantumlDark))")
        let darkRaw = try await webView.evaluateJavaScript(state)
        let dark = try XCTUnwrap(darkRaw as? [String: Any])
        XCTAssertEqual(dark["images"] as? Int, 1)
        XCTAssertEqual(dark["shown"] as? Bool, true)
        XCTAssertEqual(dark["sourceShown"] as? Bool, false)
        XCTAssertEqual(dark["loaders"] as? Int, 0)
    }

    private static let plantumlLight =
        "data:image/svg+xml;charset=utf-8,%3Csvg%20xmlns%3D%22http%3A%2F%2Fwww.w3.org%2F2000%2Fsvg%22%20width%3D%2240%22%20height%3D%2220%22%3E"
        + "%3Crect%20width%3D%2240%22%20height%3D%2220%22%20fill%3D%22%23F5F4ED%22%2F%3E%3C%2Fsvg%3E"
    private static let plantumlDark =
        "data:image/svg+xml;charset=utf-8,%3Csvg%20xmlns%3D%22http%3A%2F%2Fwww.w3.org%2F2000%2Fsvg%22%20width%3D%2240%22%20height%3D%2220%22%3E"
        + "%3Crect%20width%3D%2240%22%20height%3D%2220%22%20fill%3D%22%23282724%22%2F%3E%3C%2Fsvg%3E"

    /// Serves PlantUML images from the page instead of the PlantUML server:
    /// the encoder names the skin it was given (the dark one carries the
    /// dark diagram background), and image sources naming a skin load the
    /// image `__plantumlServe` holds for it. Lazy loading is off, since a
    /// web view outside a window never scrolls an image into view.
    private static let plantumlStub = """
        window.__plantumlServe = { LIGHT: \(HtmlManager.jsStringLiteral(plantumlLight)), DARK: \(HtmlManager.jsStringLiteral(plantumlDark)) };
        window.plantumlEncoder.encode = function(text) { return text.indexOf('#282724') !== -1 ? 'DARK' : 'LIGHT'; };
        (function() {
            const src = Object.getOwnPropertyDescriptor(HTMLImageElement.prototype, 'src');
            Object.defineProperty(HTMLImageElement.prototype, 'src', {
                configurable: true,
                get() { return src.get.call(this); },
                set(value) {
                    const skin = /~1(LIGHT|DARK)$/.exec(value);
                    src.set.call(this, skin ? window.__plantumlServe[skin[1]] : value);
                }
            });
            const loading = Object.getOwnPropertyDescriptor(HTMLImageElement.prototype, 'loading');
            Object.defineProperty(HTMLImageElement.prototype, 'loading', {
                configurable: true,
                get() { return loading.get.call(this); },
                set(value) { loading.set.call(this, 'eager'); }
            });
        })();
        """

    /// WebKit paints a positioned box inside an SVG foreignObject from the
    /// SVG's own origin, and KaTeX builds a formula out of positioned boxes:
    /// `## Two $x^2$` in a Markmap drew its x² in the map's top-left corner
    /// while the node kept only "Two". Judged on the painted pixels, since
    /// the DOM reports the formula's box at the node either way.
    @MainActor
    func testMarkmapFormulaIsDrawnInsideItsNode() async throws {
        let js = downViewBundleURL.appendingPathComponent("js", isDirectory: true)
        let css = downViewBundleURL.appendingPathComponent("css", isDirectory: true)
        let index = try String(contentsOf: downViewBundleURL.appendingPathComponent("index.html"), encoding: .utf8)
        let loaderSettings = index.components(separatedBy: "\n")
            .filter { $0.contains("<script>window.markmap") }
            .joined(separator: "\n")
        let styles = ["katex.min.css", "diagrams.css"]
            .map { "<link rel=\"stylesheet\" href=\"\(css.appendingPathComponent($0).absoluteString)\">" }
            .joined()
        let scripts = ["katex.min.js", "frame-fallback.js", "d3.min.js", "markmap.min.js", "markmap-view.min.js", "theme-config.js", "diagram-handler.js"]
            .map { "<script src=\"\(js.appendingPathComponent($0).absoluteString)\"></script>" }
            .joined()
        let page = """
            <!doctype html><html><head><meta charset="utf-8">
            <base href="\(downViewBundleURL.absoluteString)">
            <style>body { margin: 0; background: #FDFCF9; color: #262626; }</style>
            \(styles)
            <script>
            window.requestAnimationFrame = (cb) => setTimeout(() => cb(performance.now()), 16);
            window.ThemeConfig = { isDarkMode: () => false };
            </script>
            \(loaderSettings)
            \(scripts)
            </head><body><pre><code class="language-markmap"># Root
            ## Two $x^2$
            ## Plain node
            ## Frac $\\frac{a}{b}$</code></pre>
            <script>window.addEventListener('load', () => DiagramHandler.initializeMarkmap());</script>
            </body></html>
            """
        // markmap preloads its scripts by the page-relative js/ path, and
        // until they load it never adds the style that shows the map.
        let url = tempDirectory.appendingPathComponent("markmap-math.html")
        try page.write(to: url, atomically: true, encoding: .utf8)

        let webView = makeWebView()
        let window = NSWindow(contentRect: webView.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = webView
        window.setFrameOrigin(NSPoint(x: -5000, y: -5000))
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        webView.loadFileURL(url, allowingReadAccessTo: URL(fileURLWithPath: "/"))
        try await waitFor(webView, "document.querySelector('.language-markmap')?.dataset.markmapShown === 'true'")

        let measured = try await webView.evaluateJavaScript(
            """
            (() => {
              const r = (e) => { const b = e.getBoundingClientRect(); return [b.left, b.top, b.width, b.height]; };
              const svg = document.querySelector('.language-markmap svg');
              const formulas = [...svg.querySelectorAll('foreignObject .katex')].map(r);
              return { svg: r(svg), formulas };
            })()
            """)
        let boxes = try XCTUnwrap(measured as? [String: Any])
        let formulas = try XCTUnwrap(boxes["formulas"] as? [[Double]])
        let svg = try XCTUnwrap(boxes["svg"] as? [Double])
        XCTAssertEqual(formulas.count, 2, "\(boxes)")

        let snapshot = try await webView.takeSnapshot(configuration: nil)
        let rep = try XCTUnwrap(snapshot.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        let scale = Double(rep.pixelsWide) / Double(webView.bounds.width)
        func ink(_ box: [Double]) -> Int {
            var count = 0
            let x0 = max(0, Int(box[0] * scale)), y0 = max(0, Int(box[1] * scale))
            let x1 = min(rep.pixelsWide, Int((box[0] + box[2]) * scale)), y1 = min(rep.pixelsHigh, Int((box[1] + box[3]) * scale))
            guard x0 < x1, y0 < y1 else { return 0 }
            for y in y0..<y1 {
                for x in x0..<x1 {
                    guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                    if c.redComponent + c.greenComponent + c.blueComponent < 1.2 { count += 1 }
                }
            }
            return count
        }
        XCTAssertGreaterThan(ink(svg), 500, "the map itself is drawn, so the checks below read a real paint")
        for box in formulas {
            XCTAssertGreaterThan(ink(box), 20, "a formula's own box holds its ink, \(box)")
        }
        XCTAssertEqual(ink([svg[0], svg[1], 80, 60]), 0, "nothing is drawn in the map's top-left corner")
    }

    /// markmap's plugins carry jsdelivr URLs: a formula in a node added
    /// KaTeX 0.16.0's stylesheet and webfontloader, and code in a node loaded
    /// prism-core, its autoloader and then each language's grammar, script
    /// run in the preview. The preview loads nothing from the network, and
    /// code in a node is highlighted by the bundled highlight.js.
    @MainActor
    func testMarkmapLoadsNothingFromTheNetwork() async throws {
        let js = downViewBundleURL.appendingPathComponent("js", isDirectory: true)
        let css = downViewBundleURL.appendingPathComponent("css", isDirectory: true)
        let index = try String(contentsOf: downViewBundleURL.appendingPathComponent("index.html"), encoding: .utf8)
        let loaderSettings = index.components(separatedBy: "\n")
            .filter { $0.contains("<script>window.markmap") }
            .joined(separator: "\n")
        let styles = ["typography.css", "katex.min.css", "diagrams.css"]
            .map { "<link rel=\"stylesheet\" href=\"\(css.appendingPathComponent($0).absoluteString)\">" }
            .joined()
        let scripts = ["katex.min.js", "highlight.min.js", "frame-fallback.js", "d3.min.js", "markmap.min.js", "markmap-view.min.js", "theme-config.js", "diagram-handler.js"]
            .map { "<script src=\"\(js.appendingPathComponent($0).absoluteString)\"></script>" }
            .joined()
        let page = """
            <!doctype html><html><head><meta charset="utf-8">
            <base href="\(downViewBundleURL.absoluteString)">
            \(styles)
            <script>
            window.requestAnimationFrame = (cb) => setTimeout(() => cb(performance.now()), 16);
            window.ThemeConfig = { isDarkMode: () => false };
            </script>
            \(loaderSettings)
            \(scripts)
            </head><body><pre><code class="language-markmap"># Root
            ## Two $x^2$
            ## Code
            ```js
            const answer = 42
            ```</code></pre>
            <script>window.addEventListener('load', () => DiagramHandler.initializeMarkmap());</script>
            </body></html>
            """
        let url = tempDirectory.appendingPathComponent("markmap-offline.html")
        try page.write(to: url, atomically: true, encoding: .utf8)

        let webView = makeWebView()
        webView.loadFileURL(url, allowingReadAccessTo: URL(fileURLWithPath: "/"))
        try await waitFor(webView, "document.querySelector('.language-markmap')?.dataset.markmapShown === 'true'")

        let found = try await webView.evaluateJavaScript(
            """
            (() => ({
              remote: [...document.querySelectorAll('link[href], script[src]')]
                .map((e) => e.getAttribute('href') || e.getAttribute('src'))
                .filter((u) => /^(https?:)?\\/\\//i.test(u)),
              keywords: document.querySelectorAll('.language-markmap svg foreignObject .hljs-keyword').length,
              code: (() => { const b = document.querySelector('.language-markmap svg foreignObject pre').getBoundingClientRect(); return [b.width, b.height]; })(),
              formulas: document.querySelectorAll('.language-markmap svg foreignObject .katex').length
            }))()
            """)
        let result = try XCTUnwrap(found as? [String: Any])
        XCTAssertEqual(result["remote"] as? [String], [], "\(result)")
        XCTAssertEqual(result["formulas"] as? Int, 1, "\(result)")
        XCTAssertGreaterThan(result["keywords"] as? Int ?? 0, 0, "code in a node is highlighted, \(result)")
        let code = try XCTUnwrap(result["code"] as? [Double])
        XCTAssertGreaterThan(code[0], code[1] * 3, "one line of code is drawn as one line, not a letter per line, \(code)")
    }

    /// markmap's KaTeX plugin loads KaTeX by itself when a node holds a
    /// formula and `window.katex` is not there yet, from its own
    /// `preloadScripts`: jsdelivr's katex.min.js, which the shim's filter of
    /// the plugins' assets never saw. It loads the bundled copy, and the
    /// formula is still drawn.
    @MainActor
    func testAMarkmapFormulaLoadsKaTeXFromTheBundle() async throws {
        let remote = """
            [...document.querySelectorAll('link[href], script[src]')]
              .map((e) => e.getAttribute('href') || e.getAttribute('src'))
              .filter((u) => /^(https?:)?\\/\\//i.test(u))
            """
        let js = downViewBundleURL.appendingPathComponent("js", isDirectory: true)
        let index = try String(contentsOf: downViewBundleURL.appendingPathComponent("index.html"), encoding: .utf8)
        let loaderSettings = index.components(separatedBy: "\n").filter { $0.contains("<script>window.markmap") }.joined(separator: "\n")
        let scripts = ["frame-fallback.js", "d3.min.js", "markmap.min.js", "markmap-view.min.js", "theme-config.js", "diagram-handler.js"]
            .map { "<script src=\"\(js.appendingPathComponent($0).absoluteString)\"></script>" }
            .joined()
        let page = """
            <!doctype html><html><head><meta charset="utf-8">
            <base href="\(downViewBundleURL.absoluteString)">
            <script>
            window.requestAnimationFrame = (cb) => setTimeout(() => cb(performance.now()), 16);
            window.ThemeConfig = { isDarkMode: () => false };
            </script>
            \(loaderSettings)
            \(scripts)
            </head><body><pre><code class="language-markmap"># Root
            ## Two $x^2$</code></pre>
            <script>window.addEventListener('load', () => DiagramHandler.initializeMarkmap());</script>
            </body></html>
            """
        let url = tempDirectory.appendingPathComponent("markmap-no-katex.html")
        try page.write(to: url, atomically: true, encoding: .utf8)
        let webView = makeWebView()
        webView.loadFileURL(url, allowingReadAccessTo: URL(fileURLWithPath: "/"))
        try await waitFor(webView, "document.querySelector('.language-markmap')?.dataset.markmapShown === 'true'")
        let pageRemote = try await webView.evaluateJavaScript(remote) as? [String]
        XCTAssertEqual(pageRemote, [], "a page without KaTeX")
        try await waitFor(webView, "document.querySelectorAll('.language-markmap svg foreignObject .katex').length === 1")
    }

    /// The deck's PDF waited a fixed 1.2s and then only for `readyState`, so
    /// a Mermaid slide could print before it was drawn. The wait now holds
    /// until the export's `?print-pdf` page, reveal and every diagram are in.
    @MainActor
    func testADeckPrintsOnlyOnceItsDiagramsAreDrawn() async throws {
        let deck = """
            # Flow

            ```mermaid
            graph TD
              A[Start] --> B[Ship]
            ```

            ---

            # Map

            ```markmap
            # Root
            ## One
            ## Two
            ```
            """
        let (webView, window) = try loadSlides(deck, printing: true)
        defer { window.orderOut(nil) }
        let ready = MPreviewView.deckReadyScript(awaitingPrintPage: true)
        let deadline = Date().addingTimeInterval(20)
        var isReady = false
        while Date() < deadline, !isReady {
            isReady = (try? await webView.evaluateJavaScript(ready) as? Bool) == true
            if !isReady { try await Task.sleep(nanoseconds: 25_000_000) }
        }
        XCTAssertTrue(isReady, "the deck became ready")
        let found = try await webView.evaluateJavaScript(
            """
            [/print-pdf/.test(location.search),
             [...document.querySelectorAll('code.language-mermaid')].map((c) => !!c.querySelector('svg')),
             [...document.querySelectorAll('code.language-markmap')].map((c) => c.dataset.markmapShown === 'true' && !!c.querySelector('.markmap-node'))]
            """)
        let result = try XCTUnwrap(found as? [Any])
        XCTAssertEqual(result[0] as? Bool, true, "the export's own page, \(result)")
        XCTAssertEqual(result[1] as? [Bool], [true], "the flowchart is drawn when the deck reads ready, \(result)")
        XCTAssertEqual(result[2] as? [Bool], [true], "the map is drawn and settled, \(result)")
    }

    /// A slide's code block that only reads like a map ("markmap is…") is
    /// tagged as one by the fallback; drawn by markmap's loader or not, it
    /// ends shown or failed, so the deck still reads ready. A page not reloaded for the export does
    /// not read ready to an export that awaits that reload.
    @MainActor
    func testADeckWaitEndsForABlockThatIsNoMap() async throws {
        let (webView, window) = try loadSlides("# Tools\n\n```\nmarkmap is the tool we use\n```\n\n---\n\n# Next\n")
        defer { window.orderOut(nil) }
        try await waitFor(webView, "!!window.Reveal && Reveal.isReady()")
        let deadline = Date().addingTimeInterval(15)
        var isReady = false
        while Date() < deadline, !isReady {
            isReady = (try? await webView.evaluateJavaScript(MPreviewView.deckReadyScript(awaitingPrintPage: false)) as? Bool) == true
            if !isReady { try await Task.sleep(nanoseconds: 50_000_000) }
        }
        XCTAssertTrue(isReady, "the wait ends")
        let marker = try await webView.evaluateJavaScript(
            "(() => { const c = document.querySelector('code.language-markmap'); return c ? (c.dataset.markmapShown || c.dataset.markmapFailed || '') : 'no block' })()")
        XCTAssertEqual(marker as? String, "true", "the block carries one of the two markers")
        let awaiting = try await webView.evaluateJavaScript(MPreviewView.deckReadyScript(awaitingPrintPage: true)) as? Bool
        XCTAssertEqual(awaiting, false, "this page is not the export's ?print-pdf reload")
    }

    /// A video written as an image (`![](/files/clip.mov)`) drew as a
    /// broken image on its slide: reveal's markdown makes every `![](…)` an
    /// `<img>`. The slide shows a player.
    @MainActor
    func testASlideVideoIsAPlayer() async throws {
        let files = tempDirectory.appendingPathComponent("files", isDirectory: true)
        try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        try Data([0]).write(to: files.appendingPathComponent("clip.mov"))
        let (webView, window) = try loadSlides("# Clip\n\n![](/files/clip.mov)\n\n---\n\n# Next\n")
        defer { window.orderOut(nil) }
        try await waitFor(webView, "!!window.Reveal && Reveal.isReady()")

        let found = try await webView.evaluateJavaScript(
            """
            [document.querySelectorAll('.reveal video').length,
             document.querySelectorAll('.reveal img').length,
             document.querySelector('.reveal video')?.getAttribute('preload') || '']
            """)
        let result = try XCTUnwrap(found as? [Any])
        XCTAssertEqual(result[0] as? Int, 1, "\(result)")
        XCTAssertEqual(result[1] as? Int, 0, "no image stands for the video, \(result)")
        XCTAssertEqual(result[2] as? String, "none", "\(result)")
    }

    private func rgb(_ color: NSColor?) -> String? {
        guard let srgb = color?.usingColorSpace(.sRGB) else { return nil }
        return String(format: "%.3f %.3f %.3f", srgb.redComponent, srgb.greenComponent, srgb.blueComponent)
    }

    @MainActor
    private func resolved(_ color: NSColor, in view: NSView) -> String? {
        var value: String?
        view.effectiveAppearance.performAsCurrentDrawingAppearance { value = self.rgb(color) }
        return value
    }

    private static let hostileHTML = """
        # Mine

        <details open><summary>More</summary><b id="kept">kept</b></details>

        <script>window.__ran = 'script';</script>

        <img src="missing.png" onerror="window.__ran = 'onerror'">

        <svg onload="window.__ran = 'svg'"></svg>

        <iframe srcdoc="<script>parent.__ran = 'srcdoc'</script>"></iframe>

        <a id="js" href="javascript:window.__ran = 'link'">x</a>

        <script src="data:text/javascript,window.__ran='src'" x="
        """

    /// A note's own scripts stay still in the page, after a live update and in
    /// the copy an export prints, while its other HTML and the page's own
    /// scripts work.
    @MainActor
    func testANotesScriptsDoNotRunInThePreviewOrItsCopies() async throws {
        let body = try XCTUnwrap(renderMarkdownHTML(markdown: Self.hostileHTML + "\n\n```mermaid\ngraph TD; A-->B\n```", useGithubLineBreak: false))
        var page = try HtmlManager.htmlFromTemplate(body, css: HtmlManager.previewStyle(), currentName: "t")
        for copy in ["page", "outerHTML"] {
            let index = try XCTUnwrap(HtmlManager.createTemporaryBundle(pageHTMLString: page))
            addTeardownBlock { try? FileManager.default.removeItem(at: index) }
            let webView = makeWebView()
            webView.loadFileURL(index, allowingReadAccessTo: index.deletingLastPathComponent())
            try await waitFor(webView, "document.readyState === 'complete' && !!window.MiaoYanCommon && !!window.mermaid && !!window.katex")
            _ = try await webView.evaluateJavaScript("document.getElementById('js').click(); true")
            if copy == "page" {
                _ = try await webView.evaluateJavaScript(
                    "document.getElementById('write').insertAdjacentHTML('beforeend', '<img src=x onerror=\"window.__ran = 1\">'); true")
            }
            try await Task.sleep(nanoseconds: 500_000_000)
            let ran = try await webView.evaluateJavaScript("String(window.__ran)") as? String
            XCTAssertEqual(ran, "undefined", copy)
            let kept = try await webView.evaluateJavaScript("document.getElementById('kept').textContent") as? String
            XCTAssertEqual(kept, "kept", copy)
            let copied = try await webView.evaluateJavaScript("document.documentElement.outerHTML") as? String
            page = try XCTUnwrap(copied)
        }
    }

    /// `</script>` in a slide used to close the block the deck's text sits in,
    /// and what followed ran in the page.
    @MainActor
    func testANotesScriptsDoNotRunInSlidesAndSlideMathDraws() async throws {
        let deck =
            "<!--\ndependencies: [x]\ndependencies.0.src: data:text/javascript,window.__ran='dependency'\n"
            + "katex.local: data:text/javascript,window.__ran='katex'//\npostMessage: true\ntransition: fade\n-->\n# One\n\nUse </script/ and `</script` here\n\n"
            + "</script><script>window.__ran = 'closed'</script>\n\n<img src=x onerror=\"window.__ran = 'onerror'\">\n\n---\n\n## Two\n\n$$x^2$$"
        let (webView, window) = try loadSlides(deck)
        defer { window.orderOut(nil) }
        try await waitFor(webView, "document.querySelectorAll('.slides h1, .slides h2').length === 2")
        try await waitFor(webView, "!!document.querySelector('.slides .katex')")
        let ran = try await webView.evaluateJavaScript("String(window.__ran)") as? String
        XCTAssertEqual(ran, "undefined")
        let options = try await webView.evaluateJavaScript("Reveal.getConfig().transition + ',' + Reveal.getConfig().postMessage") as? String
        XCTAssertEqual(options, "fade,false")
    }

    /// The policy must let an exported page reach its styles on the CDN.
    @MainActor
    func testAnExportedPageKeepsItsCDNBase() async throws {
        let previous = UserDefaultsManagement.isOnExportHtml
        UserDefaultsManagement.isOnExportHtml = true
        defer { UserDefaultsManagement.isOnExportHtml = previous }
        let page = try HtmlManager.htmlFromTemplate("<p>x</p>", css: "", currentName: "t")
        let file = tempDirectory.appendingPathComponent("export.html")
        try page.write(to: file, atomically: true, encoding: .utf8)
        let webView = makeWebView()
        webView.loadFileURL(file, allowingReadAccessTo: tempDirectory)
        try await waitFor(webView, "document.baseURI === 'https://cdn.miaoyan.app/Resources/DownView.bundle/'")
    }

    /// The deck page MPreviewView loads for `markdown`, in a window off
    /// screen so reveal lays it out and its diagrams draw. `printing` renders
    /// it as a PPT export does, and the page reloads itself with `?print-pdf`.
    @MainActor
    private func loadSlides(_ markdown: String, printing: Bool = false) throws -> (WKWebView, NSWindow) {
        let previous = (
            preview: UserDefaultsManagement.preview, presentation: UserDefaultsManagement.presentation,
            ppt: UserDefaultsManagement.magicPPT, exporting: UserDefaultsManagement.isOnExportPPT
        )
        UserDefaultsManagement.magicPPT = true
        UserDefaultsManagement.isOnExportPPT = printing
        defer {
            UserDefaultsManagement.magicPPT = previous.ppt
            if !previous.ppt {
                UserDefaultsManagement.presentation = previous.presentation
                UserDefaultsManagement.preview = previous.preview
            }
            UserDefaultsManagement.isOnExportPPT = previous.exporting
        }
        let processed = HtmlManager.processImagesInMarkdown(markdown, imagesStorage: tempDirectory)
        let page = try HtmlManager.htmlFromTemplate(processed, css: HtmlManager.previewStyle(), currentName: "deck")
        let index = try XCTUnwrap(HtmlManager.createTemporaryBundle(pageHTMLString: page))
        addTeardownBlock { try? FileManager.default.removeItem(at: index) }
        // A window off screen gets no animation frames, which the deck on
        // screen has; frames come from a timer, as the other Markmap tests
        // here run them, or d3's transitions on a map never end.
        let webView = makeWebView()
        webView.configuration.userContentController.addUserScript(
            WKUserScript(
                source: "window.requestAnimationFrame = (cb) => setTimeout(() => cb(performance.now()), 16);",
                injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let window = NSWindow(contentRect: webView.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = webView
        window.setFrameOrigin(NSPoint(x: -5000, y: -5000))
        window.orderBack(nil)
        webView.loadFileURL(index, allowingReadAccessTo: index.deletingLastPathComponent())
        return (webView, window)
    }

    @MainActor
    private func waitFor(_ webView: WKWebView, _ condition: String) async throws {
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            if (try? await webView.evaluateJavaScript(condition) as? Bool) == true { return }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTFail("timed out waiting for \(condition)")
    }

    /// Mermaid sizes a node for its label in a drawing of its own, then the
    /// diagram goes into a code block of the note, whose text rules must not
    /// change the label: it stood small in the box's top-left corner.
    @MainActor
    func testAMermaidLabelFillsTheRoomMeasuredForIt() async throws {
        let html = try XCTUnwrap(
            renderMarkdownHTML(markdown: "```mermaid\nflowchart LR\n  A[第一行文字<br>second line] --> B[one<br>two longer<br>three]\n```", useGithubLineBreak: false))
        let page = try HtmlManager.htmlFromTemplate(html, css: HtmlManager.previewStyle(notePage: true), currentName: "Label", notePage: true)
        let url = downViewBundleURL.appendingPathComponent("label-\(UUID().uuidString).html")
        try page.write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }
        let webView = makeWebView()
        webView.loadFileURL(url, allowingReadAccessTo: URL(fileURLWithPath: "/"))
        try await waitFor(webView, "document.querySelector('.language-mermaid')?.dataset.mermaidRendered === 'true'")
        let gaps =
            try await webView.evaluateJavaScript(
                """
                JSON.stringify(Array.from(document.querySelectorAll('.node')).map((node) => {
                  const box = node.querySelector('foreignObject').getBoundingClientRect();
                  const text = node.querySelector('foreignObject p');
                  const range = document.createRange();
                  range.selectNodeContents(text);
                  const drawn = range.getBoundingClientRect();
                  const first = document.createRange();
                  first.selectNode(text.firstChild);
                  const line = first.getBoundingClientRect();
                  return [box.width - drawn.width, box.height - drawn.height, line.left + line.right - drawn.left - drawn.right];
                }))
                """) as? String
        let values = try JSONDecoder().decode([[Double]].self, from: Data(XCTUnwrap(gaps).utf8))
        XCTAssertEqual(values.count, 2)
        for value in values.flatMap({ $0 }) { XCTAssertEqual(value, 0, accuracy: 3, "\(values)") }
    }

    /// Measured in a box of its own, a long label was given one line for the
    /// three it wraps to, and a gantt chart drew 300pt wide.
    @MainActor
    func testAWrappedLabelAndAGanttKeepTheirRoom() async throws {
        let source = """
            ```mermaid
            flowchart LR
              A[This is a very long label that has to wrap somewhere past two hundred pixels wide] --> B[short]
            ```

            ```mermaid
            gantt
              dateFormat YYYY-MM-DD
              section Plan
              Wireframes and review :a1, 2026-01-01, 30d
              Build :after a1, 60d
            ```
            """
        let html = try XCTUnwrap(renderMarkdownHTML(markdown: source, useGithubLineBreak: false))
        let page = try HtmlManager.htmlFromTemplate(html, css: HtmlManager.previewStyle(notePage: true), currentName: "Room", notePage: true)
        let url = downViewBundleURL.appendingPathComponent("room-\(UUID().uuidString).html")
        try page.write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }
        let webView = makeWebView()
        webView.loadFileURL(url, allowingReadAccessTo: URL(fileURLWithPath: "/"))
        try await waitFor(webView, "document.querySelectorAll('.language-mermaid[data-mermaid-rendered=\"true\"]').length === 2")
        let sizes =
            try await webView.evaluateJavaScript(
                """
                (() => {
                  const [flow, gantt] = document.querySelectorAll('.language-mermaid');
                  const box = flow.querySelector('.node foreignObject');
                  const range = document.createRange();
                  range.selectNodeContents(box);
                  const scale = box.getBoundingClientRect().width / box.width.baseVal.value;
                  return [range.getBoundingClientRect().height / scale - box.height.baseVal.value, box.height.baseVal.value,
                    gantt.querySelector('svg').viewBox.baseVal.width, gantt.getBoundingClientRect().width,
                    document.querySelectorAll('.language-mermaid').length];
                })()
                """) as? [Double]
        let values = try XCTUnwrap(sizes)
        XCTAssertLessThan(values[0], 3, "the text fits its box: \(values)")
        XCTAssertGreaterThan(values[1], 30, "more than one line")
        XCTAssertGreaterThan(values[2], values[3] * 0.8, "as wide as the page: \(values)")
        XCTAssertEqual(values[4], 2, "nothing left behind")
    }

    @MainActor
    private func makeWebView() -> WKWebView {
        let configuration = WKWebViewConfiguration()
        let preferences = WKWebpagePreferences()
        preferences.allowsContentJavaScript = true
        configuration.defaultWebpagePreferences = preferences
        return WKWebView(
            frame: CGRect(x: 0, y: 0, width: 900, height: 700),
            configuration: configuration)
    }

    private func writePage(named name: String, mermaid source: String) throws -> URL {
        let escapedSource =
            source
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
        let scriptDirectory = downViewBundleURL.appendingPathComponent("js", isDirectory: true)
        let page = """
            <!doctype html>
            <html data-miaoyan-test-page="\(name)">
            <head>
              <meta charset="utf-8">
              <script defer src="\(scriptDirectory.appendingPathComponent("mermaid.min.js").absoluteString)"></script>
              <script defer src="\(scriptDirectory.appendingPathComponent("theme-config.js").absoluteString)"></script>
              <script defer src="\(scriptDirectory.appendingPathComponent("theme-manager.js").absoluteString)"></script>
              <script defer src="\(scriptDirectory.appendingPathComponent("diagram-handler.js").absoluteString)"></script>
            </head>
            <body>
              <div id="write"><pre><code class="language-mermaid">\(escapedSource)</code></pre></div>
              <script>
                window.__miaoyanMermaidTestDone = false;
                document.addEventListener('DOMContentLoaded', async function () {
                  try {
                    await DiagramHandler.initializeMermaid();
                  } finally {
                    window.__miaoyanMermaidTestDone = true;
                  }
                });
              </script>
            </body>
            </html>
            """
        let url = tempDirectory.appendingPathComponent("\(name).html")
        try page.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    @MainActor
    private func waitForMermaid(
        in webView: WKWebView,
        expectedURL: URL,
        expectedPage: String
    ) async throws {
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline {
            if webView.url?.path == expectedURL.path,
                let done = try? await webView.evaluateJavaScript(
                    """
                    document.readyState === 'complete' &&
                      document.documentElement.dataset.miaoyanTestPage === '\(expectedPage)' &&
                      window.__miaoyanMermaidTestDone === true
                    """) as? Bool,
                done
            {
                return
            }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        throw NSError(
            domain: "MermaidExportTests",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: "Timed out waiting for Mermaid rendering"])
    }

    @MainActor
    private func readState(from webView: WKWebView) async throws -> MermaidDOMState {
        let raw = try await webView.evaluateJavaScript(
            """
            ({
              rendered: document.querySelector('code.language-mermaid')?.getAttribute('data-mermaid-rendered') || null,
              diagramSVGCount: document.querySelectorAll('code.language-mermaid svg').length,
              orphanErrorContainerCount: document.querySelectorAll('body > div[id^="dmermaid-"]').length,
              errorNodeCount: document.querySelectorAll('svg .error-icon, svg .error-text').length,
              hasSourceFallback: document.querySelector('pre')?.classList.contains('mermaid-source-fallback') || false
            })
            """)
        let dictionary = try XCTUnwrap(raw as? [String: Any])
        return MermaidDOMState(
            rendered: dictionary["rendered"] as? String,
            diagramSVGCount: try XCTUnwrap(dictionary["diagramSVGCount"] as? Int),
            orphanErrorContainerCount: try XCTUnwrap(dictionary["orphanErrorContainerCount"] as? Int),
            errorNodeCount: try XCTUnwrap(dictionary["errorNodeCount"] as? Int),
            hasSourceFallback: try XCTUnwrap(dictionary["hasSourceFallback"] as? Bool)
        )
    }

    /// Word (.docx) export runs offscreen in light mode (even when MiaoYan is in
    /// dark mode), strips frontmatter, embeds local `/i/` images and rendered
    /// Mermaid diagrams, and writes native Word headings + editable OMML math.
    @MainActor
    func testWordExportProducesValidDocxWithHeadingsEquationsLocalImageAndMermaid() async throws {
        let previousDark = AppEnvironment.current.userData.isDark
        AppEnvironment.current.userData.isDark = true
        defer { AppEnvironment.current.userData.isDark = previousDark }

        let imageDir = tempDirectory.appendingPathComponent("i", isDirectory: true)
        try FileManager.default.createDirectory(at: imageDir, withIntermediateDirectories: true)
        // Minimal valid 1x1 red PNG + 2nd lazy PNG + 3rd non-Word TIFF image
        let tinyPNG = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")!
        let secondPNG = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAYAAABytg0kAAAAEklEQVR42mNk+M9QzwAEjDAGACCKAoF4N2lQAAAAAElFTkSuQmCC")!
        let imageURL = imageDir.appendingPathComponent("sample.png")
        let secondURL = imageDir.appendingPathComponent("second.png")
        let thirdURL = imageDir.appendingPathComponent("third.tiff")
        try tinyPNG.write(to: imageURL)
        try secondPNG.write(to: secondURL)
        let tiffData = try XCTUnwrap(NSImage(data: secondPNG)?.tiffRepresentation)
        try tiffData.write(to: thirdURL)
        // Verify ImageIO normalization rejects the 1x1 lazy GIF placeholder and transcodes TIFF.
        let lazyGif = Data(base64Encoded: "R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7")!
        XCTAssertNil(WordExportController.normalizeImageForWord(lazyGif))
        let transcoded = try XCTUnwrap(WordExportController.normalizeImageForWord(tiffData))
        XCTAssertTrue(transcoded.prefix(4) == Data([0x89, 0x50, 0x4E, 0x47]) || transcoded.prefix(3) == Data([0xFF, 0xD8, 0xFF]))

        let markdown = """
            ---
            title: FrontmatterShouldNotLeak
            tags: [secret]
            ---

            # Word Export Heading

            Inline formula $E = mc^2$ and a [[Linked Note|visible alias]].

            $$a^2 + b^2 = c^2$$

            ## Checklist and Table

            - [x] Shipped feature
            - [ ] Next task

            | Col A | Col B |
            | --- | --- |
            | Cell One | Cell Two |

            > Warm quote line with `inlineCode`

            > [!TIP]
            > Callout body line

            ![Local picture](/i/sample.png)

            ![Lazy second picture](/i/second.png)

            ![Transcoded third picture](/i/third.tiff)

            ```mermaid
            flowchart LR
                A[Write] --> B[Word]
            ```
            """
        let project = Project(url: tempDirectory, label: "word-export-test", isRoot: true)
        let noteURL = tempDirectory.appendingPathComponent("word-test.md")
        try markdown.write(to: noteURL, atomically: true, encoding: .utf8)
        let note = Note(url: noteURL, with: project)
        note.reload()

        let controller = WordExportController(
            note: note,
            title: "Word Export Title",
            baseURL: HtmlManager.previewBundleURL(),
            host: nil
        )
        let docxData: Data? = await withCheckedContinuation { continuation in
            controller.run { data in
                continuation.resume(returning: data)
            }
        }

        let data = try XCTUnwrap(docxData, "WordExportController should return valid .docx bytes")
        XCTAssertTrue(WordExportController.isValidDocxData(data))

        let docxURL = tempDirectory.appendingPathComponent("output.docx")
        try data.write(to: docxURL)
        let unzipDir = tempDirectory.appendingPathComponent("unzipped", isDirectory: true)
        try FileManager.default.createDirectory(at: unzipDir, withIntermediateDirectories: true)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-qq", docxURL.path, "-d", unzipDir.path]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, "Generated .docx must be a valid ZIP archive")

        let documentXML = try String(contentsOf: unzipDir.appendingPathComponent("word/document.xml"), encoding: .utf8)
        let stylesXML = try String(contentsOf: unzipDir.appendingPathComponent("word/styles.xml"), encoding: .utf8)
        XCTAssertTrue(documentXML.contains("Word Export Heading"))
        XCTAssertTrue(documentXML.contains("Heading1"))
        XCTAssertTrue(documentXML.contains("Heading2"))
        XCTAssertTrue(documentXML.contains("Cell One"))
        XCTAssertTrue(documentXML.contains("visible alias"))
        XCTAssertTrue(documentXML.contains("m:oMath"), "KaTeX formulas should export as native Word OMML equations")
        XCTAssertFalse(documentXML.contains("FrontmatterShouldNotLeak"), "YAML frontmatter must be stripped")
        XCTAssertFalse(documentXML.contains("[[Linked Note"), "Wikilinks must be flattened for export")
        XCTAssertTrue(stylesXML.contains("Arial"), "ASCII font must use universal Arial for WPS/Windows compatibility")
        XCTAssertTrue(stylesXML.contains("PingFang SC"))
        XCTAssertFalse(stylesXML.contains("Helvetica Neue"), "macOS-only Helvetica Neue breaks ASCII metrics in WPS Cloud")
        XCTAssertFalse(documentXML.contains("Menlo"), "macOS-only Menlo breaks code metrics in WPS Cloud")
        XCTAssertTrue(documentXML.contains("Courier New"), "Inline code should use universal Courier New")
        XCTAssertTrue(documentXML.contains("Callout body line"), "GitHub Alert body should be preserved")
        XCTAssertFalse(documentXML.contains("svgBlip"), "GitHub Alert inline SVG icon should be stripped so WPS/Quick Look never shows blank fallback boxes")

        let mediaDir = unzipDir.appendingPathComponent("word/media", isDirectory: true)
        let mediaFiles = (try? FileManager.default.contentsOfDirectory(atPath: mediaDir.path)) ?? []
        XCTAssertFalse(mediaFiles.contains { $0.hasSuffix(".gif") }, "Lazy 1x1 placeholder GIF must never be embedded: \(mediaFiles)")
        XCTAssertGreaterThanOrEqual(mediaFiles.count, 4, "Expected eager PNG, lazy PNG, transcoded TIFF, and Mermaid PNG in word/media, got \(mediaFiles)")
    }

    @MainActor
    private func wordNote(_ markdown: String) throws -> Note {
        let url = tempDirectory.appendingPathComponent("word-\(UUID().uuidString).md")
        try markdown.write(to: url, atomically: true, encoding: .utf8)
        let note = Note(url: url, with: Project(url: tempDirectory, label: "word-export-test", isRoot: true))
        note.reload()
        return note
    }

    @MainActor
    private func runWordExport(_ note: Note) async -> Data? {
        let controller = WordExportController(note: note, title: "Word", baseURL: HtmlManager.previewBundleURL(), host: nil)
        return await withCheckedContinuation { continuation in
            controller.run { continuation.resume(returning: $0) }
        }
    }

    /// The document's XML and its pictures.
    @MainActor
    private func exportedWord(_ markdown: String) async throws -> (xml: String, images: [NSBitmapImageRep]) {
        let exported = await runWordExport(try wordNote(markdown))
        let folder = tempDirectory.appendingPathComponent("docx-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("note.docx")
        try XCTUnwrap(exported).write(to: file)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-qq", file.path, "-d", folder.path]
        try process.run()
        process.waitUntilExit()
        let media = folder.appendingPathComponent("word/media", isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: media, includingPropertiesForKeys: nil)) ?? []
        let images = files.compactMap { url in (try? Data(contentsOf: url)).flatMap(NSBitmapImageRep.init(data:)) }
        return (try String(contentsOf: folder.appendingPathComponent("word/document.xml"), encoding: .utf8), images)
    }

    /// An embedded page whose host takes the connection and never answers held
    /// the page's load for a minute: Word gave up at 30 seconds with an error,
    /// and a PDF waited it out.
    @MainActor
    func testExportsGoOnWithoutAnEmbeddedPageThatNeverAnswers() async throws {
        let limits = (word: WordExportController.loadLimit, pdf: PdfExportController.loadLimit)
        WordExportController.loadLimit = 2
        PdfExportController.loadLimit = 2
        defer { (WordExportController.loadLimit, PdfExportController.loadLimit) = limits }
        let listener = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(listener) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(listener, $0, size) == 0 && listen(listener, 8) == 0 && getsockname(listener, $0, &size) == 0
            }
        }
        XCTAssertTrue(bound)
        let port = UInt16(bigEndian: address.sin_port)
        let body = "Before\n\n<iframe src=\"http://127.0.0.1:\(port)/never\"></iframe>\n\nAfter"

        let note = try wordNote(body)
        _ = HtmlManager.ensurePreviewResourcesAvailable()
        let host = RecordingExportHost()
        let html = MPreviewView.editorPdfHTML(for: note, title: "PDF")
        let pdf = PdfExportController(note: note, html: html, baseURL: HtmlManager.previewBundleURL(), viewController: host)
        var printed: Data?
        pdf.save = { data, _, _ in printed = data }
        let ended = expectation(description: "the PDF export ends")
        pdf.run { _ in ended.fulfill() }
        await fulfillment(of: [ended], timeout: 15)
        let text = try XCTUnwrap(PDFDocument(data: try XCTUnwrap(printed))?.string)
        XCTAssertTrue(text.contains("Before") && text.contains("After"))

        // A plain image may still arrive, and a PDF has only the page's own.
        let page = tempDirectory.appendingPathComponent("slow-image.html")
        try "<!doctype html><p>Text</p><img src=\"http://127.0.0.1:\(port)/slow.png\">".write(to: page, atomically: true, encoding: .utf8)
        let webView = makeWebView()
        webView.loadFileURL(page, allowingReadAccessTo: tempDirectory)
        let wentOn = expectation(description: "an export that fetches images itself goes on")
        let waits = expectation(description: "an export that prints the page waits")
        waits.isInverted = true
        StalledExportLoad.watch(webView, after: 1, keepsImages: false) { wentOn.fulfill() }
        StalledExportLoad.watch(webView, after: 1, keepsImages: true) { waits.fulfill() }
        await fulfillment(of: [wentOn, waits], timeout: 3)

        let word = try await exportedWord(body)
        XCTAssertTrue(word.xml.contains("Before") && word.xml.contains("After"))
    }

    /// The widths pictures show at in the document, in CSS pixels (9525 EMU each).
    private func shownWidths(_ xml: String) throws -> [Int] {
        let regex = try NSRegularExpression(pattern: #"<wp:extent cx="(\d+)""#)
        return regex.matches(in: xml, range: NSRange(xml.startIndex..., in: xml)).compactMap { match in
            Range(match.range(at: 1), in: xml).flatMap { Int(xml[$0]) }.map { Int((Double($0) / 9525).rounded()) }
        }
    }

    private static func svg(_ width: Int, _ height: Int) -> String {
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"\(width)\" height=\"\(height)\"><rect width=\"\(width)\" height=\"\(height)\" fill=\"#1C5D33\"/></svg>"
    }

    /// ImageIO reads no SVG, so a `.svg` picture was left out of the Word file.
    /// It goes in as a PNG of twice the size it shows at; one that cannot be
    /// drawn leaves its alt text.
    @MainActor
    func testWordExportDrawsSVGImages() async throws {
        try Data("\u{FEFF}<?xml version=\"1.0\"?>\n\(Self.svg(120, 80))".utf8).write(to: tempDirectory.appendingPathComponent("chart.svg"))
        try Data("<svg xmlns=\"http://www.w3.org/2000/svg\"><rect".utf8).write(to: tempDirectory.appendingPathComponent("broken.svg"))
        // Without its namespace it failed the whole export.
        try Data("<svg width=\"10\" height=\"10\"><rect/></svg>".utf8).write(to: tempDirectory.appendingPathComponent("bare.svg"))
        let word = try await exportedWord(
            "![Chart](chart.svg)\n\n![Broken drawing](broken.svg)\n\n![Bare drawing](bare.svg)\n\nEnd")
        XCTAssertEqual(word.images.map(\.pixelsWide), [240])
        XCTAssertEqual(try shownWidths(word.xml), [120])
        XCTAssertTrue(word.xml.contains("[Broken drawing]"))
        XCTAssertTrue(word.xml.contains("[Bare drawing]"))
        XCTAssertFalse(word.xml.contains("svgBlip"))
    }

    /// A PlantUML block is an image from the server over its hidden source.
    /// Word gets the drawing, or the source when it cannot be drawn.
    @MainActor
    func testWordExportKeepsPlantUMLAsAPictureOrItsSource() async throws {
        for drawable in [true, false] {
            let webView = makeWebView()
            let js = downViewBundleURL.appendingPathComponent("js", isDirectory: true)
            let scripts = ["docx.min.js", "word-export.js"].map { "<script src=\"\(js.appendingPathComponent($0).absoluteString)\"></script>" }.joined()
            let page = """
                <!doctype html><html><head><meta charset="utf-8">\(scripts)</head><body><div id="write"><p>Start</p>
                <pre class="plantuml-container"><div class="diagram-loading">Loading</div><img class="plantuml-image" src="https://plantuml.invalid/a"><code
                class="language-plantuml" style="display: none">Alice -> Bob: Hi</code></pre></div></body></html>
                """
            let url = tempDirectory.appendingPathComponent("plantuml-\(drawable).html")
            try page.write(to: url, atomically: true, encoding: .utf8)
            webView.loadFileURL(url, allowingReadAccessTo: URL(fileURLWithPath: "/"))
            // Not `complete`, which waits for the picture: behind a proxy its
            // host takes a minute to be refused.
            try await waitFor(webView, "document.readyState !== 'loading' && !!window.MiaoYanWordExport")
            let svgs = drawable ? ["https://plantuml.invalid/a": Data(Self.svg(90, 60).utf8).base64EncodedString()] : [:]
            let result = try await webView.callAsyncJavaScript(
                "return await window.MiaoYanWordExport.exportDocx(options);", arguments: ["options": ["title": "T", "images": [:], "svgs": svgs] as [String: Any]],
                in: nil, contentWorld: .page)
            let folder = tempDirectory.appendingPathComponent("plantuml-\(drawable)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent("a.docx")
            try XCTUnwrap((result as? String).flatMap { Data(base64Encoded: $0) }).write(to: file)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
            process.arguments = ["-qq", file.path, "-d", folder.path]
            try process.run()
            process.waitUntilExit()
            let xml = try String(contentsOf: folder.appendingPathComponent("word/document.xml"), encoding: .utf8)
            XCTAssertEqual(try shownWidths(xml), drawable ? [90] : [])
            XCTAssertEqual(xml.contains("Bob: Hi"), !drawable)
            XCTAssertFalse(xml.contains("Loading"))
        }
    }

    /// The width a note writes on an image, in pixels or as a share of the
    /// text, was read by the page and lost on the way to Word.
    @MainActor
    func testWordExportKeepsAnImagesInlineWidth() async throws {
        let bitmap = try XCTUnwrap(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 400, pixelsHigh: 200, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: tempDirectory.appendingPathComponent("wide.png"))
        let word = try await exportedWord(
            """
            <img src="wide.png" style="width:200px">

            <img src="wide.png" style="width: 30%">

            <img src="wide.png" width="100">

            ![](wide.png)
            """)
        let share = Locale.current.regionCode.map { ["US", "CA", "MX"].contains($0) } == true ? 187 : 180
        XCTAssertEqual(try shownWidths(word.xml), [200, share, 100, 400])
    }

    /// The note's own files do not travel with the document, so a link to one
    /// is plain text there, as in a PDF; it opened nothing in Word.
    @MainActor
    func testWordExportWritesLinksToTheNotesFilesAsText() async throws {
        let word = try await exportedWord("[Report](/files/report.pdf) [other](other.md) [site](https://miaoyan.app)")
        XCTAssertEqual(word.xml.components(separatedBy: "<w:hyperlink").count, 2, word.xml)
        for text in ["Report", "other", "site"] { XCTAssertTrue(word.xml.contains(text), text) }
    }

    /// 15 MB is the limit for a download. A picture on disk over it is scaled
    /// down like any other large one.
    func testWordExportScalesDownALocalImageOverTheDownloadLimit() throws {
        let side = 2400
        let bitmap = try XCTUnwrap(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: side * 3, bitsPerPixel: 24))
        let tiff = try XCTUnwrap(bitmap.representation(using: .tiff, properties: [.compressionMethod: NSBitmapImageRep.TIFFCompression.none]))
        XCTAssertGreaterThan(tiff.count, 15 * 1024 * 1024)
        let data = try XCTUnwrap(WordExportController.normalizeImageForWord(tiff))
        XCTAssertLessThan(data.count, 15 * 1024 * 1024)
        XCTAssertEqual(NSBitmapImageRep(data: data)?.pixelsWide, 1600)
    }

    /// Word and HTML export write the note. While its slides were showing they
    /// filled the slide template and took the slides' type size.
    @MainActor
    func testNoteExportsUseTheNotePageWhileSlidesShow() throws {
        let previous = (UserDefaultsManagement.magicPPT, UserDefaultsManagement.presentation, UserDefaultsManagement.preview)
        UserDefaultsManagement.magicPPT = true
        UserDefaultsManagement.isOnExportHtml = true
        defer {
            UserDefaultsManagement.isOnExportHtml = false
            UserDefaultsManagement.magicPPT = previous.0
            UserDefaultsManagement.presentation = previous.1
            UserDefaultsManagement.preview = previous.2
        }
        let css = HtmlManager.previewStyle(notePage: true)
        XCTAssertTrue(css.contains("max-width: 760px"))
        XCTAssertFalse(css.contains("--r-main-font"))
        let page = try HtmlManager.htmlFromTemplate("<p>Body</p>", css: css, currentName: "Note", notePage: true)
        XCTAssertTrue(page.contains("<p>Body</p>"))
        XCTAssertFalse(page.contains("class=\"reveal\""))

        UserDefaultsManagement.isOnExportHtml = false
        let word = WordExportController.buildLightModeHTML(for: try wordNote("# Title\n\nBody"), title: "Note")
        XCTAssertTrue(word.contains("id=\"write\""))
        XCTAssertFalse(word.contains("class=\"reveal\""))
    }

    /// A web process that ended left the export waiting out its 30 seconds,
    /// and no failure said why.
    @MainActor
    func testWordExportEndsAtOnceWhenItsWebProcessDoes() async throws {
        let note = try wordNote("# Title\n\nBody")
        let known = Set(NSApp.windows.map(ObjectIdentifier.init))
        let controller = WordExportController(note: note, title: "Word", baseURL: HtmlManager.previewBundleURL(), host: nil)
        let started = Date()
        let data: Data? = await withCheckedContinuation { continuation in
            controller.run { continuation.resume(returning: $0) }
            let window = NSApp.windows.first { !known.contains(ObjectIdentifier($0)) && $0.contentView is WKWebView }
            window?.contentView?.perform(NSSelectorFromString("_killWebContentProcess"))
        }
        XCTAssertNil(data)
        XCTAssertLessThan(Date().timeIntervalSince(started), 10)
        let library = try XCTUnwrap(FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first)
        let log = try String(contentsOf: library.appendingPathComponent("Logs/MiaoYan/diagnostics.log"), encoding: .utf8)
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let entry = try XCTUnwrap(log.split(separator: "\n").last { $0.contains("WordExportController.webProcess") })
        let fields = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(entry.utf8)) as? [String: String])
        let recorded = try XCTUnwrap(fields["ts"].flatMap(formatter.date(from:)))
        XCTAssertGreaterThan(recorded, started.addingTimeInterval(-0.01))
    }

    /// A picture whose server never finishes costs only itself: the download
    /// stops with time left to build the document.
    @MainActor
    func testWordExportLeavesOutARemoteImageThatIsTooSlow() async throws {
        for elapsed in [0.0, 10, 17, 24, 29] {
            let time = WordExportController.remoteImageTime(elapsed: elapsed)
            XCTAssertGreaterThanOrEqual(time, 1)
            XCTAssertLessThanOrEqual(time, max(1, 25 - elapsed))
        }
        let listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = { connection in
            connection.start(queue: .global())
            connection.send(content: Data("HTTP/1.1 200 OK\r\nContent-Length: 1000\r\n\r\n".utf8), completion: .idempotent)
            Self.drip(into: connection)
        }
        listener.start(queue: .global())
        defer { listener.cancel() }
        while (listener.port?.rawValue ?? 0) == 0 { try await Task.sleep(nanoseconds: 20_000_000) }
        let source = "http://127.0.0.1:\(try XCTUnwrap(listener.port).rawValue)/slow.png"
        let started = Date()
        let found = await WordExportController.resolveImageBytes(for: [source], remoteTime: 1.5)
        XCTAssertTrue(found.images.isEmpty && found.svgs.isEmpty)
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
    }

    nonisolated private static func drip(into connection: NWConnection) {
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) {
            guard connection.state == .ready else { return }
            connection.send(content: Data([0x89]), completion: .idempotent)
            drip(into: connection)
        }
    }

    /// Drawn as an image, a Markmap lost the styles its labels were measured
    /// with: long labels lost their ends and formulas went missing, and inline
    /// code stood one letter per line. `公式` keeps both nodes to their ends.
    @MainActor
    func testWordExportDrawsAMarkmapsLabelsWhole() async throws {
        let word = try await exportedWord(
            """
            ```markmap
            # 公式
            ## 质能 $E=mc^2$
            ## `inline code` 节点
            ```
            """)
        let map = try XCTUnwrap(word.images.first)
        /// Grey ink, which is text: the branches are green and purple.
        func ink(_ xs: Range<Double>, _ ys: Range<Double>) -> Int {
            var count = 0
            for x in Int(xs.lowerBound * Double(map.pixelsWide))..<Int(xs.upperBound * Double(map.pixelsWide)) {
                for y in Int(ys.lowerBound * Double(map.pixelsHigh))..<Int(ys.upperBound * Double(map.pixelsHigh)) {
                    guard let color = map.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), color.alphaComponent > 0.6 else { continue }
                    let parts = [color.redComponent, color.greenComponent, color.blueComponent]
                    if let high = parts.max(), let low = parts.min(), high < 0.4, high - low < 0.05 { count += 1 }
                }
            }
            return count
        }
        XCTAssertGreaterThan(ink(0.62..<0.85, 0..<0.5), 100, "the formula")
        XCTAssertGreaterThan(ink(0.83..<0.97, 0.5..<1), 100, "the word after the code")
    }

    /// Only the app's own page posts here, but a value that was not text
    /// ended the app.
    @MainActor
    func testTheSlideColourMessageTakesOnlyText() async throws {
        let previous = AppContext.shared.viewController
        let controller = ExportTestViewController()
        AppContext.shared.viewController = controller
        defer { AppContext.shared.viewController = previous }
        let webView = makeWebView()
        webView.configuration.userContentController.add(HandlerRevealBackgroundColor(), name: "colour")
        webView.loadHTMLString("<p>x</p>", baseURL: nil)
        try await waitFor(webView, "document.readyState === 'complete' && !!document.querySelector('p') && !!window.webkit.messageHandlers.colour")
        _ = try await webView.evaluateJavaScript("[42, null, {}, []].forEach((v) => webkit.messageHandlers.colour.postMessage(v)); true")
        let answered = try await webView.evaluateJavaScript("document.body.innerText.trim()") as? String
        XCTAssertEqual(answered, "x")
    }

    /// Exported from slides on screen, a deck printed the one slide showing
    /// (Export MiaoYan PPT), and either export left the slides as print pages.
    @MainActor
    func testADeckExportedFromItsSlidesPrintsWholeAndGoesBackToThem() async throws {
        let markdown = "# One\n\n---\n\n# Two\n"
        let url = tempDirectory.appendingPathComponent("deck.md")
        try markdown.write(to: url, atomically: true, encoding: .utf8)
        let note = Note(url: url, with: Project(url: tempDirectory, label: "deck", isRoot: true))
        note.load()
        let editor = EditorHost()
        let vc = editor.windowController(selecting: note)
        let previous = (UserDefaultsManagement.magicPPT, UserDefaultsManagement.isOnExportPPT, UserDefaultsManagement.isOnExport, ExportHosts.current)
        let host = DeckExportHost(note: note, window: vc)
        ExportHosts.current = { host }
        defer {
            (UserDefaultsManagement.magicPPT, UserDefaultsManagement.isOnExportPPT, UserDefaultsManagement.isOnExport, ExportHosts.current) = previous
        }
        UserDefaultsManagement.isOnExportPPT = false
        UserDefaultsManagement.isOnExport = false
        UserDefaultsManagement.magicPPT = true
        let preview = LoadCountingPreviewView(frame: NSRect(x: 0, y: 0, width: 400, height: 300), note: note, closure: nil)
        vc.editArea.markdownView = preview

        for (name, export) in [("PPT", { vc.exportMiaoYanPPT(vc) }), ("PDF", { vc.exportFile(type: "PDF") })] {
            preview.printLoads = []
            host.notesLeft = 1
            export()
            let deadline = Date().addingTimeInterval(4)
            while Date() < deadline, preview.printLoads.count < 2 { try await Task.sleep(nanoseconds: 25_000_000) }
            XCTAssertEqual(preview.printLoads, [true, false], "\(name): the print pages, then the slides")
            XCTAssertTrue(vc.sessionMagicPPTMode, name)
            vc.endExport()
        }
    }

    /// The comment with a deck's options goes into a script block of the
    /// page, and `</script` in it closed the block over the slides.
    @MainActor
    func testADecksOptionsCannotCloseTheirBlock() async throws {
        let previous = UserDefaultsManagement.magicPPT
        UserDefaultsManagement.magicPPT = true
        defer { UserDefaultsManagement.magicPPT = previous }
        let deck = MarkdownSlides.renderDeckHTML(
            markdown: "<!--\nnote: </SCRIPT><p id=\"leak\">x</p>\ntransition: fade\n-->\n# One\n\n---\n\n# Two\n",
            useGithubLineBreak: false, documentLanguage: nil)
        let page = try HtmlManager.htmlFromTemplate("", css: "", currentName: "deck", preRenderedSlides: deck)
        let index = try XCTUnwrap(HtmlManager.createTemporaryBundle(pageHTMLString: page))
        addTeardownBlock { try? FileManager.default.removeItem(at: index) }
        let webView = makeWebView()
        webView.loadFileURL(index, allowingReadAccessTo: index.deletingLastPathComponent())
        try await waitFor(webView, "typeof Reveal !== 'undefined' && Reveal.isReady()")
        let result = try await webView.evaluateJavaScript("[!!document.getElementById('leak'), Reveal.getConfig().transition, Reveal.getTotalSlides()].join()") as? String
        XCTAssertEqual(result, "false,fade,2")
    }

    /// In `<!-->` the opening and the closing overlap, which was a crash.
    func testADeckMayStartWithAnEmptyComment() {
        let deck = MarkdownSlides.renderDeckHTML(markdown: "<!-->\n# One\n", useGithubLineBreak: false, documentLanguage: nil)
        XCTAssertNil(deck.inlineOptionsComment)
        XCTAssertTrue(deck.slidesHTML.contains("One"))
    }

    /// Back from the export at the slide that was on screen, not the first.
    @MainActor
    func testTheSlideOnScreenIsBackAfterTheExport() async throws {
        let url = tempDirectory.appendingPathComponent("deck.md")
        try "# One\n\n---\n\n# Two\n\n---\n\n# Three\n".write(to: url, atomically: true, encoding: .utf8)
        let note = Note(url: url, with: Project(url: tempDirectory, label: "deck", isRoot: true))
        note.load()
        let vc = EditorHost().windowController(selecting: note)
        let previous = (UserDefaultsManagement.magicPPT, UserDefaultsManagement.isOnExportPPT, UserDefaultsManagement.isOnExport, ExportHosts.current)
        let host = DeckExportHost(note: note, window: vc)
        host.notesLeft = 1
        ExportHosts.current = { host }
        defer {
            (UserDefaultsManagement.magicPPT, UserDefaultsManagement.isOnExportPPT, UserDefaultsManagement.isOnExport, ExportHosts.current) = previous
        }
        UserDefaultsManagement.isOnExportPPT = false
        UserDefaultsManagement.magicPPT = true
        let preview = MPreviewView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), note: note, closure: nil)
        // As in `loadSlides`: a window off screen gets no animation frames.
        preview.configuration.userContentController.addUserScript(
            WKUserScript(
                source: "window.requestAnimationFrame = (cb) => setTimeout(() => cb(performance.now()), 16);",
                injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let window = NSWindow(contentRect: preview.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = preview
        defer { window.contentView = nil }
        let onScreen = "typeof Reveal !== 'undefined' && Reveal.isReady() && Reveal.getTotalSlides() === 3 && !document.querySelector('[data-markdown]') && !/print-pdf/.test(location.search)"
        preview.load(note: note)
        try await waitFor(preview, onScreen)
        _ = try await preview.evaluateJavaScript("Reveal.slide(1); true")

        // The host has no note left to print, which ends the export; the
        // print page it asked for still loads.
        host.finish = {}
        preview.exportPdf()
        UserDefaultsManagement.isOnExportPPT = true
        try await waitFor(preview, "/print-pdf/.test(location.search) && document.querySelectorAll('.pdf-page').length === 3")
        UserDefaultsManagement.isOnExportPPT = false
        preview.showSlidesAfterExport()
        try await waitFor(preview, onScreen + " && Reveal.getIndices().h === 1")
    }

    @MainActor
    func testWordExportPreservesFootnotesTableGridAndFlattensWikilinks() async throws {
        let md = """
            # Report

            See [[Architecture|the design]] and note[^1].

            | Feature | Implementation Notes |
            | --- | --- |
            | Fast | Native CMarkGFM + SQLite |

            [^1]: Footnote body text.
            """
        let exported = await runWordExport(try wordNote(md))
        let folder = tempDirectory.appendingPathComponent("docx-fn-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("note.docx")
        try XCTUnwrap(exported).write(to: file)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-qq", file.path, "-d", folder.path]
        try process.run()
        process.waitUntilExit()

        let docXML = try String(contentsOf: folder.appendingPathComponent("word/document.xml"), encoding: .utf8)
        XCTAssertTrue(docXML.contains("the design"), docXML)
        XCTAssertFalse(docXML.contains("miaoyan://goto/"), docXML)
        XCTAssertTrue(docXML.contains("<w:tblGrid>"), docXML)
        XCTAssertTrue(docXML.contains("<w:gridCol"), docXML)
        XCTAssertTrue(docXML.contains("footnoteReference"), docXML)
        let footnotesURL = folder.appendingPathComponent("word/footnotes.xml")
        XCTAssertTrue(FileManager.default.fileExists(atPath: footnotesURL.path))
        let footnotesXML = try String(contentsOf: footnotesURL, encoding: .utf8)
        XCTAssertTrue(footnotesXML.contains("Footnote body text."), footnotesXML)
    }

    func testMarkdownSlidesASTDetectionRenderingAndTiledPNGStitching() throws {
        XCTAssertFalse(MarkdownSlides.hasSlideSeparators(in: "---\ntitle: Note\n---\n\n| A | B |\n| --- | --- |\n| 1 | 2 |\n\n```\n---\n```"))
        let deckMarkdown = """
            ---
            title: Launch
            ---
            # Slide 1

            ==Highlight== and > [!TIP]

            Note: Say hello.

            ---
            <!-- .slide: data-background-color="#1E1D1B" onclick="alert(1)" -->
            # Slide 2

            --

            ## Vertical 2.1
            """
        XCTAssertTrue(MarkdownSlides.hasSlideSeparators(in: deckMarkdown))
        let deck = MarkdownSlides.renderDeckHTML(markdown: deckMarkdown, useGithubLineBreak: false, documentLanguage: "zh")
        XCTAssertTrue(deck.slidesHTML.contains("<mark>Highlight</mark>"), deck.slidesHTML)
        XCTAssertTrue(deck.slidesHTML.contains("<aside class=\"notes\">"), deck.slidesHTML)
        XCTAssertTrue(deck.slidesHTML.contains("data-background-color=\"#1E1D1B\""), deck.slidesHTML)
        XCTAssertFalse(deck.slidesHTML.contains("onclick"), deck.slidesHTML)
        XCTAssertGreaterThanOrEqual(deck.slidesHTML.components(separatedBy: "<section").count - 1, 4)

        let tileRep = try XCTUnwrap(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 20, pixelsHigh: 10, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let tileImg = try XCTUnwrap(tileRep.cgImage)
        let tiles = [
            ImageExportController.CaptureTile(offsetY: 0, tileHeight: 5, image: tileImg),
            ImageExportController.CaptureTile(offsetY: 5, tileHeight: 5, image: tileImg),
        ]
        let png = try XCTUnwrap(ImageExportController.stitchPNG(tiles: tiles, pixelWidth: 20, pixelHeight: 20, totalHeight: 10, scale: 2.0))
        let stitchedRep = try XCTUnwrap(NSBitmapImageRep(data: png))
        XCTAssertEqual(stitchedRep.pixelsWide, 20)
        XCTAssertEqual(stitchedRep.pixelsHigh, 20)
    }
}

@available(macOS 12.0, *)
private struct MermaidDOMState {
    let rendered: String?
    let diagramSVGCount: Int
    let orphanErrorContainerCount: Int
    let errorNodeCount: Int
    let hasSourceFallback: Bool
}

@MainActor
private final class ExportTestViewController: ViewController {
    override func viewDidLoad() {}
}

@MainActor
private final class LoadCountingPreviewView: MPreviewView {
    private(set) var loads = 0
    /// Whether each load was asked for as print pages.
    var printLoads: [Bool] = []

    override func load(note: Note, force: Bool = false, completion: (() -> Void)? = nil) {
        loads += 1
        printLoads.append(UserDefaultsManagement.isOnExportPPT)
        super.load(note: note, force: force, completion: completion)
    }
}

@MainActor
private final class ExportTestPreviewView: MPreviewView {
    override func load(note: Note, force: Bool = false, completion: (() -> Void)? = nil) {}
}

/// Has a note for the first `notesLeft` questions, so a deck export ends once
/// its page is asked for, with nothing printed.
@MainActor
private final class DeckExportHost: ExportHost {
    private let note: Note
    private let window: ViewController
    var notesLeft = 0
    var finish: (() -> Void)?

    init(note: Note, window: ViewController) {
        self.note = note
        self.window = window
    }

    var exportNote: Note? {
        notesLeft -= 1
        return notesLeft >= 0 ? note : nil
    }
    var exportTitle: String { "" }
    func toastPersistent(message: String) {}
    func toastUpdate(message: String) {}
    func toastDismiss() {}
    func toastExport(status: Bool) {}
    func toastExported(to url: URL) {}
    func endExport() {}
    func finishPPTExport() {
        if let finish { finish() } else { window.finishPPTExport() }
    }
}
