import AppKit
import PDFKit
import WebKit
import XCTest

@testable import MiaoYan

/// PDF export injects its print sheet and title into an offscreen copy of the
/// preview and swaps lazy images back to their files. From V4.3.0 the sheet
/// sat in a template literal whose comments held backticks, so the script
/// never parsed: the PDF had no print styles and every image the reader had
/// not scrolled to printed blank.
@available(macOS 12.0, *)
final class PrintExportScriptTests: XCTestCase {
    private static let placeholder = "data:image/gif;base64,R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7"

    private var directory: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MiaoYan Print Script Tests \(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
        try super.tearDownWithError()
    }

    @MainActor
    private func loadPage(_ body: String) async throws -> WKWebView {
        let page = """
            <!doctype html><html><head><meta charset="utf-8"></head><body>
            <div id="write">\(body)</div>
            <script>window.__ready = true;</script>
            </body></html>
            """
        let url = directory.appendingPathComponent("page-\(UUID().uuidString).html")
        try page.write(to: url, atomically: true, encoding: .utf8)
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 600, height: 800))
        webView.loadFileURL(url, allowingReadAccessTo: directory)
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline, (try? await webView.evaluateJavaScript("window.__ready === true") as? Bool) != true {
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        return webView
    }

    /// The first preview match is selected on the letters that match:
    /// lowercasing `İ` adds a character, and the index into the lowered copy
    /// selected "ity " for "city". A query with regex characters is literal.
    @MainActor
    func testThePreviewSelectsTheMatchingLetters() async throws {
        let webView = try await loadPage("<p>İstanbul city (a+b)</p>")
        for (query, expected) in [("CITY", "city"), ("(a+b)", "(a+b)")] {
            let found = try await webView.evaluateJavaScript(MPreviewView.firstMatchScript(for: query)) as? Bool
            XCTAssertEqual(found, true, query)
            let selected = try await webView.evaluateJavaScript("window.getSelection().toString()") as? String
            XCTAssertEqual(selected, expected, query)
        }
    }

    @MainActor
    func testPrintSetupRunsWithTheRealSheetAndUnlazesImages() async throws {
        let real = directory.appendingPathComponent("p2.png").absoluteString
        let webView = try await loadPage(
            "<p><img class=\"lazy-image\" loading=\"lazy\" src=\"\(Self.placeholder)\" data-src=\"\(real)\"></p>")

        let title = "Notes `with` 'quotes', \"doubles\" and ${braces} \\ slash"
        let sheet = HtmlManager.paginatedPrintCSS()
        XCTAssertTrue(sheet.contains("`"), "the real sheet's comments hold backticks, the case that broke")
        let ran = try await webView.evaluateJavaScript(PdfExportController.printSetupScript(css: sheet, title: title)) as? Bool
        XCTAssertEqual(ran, true)

        let state =
            try await webView.evaluateJavaScript(
                """
                (function() {
                    var img = document.querySelector('#write img');
                    var style = document.getElementById('miaoyan-pdf-print-style');
                    return {
                        src: img.getAttribute('src'),
                        lazy: img.classList.contains('lazy-image') || img.hasAttribute('data-src') || img.hasAttribute('loading'),
                        sheet: style ? style.textContent : '',
                        title: document.getElementById('export-generated-title').innerText
                    };
                })();
                """) as? [String: Any]
        XCTAssertEqual(state?["src"] as? String, real)
        XCTAssertEqual(state?["lazy"] as? Bool, false)
        XCTAssertEqual(state?["sheet"] as? String, sheet)
        XCTAssertEqual(state?["title"] as? String, title)
    }

    /// A note that opens with its own heading is not given a second title.
    @MainActor
    func testANoteThatOpensWithAHeadingKeepsItAsTheTitle() async throws {
        let webView = try await loadPage("<h1>Trip</h1><p>Day one.</p>")
        _ = try await webView.evaluateJavaScript(PdfExportController.printSetupScript(css: "", title: "Trip"))
        let titles = try await webView.evaluateJavaScript("document.querySelectorAll('#write h1').length") as? Int
        XCTAssertEqual(titles, 1)
    }

    /// PNG export snapshots the live preview, where a PlantUML diagram is an
    /// image marked loading="lazy" and a Mermaid diagram may still be
    /// drawing. Its check force-loaded only Swift's lazy images, so a
    /// diagram below the view was captured blank or missing.
    @MainActor
    func testImageExportWaitsForLazyDiagramsAsPDFDoes() async throws {
        let rep = try XCTUnwrap(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let png = directory.appendingPathComponent("diagram.png")
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: png)
        let webView = try await loadPage(
            """
            <pre><code class="language-mermaid">flowchart LR</code></pre>
            <div style="height: 6000px"></div>
            <pre><img class="plantuml-image" loading="lazy" src="\(png.absoluteString)"></pre>
            """)

        let waiting = try await webView.evaluateJavaScript(HtmlManager.checkImagesScript) as? Bool
        XCTAssertEqual(waiting, false, "a Mermaid diagram still drawing holds the capture")
        _ = try await webView.evaluateJavaScript("document.querySelector('code.language-mermaid').setAttribute('data-processed', 'true'); true")

        var ready = false
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline, !ready {
            ready = (try? await webView.evaluateJavaScript(HtmlManager.checkImagesScript) as? Bool) == true
            if !ready { try await Task.sleep(nanoseconds: 50_000_000) }
        }
        XCTAssertTrue(ready, "the PlantUML image below the view loads for the capture")
        let state = try await webView.evaluateJavaScript(
            "(function() { var img = document.querySelector('.plantuml-image'); return img.hasAttribute('loading') + ':' + img.naturalWidth; })()")
        XCTAssertEqual(state as? String, "false:8")
    }

    /// PNG export gave pictures 3s, then captured a CDN picture still
    /// loading as its grey box and turning arc. It now waits as long as PDF
    /// export, and what has not arrived by then loses the loading look.
    @MainActor
    func testImageExportWaitsAsLongAsPDFAndDropsTheLoadingLook() async throws {
        XCTAssertGreaterThanOrEqual(Double(MPreviewView.imageExportChecks) * 0.5, 9.6)
        let webView = try await loadPage(#"<p><img class="media-pending media-reserve" src="http://127.0.0.1:9/slow.png"></p>"#)
        _ = try await webView.evaluateJavaScript("(function() { \(HtmlManager.clearLoadingLookScript) return true; })()")
        let state = try await webView.evaluateJavaScript("document.querySelector('img').className") as? String
        XCTAssertEqual(state, "media-reserve", "the tint and arc go; the reserved box keeps the layout")
    }

    /// Text carried into a script goes in as `HtmlManager.jsStringLiteral`,
    /// never inside a template literal, where a backtick or `${` in it ends
    /// the string or runs as code, the preview's live update included.
    func testScriptsDoNotInterpolateSwiftTextIntoTemplateLiterals() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let interpolation = try NSRegularExpression(pattern: #"`\\\("#)
        // Markdown.swift names `\( \)` math in a comment.
        let allowed = ["Business/Markdown.swift": 1]
        var found: [String: Int] = [:]
        for folder in ["Business", "Controllers", "Extensions", "Helpers", "Views"] {
            let files = FileManager.default.enumerator(at: root.appendingPathComponent(folder), includingPropertiesForKeys: nil)
            while let url = files?.nextObject() as? URL {
                guard url.pathExtension == "swift" else { continue }
                let text = try String(contentsOf: url, encoding: .utf8)
                let count = interpolation.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text))
                if count > 0 { found["\(folder)/\(url.lastPathComponent)"] = count }
            }
        }
        XCTAssertEqual(found, allowed)
    }

    /// Loads a body in the real preview page with the print sheet applied and
    /// print media on, so computed styles and layout are what the PDF gets.
    @MainActor
    private func loadPrintedPreview(_ body: String, beforeSetup: String = "", untilBeforeSetup: String = "true") async throws -> WKWebView {
        let page = try HtmlManager.htmlFromTemplate(body, css: HtmlManager.previewStyle(), currentName: "print")
        let index = try XCTUnwrap(HtmlManager.createTemporaryBundle(pageHTMLString: page))
        let url = index.deletingLastPathComponent().appendingPathComponent("print-\(UUID().uuidString).html")
        try page.write(to: url, atomically: true, encoding: .utf8)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 505, height: 800))
        webView.loadFileURL(url, allowingReadAccessTo: URL(fileURLWithPath: "/"))
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline,
            (try? await webView.evaluateJavaScript(
                "document.readyState === 'complete' && !!document.getElementById('write') && (\(untilBeforeSetup))") as? Bool) != true
        {
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        if !beforeSetup.isEmpty {
            _ = try await webView.evaluateJavaScript(beforeSetup + "; true")
        }
        _ = try await webView.evaluateJavaScript(
            PdfExportController.printSetupScript(css: HtmlManager.paginatedPrintCSS(), title: "Print"))
        webView.mediaType = "print"
        return webView
    }

    /// A map is fitted to the width the export view draws it at, and the
    /// print sheet takes away the page's side padding, so on paper its SVG was
    /// wider than the box the map was centred in and the map sat to the left,
    /// 17pt from the box on one side and 95pt on the other.
    @MainActor
    func testAMarkmapPrintsCentredInItsBox() async throws {
        let body = """
            <pre><code class="language-markmap"># 项目计划 Project plan
            ## 需求整理与用户访谈记录 Requirements
            ### 访谈十位长期付费用户并整理反馈
            ## 发布与回访 Release and follow up
            ### 写更新说明并同步十一种语言</code></pre>
            """
        let page = try HtmlManager.htmlFromTemplate(body, css: HtmlManager.previewStyle(), currentName: "print")
        let index = try XCTUnwrap(HtmlManager.createTemporaryBundle(pageHTMLString: page))
        let url = index.deletingLastPathComponent().appendingPathComponent("print-\(UUID().uuidString).html")
        try page.write(to: url, atomically: true, encoding: .utf8)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        // As PdfExportController draws it: an A4-wide view in a composited window.
        let frame = NSRect(x: 0, y: 0, width: 595.2, height: 841.8)
        let webView = WKWebView(frame: frame)
        let window = PdfExportController.makeOffscreenWindow(contentRect: frame)
        window.contentView = webView
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        webView.loadFileURL(url, allowingReadAccessTo: URL(fileURLWithPath: "/"))
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline,
            (try? await webView.evaluateJavaScript("document.querySelector('code.language-markmap')?.dataset.markmapShown === 'true'") as? Bool) != true
        {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        _ = try await webView.evaluateJavaScript(
            PdfExportController.printSetupScript(css: HtmlManager.paginatedPrintCSS(), title: "Print"))
        let drawn = try await webView.evaluateJavaScript("document.querySelector('.language-markmap svg').getBoundingClientRect().width") as? Double
        _ = try await webView.evaluateJavaScript(PdfExportController.hideUndrawnVideosScript + PdfExportController.markmapPaperScript + "; true")
        webView.mediaType = "print"

        let found = try await webView.evaluateJavaScript(
            """
            (() => {
              const svg = document.querySelector('.language-markmap svg').getBoundingClientRect();
              const map = document.querySelector('.language-markmap svg > g').getBoundingClientRect();
              return [svg.width, map.left - svg.left, svg.right - map.right];
            })()
            """)
        let box = try XCTUnwrap(found as? [Double])
        XCTAssertGreaterThan(box[0], try XCTUnwrap(drawn) + 20, "on paper the map's box is wider than it was drawn at, \(box)")
        XCTAssertGreaterThan(box[1], 0, "\(box)")
        XCTAssertGreaterThan(box[2], 0, "\(box)")
        XCTAssertLessThan(abs(box[1] - box[2]), 6, "the map is centred in its box on paper, \(box)")
    }

    /// The PDF prints the live preview's HTML, so a map arrives drawn and
    /// is not drawn again: its d3 transform is the one fitted to the
    /// preview's column, up to 1000px wide, while its box on paper is A4's.
    /// The viewBox came from that box, and the map sat off to one side and
    /// ran past the paper. It is fitted from the drawn map's own bounds.
    @MainActor
    func testAMarkmapDrawnInAWidePreviewPrintsCentredInItsBox() async throws {
        let body = """
            <pre><code class="language-markmap"># 项目计划 Project plan
            ## 需求整理与用户访谈记录 Requirements
            ### 访谈十位长期付费用户并整理反馈
            ## 发布与回访 Release and follow up
            ### 写更新说明并同步十一种语言</code></pre>
            """
        let page = try HtmlManager.htmlFromTemplate(body, css: HtmlManager.previewStyle(), currentName: "print")
        let index = try XCTUnwrap(HtmlManager.createTemporaryBundle(pageHTMLString: page))
        let folder = index.deletingLastPathComponent()
        let live = WKWebView(frame: NSRect(x: 0, y: 0, width: 1200, height: 900))
        let liveWindow = PdfExportController.makeOffscreenWindow(contentRect: live.frame)
        liveWindow.contentView = live
        liveWindow.orderFrontRegardless()
        defer { liveWindow.orderOut(nil) }
        live.loadFileURL(index, allowingReadAccessTo: folder)
        let shown = "document.querySelector('code.language-markmap')?.dataset.markmapShown === 'true'"
        var deadline = Date().addingTimeInterval(15)
        while Date() < deadline, (try? await live.evaluateJavaScript(shown) as? Bool) != true {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        let liveWidth = try await live.evaluateJavaScript("document.querySelector('.language-markmap svg').getBoundingClientRect().width") as? Double
        XCTAssertGreaterThan(try XCTUnwrap(liveWidth), 700, "the map was drawn in a wide column")
        let outer = try await live.evaluateJavaScript("document.documentElement.outerHTML") as? String
        let html = try XCTUnwrap(outer)

        // As PdfExportController prints it: the page's HTML beside the bundle,
        // in an A4-wide view in a composited window.
        let url = folder.appendingPathComponent("pdf-export-\(UUID().uuidString).html")
        try html.write(to: url, atomically: true, encoding: .utf8)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let frame = NSRect(x: 0, y: 0, width: 595.2, height: 841.8)
        let webView = WKWebView(frame: frame)
        let window = PdfExportController.makeOffscreenWindow(contentRect: frame)
        window.contentView = webView
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        webView.loadFileURL(url, allowingReadAccessTo: folder)
        deadline = Date().addingTimeInterval(15)
        while Date() < deadline, (try? await webView.evaluateJavaScript("document.readyState === 'complete' && \(shown)") as? Bool) != true {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        _ = try await webView.evaluateJavaScript(
            PdfExportController.printSetupScript(css: HtmlManager.paginatedPrintCSS(), title: "Print"))
        deadline = Date().addingTimeInterval(15)
        while Date() < deadline, (try? await webView.evaluateJavaScript(PdfExportController.mediaReadyScript) as? Bool) != true {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        _ = try await webView.evaluateJavaScript(PdfExportController.hideUndrawnVideosScript + PdfExportController.markmapPaperScript + "; true")
        webView.mediaType = "print"

        let found = try await webView.evaluateJavaScript(
            """
            (() => {
              const svg = document.querySelector('.language-markmap svg').getBoundingClientRect();
              const map = document.querySelector('.language-markmap svg > g').getBoundingClientRect();
              return [map.left - svg.left, svg.right - map.right, map.top - svg.top, svg.bottom - map.bottom];
            })()
            """)
        let box = try XCTUnwrap(found as? [Double])
        XCTAssertGreaterThan(box[0], 0, "the map starts inside its box, \(box)")
        XCTAssertGreaterThan(box[1], 0, "the map ends inside its box, \(box)")
        XCTAssertLessThan(abs(box[0] - box[1]), 6, "the map is centred across its box, \(box)")
        XCTAssertGreaterThanOrEqual(box[2], 0, "\(box)")
        XCTAssertGreaterThanOrEqual(box[3], 0, "\(box)")
    }

    /// The PDF was always A4 while Word followed the region. A wide table and
    /// a map end inside the margins on either paper.
    @MainActor
    func testAPdfFollowsTheRegionsPaperAndKeepsWideContentOnIt() async throws {
        for region in ["US", "ca", "MX"] { XCTAssertEqual(ExportPaper.preferred(region: region), .letter, region) }
        for region in ["CN", "GB", "JP", nil] { XCTAssertEqual(ExportPaper.preferred(region: region), .a4) }

        let columns = (11...22).map { "Q\($0)" }
        let markdown =
            "| \(columns.joined(separator: " | ")) |\n|\(String(repeating: "---|", count: 12))\n| \(columns.map { "a longer cell " + $0 }.joined(separator: " | ")) |\n\n"
            + "```markmap\n# Root of the map\n## A long branch about requirements and interviews\n### Endpoint\n## Another\n```\n"
        let html = try XCTUnwrap(renderMarkdownHTML(markdown: markdown, useGithubLineBreak: false))
        let page = try HtmlManager.htmlFromTemplate(html, css: HtmlManager.previewStyle(), currentName: "print")
        let index = try XCTUnwrap(HtmlManager.createTemporaryBundle(pageHTMLString: page))
        for paper in [ExportPaper.letter, .a4] {
            let url = index.deletingLastPathComponent().appendingPathComponent("paper-\(UUID().uuidString).html")
            try page.write(to: url, atomically: true, encoding: .utf8)
            let saved = directory.appendingPathComponent("\(paper.rawValue).pdf")
            addTeardownBlock { try? FileManager.default.removeItem(at: url) }
            let frame = NSRect(origin: .zero, size: paper.size)
            let webView = WKWebView(frame: frame)
            let window = PdfExportController.makeOffscreenWindow(contentRect: frame)
            window.contentView = webView
            window.orderFrontRegardless()
            defer { window.orderOut(nil) }
            webView.loadFileURL(url, allowingReadAccessTo: index.deletingLastPathComponent())
            let shown = "document.querySelector('code.language-markmap')?.dataset.markmapShown === 'true'"
            var deadline = Date().addingTimeInterval(15)
            while Date() < deadline, (try? await webView.evaluateJavaScript(shown) as? Bool) != true {
                try await Task.sleep(nanoseconds: 50_000_000)
            }
            _ = try await webView.evaluateJavaScript(
                PdfExportController.printSetupScript(css: HtmlManager.paginatedPrintCSS(), title: "Print"))
            _ = try await webView.evaluateJavaScript(PdfExportController.markmapPaperScript + "; true")
            let operation = webView.printOperation(with: PdfExportController.printInfo(paper: paper, savingTo: saved))
            operation.showsPrintPanel = false
            operation.showsProgressPanel = false
            operation.view?.frame = frame
            operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
            deadline = Date().addingTimeInterval(20)
            while Date() < deadline, PDFDocument(url: saved) == nil { try await Task.sleep(nanoseconds: 50_000_000) }

            let document = try XCTUnwrap(PDFDocument(url: saved), paper.rawValue)
            let box = try XCTUnwrap(document.page(at: 0)).bounds(for: .mediaBox)
            XCTAssertEqual(box.width, paper.size.width, accuracy: 1)
            XCTAssertEqual(box.height, paper.size.height, accuracy: 1)
            for text in ["Q11", "Q22", "Root", "Endpoint"] {
                let found = try XCTUnwrap(document.findString(text, withOptions: []).last, "\(paper) \(text)")
                let bounds = found.bounds(for: try XCTUnwrap(found.pages.first))
                XCTAssertGreaterThan(bounds.minX, 44, "\(paper) \(text)")
                XCTAssertLessThan(bounds.maxX, paper.size.width - 44, "\(paper) \(text)")
            }
        }
    }

    /// A caption is its own paragraph, as Weekly writes one under its cover.
    /// The preview's -1.2em pull suits its wide paragraph gaps; against print's
    /// 0.6em it laid the caption over the image.
    @MainActor
    func testACaptionPrintsBelowItsImage() async throws {
        let markdown = "<img src=\"\(Self.placeholder)\" style=\"width:200px;height:100px\" />\n\n<small>Caption</small>\n"
        let body = try XCTUnwrap(renderMarkdownHTML(markdown: markdown, useGithubLineBreak: true))
        let webView = try await loadPrintedPreview(body)
        let gap =
            try await webView.evaluateJavaScript(
                """
                (function() {
                    var image = document.querySelector('#write img').getBoundingClientRect();
                    var small = document.querySelector('#write small').getBoundingClientRect();
                    return small.top - image.bottom;
                })();
                """) as? Double
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(gap), 4)
    }

    /// A picture sharing a paragraph with text keeps clear of the line above.
    @MainActor
    func testAPictureAfterTextPrintsClearOfIt() async throws {
        let webView = try await loadPrintedPreview(
            "<p><span id=\"line\">Line above</span><video poster=\"\(Self.placeholder)\" style=\"width:200px;height:100px\"></video></p>")
        let gap =
            try await webView.evaluateJavaScript(
                """
                (function() {
                    var line = document.getElementById('line').getBoundingClientRect();
                    var video = document.querySelector('#write video').getBoundingClientRect();
                    return video.top - line.bottom;
                })();
                """) as? Double
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(gap), 4)
    }

    /// A quote prints as the preview draws it: muted text beside the thin bar,
    /// no tint, light on paper even when the export starts from dark mode.
    @MainActor
    func testAQuotePrintsAsThePreviewDrawsIt() async throws {
        let webView = try await loadPrintedPreview(
            "<blockquote><p>Plain <strong>bold</strong> <code>code</code></p></blockquote><p id=\"body\">Body</p>")
        for dark in [false, true] {
            if dark {
                _ = try await webView.evaluateJavaScript("document.documentElement.classList.add('darkmode'); true")
            }
            let state =
                try await webView.evaluateJavaScript(
                    """
                    (function() {
                        var quote = document.querySelector('#write blockquote');
                        var p = quote.querySelector('p');
                        var bar = getComputedStyle(quote, '::before');
                        var box = quote.getBoundingClientRect();
                        var text = document.createRange();
                        text.selectNodeContents(p);
                        var rect = text.getBoundingClientRect();
                        return {
                            background: getComputedStyle(quote).backgroundColor,
                            radius: getComputedStyle(quote).borderTopLeftRadius,
                            paragraph: getComputedStyle(p).color,
                            strong: getComputedStyle(quote.querySelector('strong')).color,
                            code: getComputedStyle(quote.querySelector('code')).color,
                            body: getComputedStyle(document.getElementById('body')).color,
                            bar: bar.backgroundColor,
                            barTop: box.top + parseFloat(bar.top) - rect.top,
                            barBottom: box.top + parseFloat(bar.top) + parseFloat(bar.height) - rect.bottom
                        };
                    })();
                    """) as? [String: Any]
            let muted = "rgb(106, 98, 86)"
            XCTAssertEqual(state?["background"] as? String, "rgba(0, 0, 0, 0)", "dark: \(dark)")
            XCTAssertEqual(state?["radius"] as? String, "0px", "dark: \(dark)")
            XCTAssertEqual(state?["paragraph"] as? String, muted, "dark: \(dark)")
            XCTAssertEqual(state?["strong"] as? String, muted, "dark: \(dark)")
            XCTAssertEqual(state?["code"] as? String, muted, "dark: \(dark)")
            XCTAssertEqual(state?["body"] as? String, "rgb(38, 35, 29)", "dark: \(dark)")
            XCTAssertEqual(state?["bar"] as? String, "rgb(221, 217, 205)", "dark: \(dark)")
            // The bar starts and stops with the text, as it does on screen.
            XCTAssertEqual(try XCTUnwrap(state?["barTop"] as? Double), 0, accuracy: 3, "dark: \(dark)")
            XCTAssertEqual(try XCTUnwrap(state?["barBottom"] as? Double), 0, accuracy: 3, "dark: \(dark)")
        }
    }

    /// The player's controls printed a play button over the poster, hiding the
    /// picture's own words. A poster stays; a video with no poster loads its
    /// first frame, and one that cannot is hidden, not an empty box.
    @MainActor
    func testVideosPrintAsPicturesWithoutThePlayer() async throws {
        let webView = try await loadPrintedPreview(
            """
            <p><video id="poster" controls poster="\(Self.placeholder)"><source src="file:///no-such.mp4"></video></p>
            <p><video id="dead" controls style="width:400px;height:300px"><source src="file:///no-such.mp4"></video></p>
            """)
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline,
            (try? await webView.evaluateJavaScript(PdfExportController.videosSettledExpression) as? Bool) != true
        {
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        let settled = try await webView.evaluateJavaScript(PdfExportController.videosSettledExpression) as? Bool
        XCTAssertEqual(settled, true)
        _ = try await webView.evaluateJavaScript(PdfExportController.hideUndrawnVideosScript + " true")
        let state =
            try await webView.evaluateJavaScript(
                """
                (function() {
                    var poster = document.getElementById('poster');
                    var dead = document.getElementById('dead');
                    return {
                        controls: document.querySelectorAll('video[controls]').length,
                        posterShown: getComputedStyle(poster).display !== 'none',
                        deadShown: getComputedStyle(dead).display !== 'none',
                        deadHeight: dead.getBoundingClientRect().height
                    };
                })();
                """) as? [String: Any]
        XCTAssertEqual(state?["controls"] as? Int, 0)
        XCTAssertEqual(state?["posterShown"] as? Bool, true)
        XCTAssertEqual(state?["deadShown"] as? Bool, false)
        XCTAssertEqual(state?["deadHeight"] as? Double, 0)
    }

    /// A dark preview's copy kept the dark theme under the print sheet: Mermaid
    /// and Markmap on dark panels with dark text, code colours meant for dark.
    @MainActor
    func testADarkPreviewPrintsWithTheLightTheme() async throws {
        let wasDark = UserDataService.instance.isDark
        UserDataService.instance.isDark = true
        defer { UserDataService.instance.isDark = wasDark }
        let markdown = "```mermaid\ngraph LR\n  A --> B\n```\n\n```swift\nlet a = 1\n```\n"
        let body = try XCTUnwrap(renderMarkdownHTML(markdown: markdown, useGithubLineBreak: true))
        let webView = try await loadPrintedPreview(body)
        let deadline = Date().addingTimeInterval(10)
        let drawn = "(\(HtmlManager.pendingDiagramsExpression)) === 0 && !!document.querySelector('code.language-mermaid svg, .language-mermaid svg')"
        while Date() < deadline, (try? await webView.evaluateJavaScript(drawn) as? Bool) != true {
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        let state =
            try await webView.evaluateJavaScript(
                """
                (function() {
                    var svg = document.querySelector('.language-mermaid svg');
                    var label = svg && svg.querySelector('.nodeLabel, text');
                    var style = getComputedStyle(document.documentElement);
                    return {
                        marked: document.querySelectorAll('.darkmode').length,
                        panel: style.getPropertyValue('--diagram-bg').trim(),
                        keyword: style.getPropertyValue('--hljs-keyword').trim(),
                        label: label ? getComputedStyle(label).color : ''
                    };
                })();
                """) as? [String: Any]
        XCTAssertEqual(state?["marked"] as? Int, 0)
        XCTAssertNotEqual(state?["panel"] as? String, "#282724")
        XCTAssertEqual(state?["keyword"] as? String, "#d73a49")
        let channels = try XCTUnwrap(state?["label"] as? String).split { !$0.isNumber }.compactMap { Int($0) }
        XCTAssertEqual(channels.count, 3)
        XCTAssertLessThan(channels.reduce(0, +), 3 * 128, "diagram text must be dark on the light panel")
    }

    /// A dark preview's first page called `ThemeConfig.applyDarkModeStyles`,
    /// removed as unused in 7ed9c7c2, so the load handler threw before
    /// `renderPage`: no code colours, math or diagrams on the note shown at
    /// launch or after a reload, in dark mode only (V4.12.0).
    @MainActor
    func testADarkPreviewDrawsItsFirstPage() async throws {
        let wasDark = UserDataService.instance.isDark
        UserDataService.instance.isDark = true
        defer { UserDataService.instance.isDark = wasDark }
        let body = try XCTUnwrap(renderMarkdownHTML(markdown: "```swift\nlet a = 1\n```\n", useGithubLineBreak: true))
        let page = try HtmlManager.htmlFromTemplate(body, css: HtmlManager.previewStyle(), currentName: "dark")
        let index = try XCTUnwrap(HtmlManager.createTemporaryBundle(pageHTMLString: page))
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        webView.loadFileURL(index, allowingReadAccessTo: index.deletingLastPathComponent())
        let drawn = "!!document.querySelector('#write.darkmode') && !!document.querySelector('pre code.hljs')"
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline, (try? await webView.evaluateJavaScript(drawn) as? Bool) != true {
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        let isDrawn = try await webView.evaluateJavaScript(drawn) as? Bool
        XCTAssertEqual(isDrawn, true, "the dark page ran renderPage on load")
    }

    /// Every page script call the bundle's HTML makes has a definition in its
    /// scripts: 7ed9c7c2 removed one as dead while index.html still called it.
    func testTheBundlesPagesCallOnlyFunctionsItsScriptsDefine() throws {
        let bundle = try XCTUnwrap(Bundle.main.url(forResource: "DownView", withExtension: "bundle"))
        let scripts = try FileManager.default.contentsOfDirectory(at: bundle.appendingPathComponent("js"), includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "js" }
            .map { try String(contentsOf: $0, encoding: .utf8) }
            .joined(separator: "\n")
        let call = try NSRegularExpression(pattern: #"\b(?:ThemeConfig|MiaoYanCommon|DiagramHandler)\.([A-Za-z_]\w*)\("#)
        var checked = 0
        for page in ["index.html", "ppt.html"] {
            let html = try String(contentsOf: bundle.appendingPathComponent(page), encoding: .utf8)
            for match in call.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
                guard let range = Range(match.range(at: 1), in: html) else { continue }
                let name = NSRegularExpression.escapedPattern(for: String(html[range]))
                let definition = try NSRegularExpression(pattern: #"(?m)^\s*(?:async\s+)?\#(name)\s*\([^)]*\)\s*\{|\b\#(name)\s*[:=]\s*(?:async\s*)?(?:function|\()"#)
                XCTAssertNotNil(
                    definition.firstMatch(in: scripts, range: NSRange(scripts.startIndex..., in: scripts)),
                    "\(page) calls \(html[range]), which no script defines")
                checked += 1
            }
        }
        XCTAssertGreaterThan(checked, 2)
    }

    /// The print copy of a dark preview holding a drawn PlantUML diagram, with
    /// the server stood in for by local files: `light` is what the light theme
    /// asks for, missing when `lightLoads` is false, as offline.
    @MainActor
    private func loadDarkPlantUMLCopy(lightLoads: Bool) async throws -> WKWebView {
        let rep = try XCTUnwrap(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        let dark = darkPlantUML
        let light = lightPlantUML
        try data.write(to: dark)
        if lightLoads { try data.write(to: light) }
        let wasDark = UserDataService.instance.isDark
        UserDataService.instance.isDark = true
        defer { UserDataService.instance.isDark = wasDark }
        // The live preview's copy: the image drawn in dark, the source hidden.
        let body = """
            <pre><img class="plantuml-image" src="\(dark.absoluteString)" style="display: block"><code class="language-plantuml" \
            data-processed="true" data-original-content="A -> B" style="display: none">A -> B</code></pre>
            """
        let stub = """
            window.DiagramHandler.plantumlImageURL = function(code, isDark) {
                return isDark ? \(HtmlManager.jsStringLiteral(dark.absoluteString)) : \(HtmlManager.jsStringLiteral(light.absoluteString));
            };
            """
        let webView = try await loadPrintedPreview(
            body, beforeSetup: stub, untilBeforeSetup: "document.querySelector('.plantuml-image').naturalWidth > 0")
        return webView
    }

    private var darkPlantUML: URL { directory.appendingPathComponent("plantuml-dark.png") }
    private var lightPlantUML: URL { directory.appendingPathComponent("plantuml-light.png") }

    /// The export's readiness and the PlantUML images a reader would see.
    @MainActor
    private static var plantUMLPrintState: String {
        """
        (function() {
            var ready = \(PdfExportController.mediaReadyScript)
            var shown = Array.prototype.filter.call(document.querySelectorAll('.plantuml-image'), function(img) {
                return img.style.display !== 'none';
            });
            var code = document.querySelector('code.language-plantuml');
            return { ready: ready, shown: shown.map(function(img) { return img.src; }), source: code.style.display !== 'none' };
        })();
        """
    }

    /// The copy of a dark preview kept its drawn PlantUML image while the light
    /// one loaded, and the wait passed at once, so the dark image printed on
    /// white paper. Whenever the export would go ahead, the page shows the
    /// light image.
    @MainActor
    func testADarkPlantUMLDiagramPrintsInTheLightTheme() async throws {
        let webView = try await loadDarkPlantUMLCopy(lightLoads: true)
        let light = lightPlantUML.absoluteString
        var ready = false
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline, !ready {
            let state = try await webView.evaluateJavaScript(Self.plantUMLPrintState) as? [String: Any]
            ready = state?["ready"] as? Bool == true
            if ready {
                XCTAssertEqual(state?["shown"] as? [String], [light], "the export goes ahead with the light image only")
            } else {
                try await Task.sleep(nanoseconds: 25_000_000)
            }
        }
        XCTAssertTrue(ready)
    }

    /// Offline the light image never comes. The dark one does not stay on
    /// white paper: the block shows its source, and the export prints that
    /// once its wait runs out, as it does for a light preview offline.
    @MainActor
    func testADarkPlantUMLDiagramPrintsAsSourceWhenTheLightImageCannotLoad() async throws {
        let webView = try await loadDarkPlantUMLCopy(lightLoads: false)
        let dark = darkPlantUML.absoluteString
        var state: [String: Any]?
        let deadline = Date().addingTimeInterval(5)
        repeat {
            state = try await webView.evaluateJavaScript(Self.plantUMLPrintState) as? [String: Any]
            if state?["source"] as? Bool == true || state?["ready"] as? Bool == true { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        } while Date() < deadline
        XCTAssertFalse((state?["shown"] as? [String] ?? []).contains(dark), "the dark image is off the page")
        XCTAssertEqual(state?["source"] as? Bool, true)
        XCTAssertEqual(state?["ready"] as? Bool, false, "the wait holds until its timeout")
    }

    /// With the app dark (System in dark mode, or Dark), the offscreen print
    /// window inherited dark, so the page matched `prefers-color-scheme: dark`:
    /// dark `--border-color` rules and dark form controls on white paper.
    @MainActor
    func testThePrintWindowIsLightWhenTheAppIsDark() async throws {
        let previous = NSApp.appearance
        NSApp.appearance = NSAppearance(named: .darkAqua)
        defer { NSApp.appearance = previous }
        let window = PdfExportController.makeOffscreenWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 400))
        let webView = try await loadPage("<hr>")
        window.contentView = webView
        defer { window.contentView = nil }
        var dark: Bool?
        let deadline = Date().addingTimeInterval(3)
        repeat {
            dark = try await webView.evaluateJavaScript("matchMedia('(prefers-color-scheme: dark)').matches") as? Bool
            if dark == false { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        } while Date() < deadline
        XCTAssertEqual(dark, false)
    }

    /// Exporting while a Mermaid diagram was still drawing copied the live
    /// page's loading line, which printed as "Rendering Mermaid diagram...".
    @MainActor
    func testADiagramLoadingLineDoesNotPrint() async throws {
        let webView = try await loadPrintedPreview(
            "<div class=\"diagram-loading\" style=\"padding: 10px;\"><span>Rendering Mermaid diagram...</span></div><p>Body</p>")
        let height =
            try await webView.evaluateJavaScript(
                "document.querySelector('.diagram-loading').getBoundingClientRect().height") as? Double
        XCTAssertEqual(height, 0)
    }

    /// A face with one weight printed headings in the system's fattened bold,
    /// blurred and heavy. It takes a light stroke instead; a real bold stays.
    @MainActor
    func testHeadingsPrintWithALightStrokeOnlyWhenTheFaceHasNoBold() async throws {
        let webView = try await loadPage("<h1>Title</h1>")
        webView.mediaType = "print"
        for (hasBold, weight, stroke) in [(false, "400", "0.25px"), (true, "700", "0px")] {
            let state =
                try await webView.evaluateJavaScript(
                    """
                    (function() {
                        var old = document.getElementById('sheet');
                        if (old) old.remove();
                        var s = document.createElement('style');
                        s.id = 'sheet';
                        s.textContent = \(HtmlManager.jsStringLiteral(HtmlManager.paginatedPrintCSS(faceHasBold: hasBold)));
                        document.head.appendChild(s);
                        var style = getComputedStyle(document.querySelector('h1'));
                        return { weight: style.fontWeight, stroke: style.webkitTextStrokeWidth, color: style.color };
                    })();
                    """) as? [String: String]
            XCTAssertEqual(state?["weight"], weight, "has bold: \(hasBold)")
            XCTAssertEqual(state?["stroke"], stroke, "has bold: \(hasBold)")
            XCTAssertEqual(state?["color"], "rgb(54, 52, 51)", "has bold: \(hasBold)")
        }
    }

    @MainActor
    func testBoldFaceDetection() throws {
        XCTAssertTrue(FontCatalog.hasBoldFace(forStored: FontConfiguration.fallbackFont))
        XCTAssertTrue(FontCatalog.hasBoldFace(forStored: "Helvetica Neue"))
        guard FontCatalog.isInstalled(family: "Zapfino") else { throw XCTSkip("Zapfino is not installed") }
        XCTAssertFalse(FontCatalog.hasBoldFace(forStored: "Zapfino"))
    }

    /// An exported page had no title, and took dark paper under dark text on
    /// a Mac set to dark.
    @MainActor
    func testAnExportedPageStandsOnItsOwn() throws {
        UserDefaultsManagement.isOnExportHtml = true
        defer { UserDefaultsManagement.isOnExportHtml = false }
        let page = try HtmlManager.htmlFromTemplate("<p>x</p>", css: "", currentName: "A & B", forceLightMode: true, notePage: true)
        XCTAssertTrue(page.contains("<title>A &amp; B</title>"))
        XCTAssertFalse(page.contains("(prefers-color-scheme: dark)"))
    }

    /// The exported file links the app's stylesheets, which follow the system,
    /// beside the copy of them it carries, which does not. The copy comes
    /// last and has to win everywhere: without it a light page drew dark
    /// parts on a Mac set to dark.
    @MainActor
    func testALightExportLooksTheSameOnADarkMac() async throws {
        UserDefaultsManagement.isOnExportHtml = true
        defer { UserDefaultsManagement.isOnExportHtml = false }
        let body = """
            <h1>Title</h1><p>Text <code>code</code> <mark>mark</mark> <a href="https://example.com">link</a> <u title="x">u</u> <sup id="n">1</sup></p>
            <hr><blockquote><p>Quote</p></blockquote><ul><li><code>item</code></li></ul>
            <pre><code>block</code></pre><table><thead><tr><th>A</th></tr></thead><tbody><tr><td>1</td></tr></tbody></table>
            <pre><code class="language-mermaid">graph TD</code></pre><div class="mermaid-image-container">d</div><div class="markmap-image-container">m</div>
            """
        let exported = try HtmlManager.htmlFromTemplate(
            body, css: HtmlManager.previewStyle(notePage: true), currentName: "t", forceLightMode: true, notePage: true)
        // The stylesheets as the CDN has them, from this build's bundle.
        let index = try XCTUnwrap(HtmlManager.createTemporaryBundle(pageHTMLString: "<p></p>"))
        let folder = index.deletingLastPathComponent()
        let page = exported.replacingOccurrences(of: #"<base href="[^"]*">"#, with: "<base href=\"\(folder.absoluteString)\">", options: .regularExpression)
            .replacingOccurrences(of: #"base-uri [^"]*"#, with: "base-uri file:", options: .regularExpression)
        let url = folder.appendingPathComponent("light-\(UUID().uuidString).html")
        try page.write(to: url, atomically: true, encoding: .utf8)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }

        var looks: [[String: String]] = []
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 600, height: 800))
            webView.appearance = NSAppearance(named: name)
            webView.loadFileURL(try XCTUnwrap(URL(string: "#n", relativeTo: url)?.absoluteURL), allowingReadAccessTo: URL(fileURLWithPath: "/"))
            let deadline = Date().addingTimeInterval(10)
            while Date() < deadline, (try? await webView.evaluateJavaScript("document.readyState === 'complete' && !!document.querySelector('td')") as? Bool) != true {
                try await Task.sleep(nanoseconds: 25_000_000)
            }
            let linked = try await webView.evaluateJavaScript("[...document.styleSheets].some((s) => (s.href || '').endsWith('css/base.css'))") as? Bool
            XCTAssertEqual(linked, true, "the linked stylesheet is on the page")
            let isDark = try await webView.evaluateJavaScript("matchMedia('(prefers-color-scheme: dark)').matches") as? Bool
            XCTAssertEqual(isDark, name == .darkAqua)
            let targeted = try await webView.evaluateJavaScript("!!document.querySelector('sup:target')") as? Bool
            XCTAssertEqual(targeted, true)
            let look =
                try await webView.evaluateJavaScript(
                    """
                    Object.fromEntries(['html', 'body', ...[...document.querySelectorAll('#write *')].map((e, i) => i)].flatMap((key) => {
                      const el = typeof key === 'string' ? document.querySelector(key) : document.querySelectorAll('#write *')[key];
                      const style = getComputedStyle(el);
                      return ['color', 'backgroundColor', 'borderTopColor', 'borderBottomColor'].map((p) => [`${el.tagName} ${key} ${p}`, style[p]]);
                    }))
                    """) as? [String: String]
            looks.append(try XCTUnwrap(look))
        }
        XCTAssertGreaterThan(looks[0].count, 40)
        let differing = looks[0].filter { looks[1][$0.key] != $0.value }.map { "\($0.key): \($0.value), on a dark Mac \(looks[1][$0.key] ?? "none")" }.sorted()
        XCTAssertEqual(differing, [])
    }

    /// A Mermaid label is a paragraph in a box as tall as its text; the print
    /// sheet's paragraph margin cut every label in half in the PDF.
    @MainActor
    func testAMermaidLabelPrintsInsideItsBox() async throws {
        let webView = try await loadPrintedPreview(
            "<pre><code class=\"language-mermaid\">graph TD\nA[王子服游学] -->|一见钟情| B[Ask her name]</code></pre>",
            untilBeforeSetup: "!!document.querySelector('.language-mermaid[data-processed] svg')")
        let found = try await webView.evaluateJavaScript(
            """
            Array.from(document.querySelectorAll('.language-mermaid foreignObject')).filter(box => box.querySelector('p')).map(box => {
              const outer = box.getBoundingClientRect(), text = box.querySelector('p').getBoundingClientRect();
              return Math.max(outer.top - text.top, text.bottom - outer.bottom);
            })
            """)
        let overflow = try XCTUnwrap(found as? [Double])
        XCTAssertGreaterThanOrEqual(overflow.count, 3)
        XCTAssertLessThan(try XCTUnwrap(overflow.max()), 1.5, "\(overflow)")
    }
}
