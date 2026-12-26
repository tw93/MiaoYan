import WebKit
import XCTest

@testable import MiaoYan

/// A live preview update replaces only the blocks that changed
/// (`MiaoYanCommon.patchContent`), so images, diagrams and formulas the
/// reader is looking at stay put while the note is written to.
@available(macOS 12.0, *)
final class PreviewPatchTests: XCTestCase {
    private var tempDirectory: URL!
    private var commonScript: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MiaoYan Preview Patch Tests \(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        let bundle = try XCTUnwrap(Bundle.main.url(forResource: "DownView", withExtension: "bundle"))
        commonScript = bundle.appendingPathComponent("js/common.js")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDirectory)
        try super.tearDownWithError()
    }

    private static let image = "data:image/gif;base64,R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7"
    private static let before = "# Title\n\nFirst paragraph.\n\n![](\(image))\n\n| A | B |\n| --- | --- |\n| 1 | 2 |\n\nLast paragraph."

    @MainActor
    private func loadPage(_ markdown: String) async throws -> WKWebView {
        let html = try XCTUnwrap(renderMarkdownHTML(markdown: markdown, useGithubLineBreak: false))
        // common.js after #write, as the deferred script runs in the app, so
        // it records the renderer's blocks before anything changes them.
        let page = """
            <!doctype html><html><head><meta charset="utf-8"></head><body>
            <div class="markdown-body heti" id="write">\(html)</div>
            <script src="\(commonScript.absoluteString)"></script>
            <script>MiaoYanCommon.wrapWideTables(); window.__ready = true;</script>
            </body></html>
            """
        let url = tempDirectory.appendingPathComponent("page-\(UUID().uuidString).html")
        try page.write(to: url, atomically: true, encoding: .utf8)
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        webView.loadFileURL(url, allowingReadAccessTo: URL(fileURLWithPath: "/"))
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            if (try? await webView.evaluateJavaScript("window.__ready === true") as? Bool) == true { return webView }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTFail("page did not load")
        return webView
    }

    @MainActor
    private func patch(_ webView: WKWebView, to markdown: String) async throws -> [String: Any] {
        let html = try XCTUnwrap(renderMarkdownHTML(markdown: markdown, useGithubLineBreak: false))
        let literal = String(data: try JSONEncoder().encode(html), encoding: .utf8) ?? "\"\""
        let script = """
            (function() {
                const container = document.getElementById('write');
                const inserted = MiaoYanCommon.patchContent(container, \(literal));
                MiaoYanCommon.wrapWideTables();
                const img = container.querySelector('img');
                const table = container.querySelector('table');
                const last = Array.from(container.querySelectorAll('p')).pop();
                return {
                    inserted: inserted.filter((n) => n.nodeType === 1).length,
                    imageKept: img && img.__mark === 'kept',
                    tableKept: table && table.__mark === 'kept',
                    imageLine: parseInt(img.closest('p').getAttribute('data-sourcepos'), 10),
                    lastLine: parseInt(last.getAttribute('data-sourcepos'), 10),
                    text: container.textContent.replace(/\\s+/g, ' ').trim()
                };
            })();
            """
        let raw = try await webView.evaluateJavaScript(script)
        return try XCTUnwrap(raw as? [String: Any])
    }

    @MainActor
    private func mark(_ webView: WKWebView) async throws {
        _ = try await webView.evaluateJavaScript(
            "document.querySelector('#write img').__mark = 'kept'; document.querySelector('#write table').__mark = 'kept'; true")
    }

    @MainActor
    func testEditKeepsTheBlocksThatDidNotChangeAndShiftsTheirLines() async throws {
        let webView = try await loadPage(Self.before)
        try await mark(webView)
        let after = "Added above.\n\n" + Self.before.replacingOccurrences(of: "First paragraph.", with: "First paragraph, edited.")

        let result = try await patch(webView, to: after)

        XCTAssertEqual(result["imageKept"] as? Bool, true, "\(result)")
        XCTAssertEqual(result["tableKept"] as? Bool, true, "the wrapped table is matched through its scroll box")
        XCTAssertEqual(result["inserted"] as? Int, 2, "the added paragraph and the edited one; the heading between them is reused")
        XCTAssertEqual(result["imageLine"] as? Int, 7, "a kept block takes its new source line")
        XCTAssertEqual(result["lastLine"] as? Int, 13)
        XCTAssertEqual(
            result["text"] as? String,
            "Added above. Title First paragraph, edited. A B 1 2 Last paragraph.")
    }

    /// A blank line added inside a quote renders the same HTML, but the lines
    /// inside it moved; the block is replaced so its positions are right.
    @MainActor
    func testABlockWhoseInnerLinesMovedIsReplaced() async throws {
        let webView = try await loadPage("> one\n>\n> two\n\nTail.")
        let html = try XCTUnwrap(renderMarkdownHTML(markdown: "> one\n>\n>\n> two\n\nTail.", useGithubLineBreak: false))
        let script = """
            (function() {
                const container = document.getElementById('write');
                const inserted = MiaoYanCommon.patchContent(container, \(HtmlManager.jsStringLiteral(html)));
                const quoted = container.querySelectorAll('blockquote p');
                return {
                    inserted: inserted.filter((n) => n.nodeType === 1).length,
                    second: parseInt(quoted[1].getAttribute('data-sourcepos'), 10),
                    tail: parseInt(container.querySelector(':scope > p').getAttribute('data-sourcepos'), 10)
                };
            })();
            """
        let raw = try await webView.evaluateJavaScript(script)
        let result = try XCTUnwrap(raw as? [String: Any])
        XCTAssertEqual(result["inserted"] as? Int, 1, "only the quote; the tail is kept and moved a line down")
        XCTAssertEqual(result["second"] as? Int, 4)
        XCTAssertEqual(result["tail"] as? Int, 6)
    }

    @MainActor
    func testUnchangedNoteInsertsNothing() async throws {
        let webView = try await loadPage(Self.before)
        try await mark(webView)
        let result = try await patch(webView, to: Self.before)
        XCTAssertEqual(result["inserted"] as? Int, 0)
        XCTAssertEqual(result["imageKept"] as? Bool, true)
    }

    @MainActor
    func testAPageTheRecordNoLongerDescribesIsRebuilt() async throws {
        let webView = try await loadPage(Self.before)
        try await mark(webView)
        _ = try await webView.evaluateJavaScript("document.getElementById('write').appendChild(document.createElement('hr')); true")
        let result = try await patch(webView, to: Self.before)
        XCTAssertEqual(result["imageKept"] as? Bool, false, "everything is replaced")
        XCTAssertEqual(result["text"] as? String, "Title First paragraph. A B 1 2 Last paragraph.")
        let count = try await webView.evaluateJavaScript("document.querySelectorAll('#write hr').length") as? Int
        XCTAssertEqual(count, 0, "the stray node is gone")
    }

    /// A page with the bundle's renderers, as index.html loads them, showing
    /// `markdown` the way a load does (renderPage).
    @MainActor
    private func loadRenderedPage(_ markdown: String, userAgent: String? = nil) async throws -> WKWebView {
        let html = try XCTUnwrap(MPreviewView.previewHTML(markdown: markdown, useGithubLineBreak: false, imagesStorage: tempDirectory))
        let bundle = commonScript.deletingLastPathComponent().deletingLastPathComponent()
        let scripts = ["highlight.min.js", "katex.min.js", "mhchem.min.js", "auto-render.min.js", "emoji.min.js", "lightense.min.js", "tocbot.min.js", "common.js"]
            .map { "<script src=\"\(bundle.appendingPathComponent("js/\($0)").absoluteString)\"></script>" }.joined()
        let sheets = ["typography.css", "theme-light.css", "base.css"]
            .map { "<link rel=\"stylesheet\" href=\"\(bundle.appendingPathComponent("css/\($0)").absoluteString)\">" }.joined()
        let page = """
            <!doctype html><html><head><meta charset="utf-8">\(sheets)</head><body>
            <div class="toc-hover-trigger"></div><nav class="toc-nav"><div class="toc-content"></div></nav>
            <div class="markdown-body heti" id="write">\(html)</div>
            \(scripts)
            <script>MiaoYanCommon.renderPage(); setTimeout(function() { window.__ready = true; }, 400);</script>
            </body></html>
            """
        let url = tempDirectory.appendingPathComponent("page-\(UUID().uuidString).html")
        try page.write(to: url, atomically: true, encoding: .utf8)
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        webView.customUserAgent = userAgent
        webView.loadFileURL(url, allowingReadAccessTo: URL(fileURLWithPath: "/"))
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            if (try? await webView.evaluateJavaScript("window.__ready === true") as? Bool) == true { return webView }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTFail("page did not load")
        return webView
    }

    /// An exported page runs the same script in whatever browser opens it.
    /// emoji-js chose by user agent: Chrome on Windows got spans pointing at an
    /// image sheet the bundle does not ship, iOS 17 got SoftBank private-use
    /// codes, both blank.
    @MainActor
    func testEmojiShortcodesBecomeNativeCharactersInAnyBrowser() async throws {
        let agents = [
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36",
            "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1",
        ]
        for agent in agents {
            let webView = try await loadRenderedPage("Done :smile:", userAgent: agent)
            let text = try await webView.evaluateJavaScript("document.querySelector('#write p').innerHTML") as? String
            XCTAssertTrue(text?.contains("\u{1F604}") == true, "\(agent): \(text ?? "nil")")
            XCTAssertFalse(text?.contains("emoji-sizer") == true, agent)
        }
    }

    /// The first-run TOC badge was a child of the trigger, so it showed at
    /// the trigger's 0.12 rest opacity, faded with it, and was marked shown
    /// even on a note without a TOC. It now appears only beside a TOC.
    @MainActor
    func testTOCBadgeAppearsOnlyBesideATableOfContents() async throws {
        let probe = """
            return new Promise(function(resolve) {
                \(MPreviewView.tocTipScript)
                setTimeout(function() {
                    var dot = document.getElementById('toc-red-dot-hint');
                    resolve(dot ? getComputedStyle(dot).opacity + '|' + (dot.parentElement === document.body) : 'none');
                }, 1800);
            })
            """
        let withTOC = try await loadRenderedPage("# One\n\nText.\n\n## Two\n\nText.\n\n## Three")
        let shown = try await withTOC.callAsyncJavaScript(probe, contentWorld: .page) as? String
        XCTAssertEqual(shown, "1|true")

        let withoutTOC = try await loadRenderedPage("# Only\n\nText.")
        let hidden = try await withoutTOC.callAsyncJavaScript(probe, contentWorld: .page) as? String
        XCTAssertEqual(hidden, "none")
    }

    /// PNG and snapshot PDF exports put the title above every note, so one
    /// opening with `# Title` printed it twice; HTML export and the paginated
    /// PDF already kept the note's own heading.
    @MainActor
    func testSnapshotExportTitleKeepsTheNotesOwnHeading() async throws {
        let probe = "\(MPreviewView.exportTitleScript(title: "Plan")); document.querySelectorAll('#write h1').length + '|' + document.querySelector('#write h1').textContent"
        let titled = try await loadRenderedPage("# Plan\n\nBody.")
        let kept = try await titled.evaluateJavaScript(probe) as? String
        XCTAssertEqual(kept, "1|Plan")
        let untitled = try await loadRenderedPage("Body only.")
        let added = try await untitled.evaluateJavaScript(probe) as? String
        XCTAssertEqual(added, "1|Plan")
        let quote = try await loadRenderedPage("Body.")
        let tricky = try await quote.evaluateJavaScript("\(MPreviewView.exportTitleScript(title: "It's \"R&D\" </script>")); document.querySelector('#write h1').textContent") as? String
        XCTAssertEqual(tricky, "It's \"R&D\" </script>")
    }

    /// The list search selects its first match in the preview; a PNG drew
    /// that selection, so the snapshot clears it and gives it back after.
    @MainActor
    func testASnapshotLeavesTheSelectionOutAndGivesItBack() async throws {
        let page = try await loadRenderedPage("Body text.")
        let select = """
            var r = document.createRange(); var t = document.querySelector('#write p').firstChild;
            r.setStart(t, 0); r.setEnd(t, 4); getSelection().removeAllRanges(); getSelection().addRange(r); getSelection().toString()
            """
        let selected = try await page.evaluateJavaScript(select) as? String
        XCTAssertEqual(selected, "Body")
        let cleared = try await page.evaluateJavaScript("(function() { \(MPreviewView.selectionClearScript) })(); getSelection().rangeCount") as? Int
        XCTAssertEqual(cleared, 0)
        let restored = try await page.evaluateJavaScript("\(MPreviewView.selectionRestoreScript) getSelection().toString()") as? String
        XCTAssertEqual(restored, "Body")

        _ = try await page.evaluateJavaScript(MPreviewView.findScript(for: "body", move: .stay))
        let highlights = "window.CSS && CSS.highlights ? CSS.highlights.size : 2"
        let found = try await page.evaluateJavaScript(highlights) as? Int
        XCTAssertEqual(found, 2)
        let during = try await page.evaluateJavaScript("(function() { \(MPreviewView.selectionClearScript) })(); \(highlights)") as? Int
        if try await page.evaluateJavaScript("!!(window.CSS && CSS.highlights)") as? Bool == true { XCTAssertEqual(during, 0) }
        let given = try await page.evaluateJavaScript("\(MPreviewView.selectionRestoreScript) \(highlights)") as? Int
        XCTAssertEqual(given, 2)
    }

    /// A table in a quote had lines as tall as its letters, so a cell that
    /// wrapped ran together.
    @MainActor
    func testATableInAQuoteHasTheLineHeightOfAnyTable() async throws {
        let table = "| a |\n|---|\n| one<br>two |"
        let page = try await loadRenderedPage(table + "\n\n> " + table.replacingOccurrences(of: "\n", with: "\n> "))
        let heights =
            try await page.evaluateJavaScript(
                "[...document.querySelectorAll('#write td')].map(c => { const s = getComputedStyle(c); return parseFloat(s.lineHeight) / parseFloat(s.fontSize); })")
            as? [Double]
        let ratios = try XCTUnwrap(heights)
        XCTAssertEqual(ratios.count, 2)
        XCTAssertEqual(ratios[0], ratios[1], accuracy: 0.05, "\(ratios)")
    }

    /// Find counts what the body shows and highlights it all without
    /// changing the page; the contents list and the hidden copy of a formula
    /// each counted once more, and next then stood on nothing.
    @MainActor
    func testFindCountsAndHighlightsWhatTheBodyShows() async throws {
        let page = try await loadRenderedPage(
            "# Apple\n\nOne apple, ap**ple**, \u{C4}PPLE and (a+b).\n\nap\n\nple\n\n$apple$\n\n<details><summary>More</summary>apple</details>\n\n"
                + "| a | b |\n|---|---|\n| green apple | red apple |\n\n" + String(repeating: "Line.\n\n", count: 80) + "Last apple.")
        func find(_ text: String, _ move: MPreviewView.FindMove = .stay) async throws -> [Int] {
            try await page.evaluateJavaScript(MPreviewView.findScript(for: text, move: move)) as? [Int] ?? []
        }
        func text(_ expression: String) async throws -> String {
            try await page.evaluateJavaScript("String(\(expression))") as? String ?? ""
        }
        let html = try await text("document.getElementById('write').innerHTML")
        _ = try await text("document.querySelector('.toc-content').textContent = 'Apple'")

        let first = try await find("apple")
        let total = try XCTUnwrap(first.last)
        XCTAssertEqual(first, [1, total])
        XCTAssertEqual(total, 8, "heading, three in the line, the formula, two cells and the last line")
        let supported = try await text("!!(window.CSS && CSS.highlights)") == "true"
        if supported {
            let sizes = try await text("CSS.highlights.get('miaoyan-find').size + ' ' + CSS.highlights.get('miaoyan-find-current').size")
            XCTAssertEqual(sizes, "7 1")
        }
        let shown = supported ? "[...CSS.highlights.get('miaoyan-find-current')][0].toString()" : "getSelection().toString()"
        for (step, expected) in [(2, "apple"), (3, "apple"), (4, "\u{C4}PPLE")] {
            let at = try await find("apple", .next)
            XCTAssertEqual(at, [step, total])
            let current = try await text(shown)
            XCTAssertEqual(current, expected)
        }
        _ = try await find("apple")
        let kept = try await find("apple", .refresh)
        XCTAssertEqual(kept, [4, total], "the same query stays where it was")
        for _ in 0..<4 { _ = try await find("apple", .next) }
        let scrolled = try await text("scrollY > 500")
        XCTAssertEqual(scrolled, "true", "the last match is scrolled to")
        let wrapped = try await find("apple", .next)
        XCTAssertEqual(wrapped, [1, total])
        let back = try await find("apple", .previous)
        XCTAssertEqual(back, [total, total])

        let literal = try await find("(A+B)")
        XCTAssertEqual(literal, [1, 1])
        let gone = try await find("ap ple")
        XCTAssertEqual(gone, [0, 0], "two paragraphs are not one phrase")
        _ = try await find("apple")
        _ = try await page.evaluateJavaScript("\(MPreviewView.clearFindHighlightsScript) true")
        let left = try await text("window.CSS && CSS.highlights ? CSS.highlights.size : 0")
        XCTAssertEqual(left, "0")
        let after = try await text("document.getElementById('write').innerHTML")
        XCTAssertEqual(after, html, "no element changes")
    }

    /// `\$x and \$y` is two dollar signs, not a formula.
    @MainActor
    func testEscapedDollarsStayTextUnderKaTeX() async throws {
        let webView = try await loadRenderedPage(#"Pay \$x and \$y today."#)
        try await Task.sleep(nanoseconds: 400_000_000)
        let probe = "[document.querySelectorAll('#write .katex').length, document.querySelector('#write p').textContent].join('|')"
        let result = try await webView.evaluateJavaScript(probe) as? String
        XCTAssertEqual(result, "0|Pay $x and $y today.")
    }

    /// A live update did only some of what a load does to the blocks it
    /// inserts: `$5 and $10` typed in split view became a formula, emoji
    /// shortcodes stayed text, a new heading had no id and the table of
    /// contents never saw it.
    @MainActor
    func testALiveUpdateRendersNewBlocksAsALoadDoes() async throws {
        let before = "# One\n\nFirst."
        let after = "# One\n\nFirst.\n\n## Two\n\nIt costs $5 and $10 :smile:\n\nInline $x^2$ math."
        let updated = try await loadRenderedPage(before)
        let html = try XCTUnwrap(MPreviewView.previewHTML(markdown: after, useGithubLineBreak: false, imagesStorage: tempDirectory))
        _ = try await updated.evaluateJavaScript(
            MPreviewView.buildUpdateScript(html: html, initializeMath: true, initializeDiagrams: false, preserveScroll: false))
        try await Task.sleep(nanoseconds: 500_000_000)
        let loaded = try await loadRenderedPage(after)

        let probe = """
            (function() {
                const blocks = Array.from(document.querySelectorAll('#write > *'));
                return {
                    html: blocks.map((b) => b.outerHTML.replace(/ data-sourcepos="[^"]*"/g, '')),
                    katex: document.querySelectorAll('#write .katex').length,
                    skipped: document.querySelectorAll('#write .skip-math-dollar').length,
                    id: (document.querySelector('#write h2') || {}).id,
                    toc: document.querySelectorAll('.toc-content a').length,
                    shortcode: document.getElementById('write').innerHTML.includes(':smile:')
                };
            })();
            """
        let gotRaw = try await updated.evaluateJavaScript(probe)
        let wantRaw = try await loaded.evaluateJavaScript(probe)
        let got = try XCTUnwrap(gotRaw as? [String: Any])
        let want = try XCTUnwrap(wantRaw as? [String: Any])
        XCTAssertEqual(got["skipped"] as? Int, 2, "both amounts stay text: \(got)")
        XCTAssertEqual(got["katex"] as? Int, 1, "only $x^2$ is math")
        XCTAssertEqual(want["shortcode"] as? Bool, false, "a load turns :smile: into an emoji")
        XCTAssertEqual(got["shortcode"] as? Bool, false, "and so does an update")
        XCTAssertEqual(got["id"] as? String, "Two")
        XCTAssertEqual(got["toc"] as? Int, 2, "the new heading joins the table of contents")
        XCTAssertEqual(got["html"] as? [String], want["html"] as? [String], "an updated block reads as a loaded one")
    }

    /// Typing a `\ce{...}` or `\pu{...}` mhchem chemistry formula in split view
    /// renders cleanly through the incremental patch path.
    @MainActor
    func testALiveUpdateRendersMhchemChemistry() async throws {
        let before = "# Chemistry\n\nIntro."
        let after = #"""
            # Chemistry

            Intro.

            Inline $\pu{123 kJ/mol}$.

            $$
            \ce{2H2 + O2 -> 2H2O}
            $$
            """#
        let updated = try await loadRenderedPage(before)
        let html = try XCTUnwrap(MPreviewView.previewHTML(markdown: after, useGithubLineBreak: false, imagesStorage: tempDirectory))
        _ = try await updated.evaluateJavaScript(
            MPreviewView.buildUpdateScript(html: html, initializeMath: true, initializeDiagrams: false, preserveScroll: false))

        let probe = """
            (() => ({
                katex: document.querySelectorAll('#write .katex').length,
                display: document.querySelectorAll('#write .katex-display').length,
                errors: document.querySelectorAll('#write .katex-error').length,
                rawCe: document.getElementById('write').innerText.includes('\\\\ce{'),
                rawPu: document.getElementById('write').innerText.includes('\\\\pu{')
            }))()
            """
        let deadline = Date().addingTimeInterval(10)
        var state: [String: Any] = [:]
        while Date() < deadline {
            state = (try? await updated.evaluateJavaScript(probe) as? [String: Any]) ?? [:]
            if (state["katex"] as? Int) == 2 { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertEqual(state["katex"] as? Int, 2, "\(state)")
        XCTAssertEqual(state["display"] as? Int, 1, "\(state)")
        XCTAssertEqual(state["errors"] as? Int, 0, "\(state)")
        XCTAssertEqual(state["rawCe"] as? Bool, false, "\(state)")
        XCTAssertEqual(state["rawPu"] as? Bool, false, "\(state)")
    }

    /// The first-run TOC badge sits on the body, so switching notes in place
    /// removes it instead of leaving it over a note with no TOC.
    @MainActor
    func testShowingAnotherNoteRemovesTheTOCBadge() async throws {
        let page = try await loadRenderedPage("# One\n\nText.")
        _ = try await page.evaluateJavaScript("(() => { const d = document.createElement('div'); d.id = 'toc-red-dot-hint'; document.body.appendChild(d); return true })()")
        let html = try XCTUnwrap(MPreviewView.previewHTML(markdown: "Two.", useGithubLineBreak: false, imagesStorage: tempDirectory))
        let shown = try await page.evaluateJavaScript(MPreviewView.showNoteScript(html: html))
        XCTAssertEqual(shown as? Bool, true)
        let left = try await page.evaluateJavaScript("document.getElementById('toc-red-dot-hint') !== null")
        XCTAssertEqual(left as? Bool, false)
    }

    /// `\( \)` and `\[ \]` are math in a note with no `$` math, so such a note
    /// has no `$`; the live update still has to initialize KaTeX for it.
    func testBracketMathCountsAsMathOnALiveUpdate() {
        XCTAssertTrue(MPreviewView.needsMathRendering("<p>\\(x\\)</p>"))
        XCTAssertTrue(MPreviewView.needsMathRendering("<p>\\[x\\]</p>"))
        XCTAssertTrue(MPreviewView.needsMathRendering("<p>$x$</p>"))
        XCTAssertFalse(MPreviewView.needsMathRendering("<p>plain [1] (2)</p>"))
    }

    @MainActor
    func testALiveUpdateRendersBracketMathInANoteWithoutDollars() async throws {
        let updated = try await loadRenderedPage("# Chemistry\n\nIntro.")
        let html = try XCTUnwrap(
            MPreviewView.previewHTML(markdown: #"Intro.\n\nWater \(\ce{H2O}\)."#, useGithubLineBreak: false, imagesStorage: tempDirectory))
        XCTAssertFalse(html.contains("$"), html)
        _ = try await updated.evaluateJavaScript(
            MPreviewView.buildUpdateScript(
                html: html, initializeMath: MPreviewView.needsMathRendering(html), initializeDiagrams: false, preserveScroll: false))
        let deadline = Date().addingTimeInterval(10)
        var count = 0
        while Date() < deadline {
            count = (try? await updated.evaluateJavaScript("document.querySelectorAll('#write .katex').length") as? Int) ?? 0
            if count == 1 { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertEqual(count, 1)
    }

    /// Typing an incomplete `\ce{A \bond{} B}` in split view must not abort
    /// live KaTeX rendering for formulas that follow it.
    @MainActor
    func testALiveUpdateRecoversFromMalformedMhchemBond() async throws {
        let before = "# Chemistry\n\nFirst $a^2$."
        let after = #"""
            # Chemistry

            First $a^2$.

            Typing $\ce{A \bond{} B}$.

            Later $E=mc^2$.
            """#
        let updated = try await loadRenderedPage(before)
        let html = try XCTUnwrap(MPreviewView.previewHTML(markdown: after, useGithubLineBreak: false, imagesStorage: tempDirectory))
        _ = try await updated.evaluateJavaScript(
            MPreviewView.buildUpdateScript(html: html, initializeMath: true, initializeDiagrams: false, preserveScroll: false))

        let probe = """
            (() => ({
                katex: document.querySelectorAll('#write .katex').length,
                errors: document.querySelectorAll('#write .katex-error').length,
                hasRawBond: document.getElementById('write').innerText.includes('\\\\bond{}'),
                hasRawLater: document.getElementById('write').innerText.includes('$E=mc^2$')
            }))()
            """
        let deadline = Date().addingTimeInterval(10)
        var state: [String: Any] = [:]
        while Date() < deadline {
            state = (try? await updated.evaluateJavaScript(probe) as? [String: Any]) ?? [:]
            if (state["katex"] as? Int) == 2 { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertEqual(state["katex"] as? Int, 2, "\(state)")
        XCTAssertEqual(state["errors"] as? Int, 0, "\(state)")
        XCTAssertEqual(state["hasRawBond"] as? Bool, true, "\(state)")
        XCTAssertEqual(state["hasRawLater"] as? Bool, false, "\(state)")
    }

    /// Each heading shows a small link beside it on hover, as on GitHub,
    /// without changing its id or its text, and an in-page link reaches a
    /// heading whose id is no CSS selector: `querySelector('#1. Intro')`
    /// threw, so the click did nothing.
    @MainActor
    func testHeadingsCarryAHoverLinkThatScrollsToThem() async throws {
        let filler = (1...60).map { "Paragraph \($0)." }.joined(separator: "\n\n")
        let webView = try await loadRenderedPage("# 1. Intro\n\nText.\n\n\(filler)\n\n## Two\n\n[back](#1.%20Intro)\n\n\(filler)")
        let probe = """
            (function() {
                MiaoYanCommon.setupHeaderAnchors();
                const h = document.querySelector('#write h1');
                const links = Array.from(document.querySelectorAll('#write .heading-anchor'));
                const style = getComputedStyle(links[0]);
                const range = document.createRange();
                range.selectNodeContents(h);
                getSelection().removeAllRanges();
                getSelection().addRange(range);
                const copied = MiaoYanCommon.selectionPayload();
                getSelection().removeAllRanges();
                return {
                    ids: Array.from(document.querySelectorAll('#write h1, #write h2'), (x) => x.id),
                    hrefs: links.map((a) => a.getAttribute('href')),
                    text: h.textContent,
                    opacity: style.opacity,
                    transition: style.transitionDuration + ' ' + style.transitionTimingFunction,
                    reduced: matchMedia('(prefers-reduced-motion: reduce)').matches,
                    copied: copied.html
                };
            })();
            """
        let raw = try await webView.evaluateJavaScript(probe)
        let result = try XCTUnwrap(raw as? [String: Any])
        XCTAssertEqual(result["ids"] as? [String], ["1. Intro", "Two"], "ids stay the heading's text")
        XCTAssertEqual(result["hrefs"] as? [String], ["#1.%20Intro", "#Two"], "one link per heading, even when run again")
        XCTAssertEqual(result["text"] as? String, "1. Intro")
        XCTAssertEqual(result["opacity"] as? String, "0", "hidden until the pointer is over the heading")
        // CI's runner has Reduce Motion on, where the link appears without
        // the fade, as sumi asks; it fades in 0.12s everywhere else.
        let reduced = result["reduced"] as? Bool ?? false
        XCTAssertEqual(result["transition"] as? String, reduced ? "0s ease" : "0.12s ease-out")
        XCTAssertEqual(result["copied"] as? String, "1. Intro", "copying a heading leaves the link behind")

        _ = try await webView.evaluateJavaScript("window.scrollTo(0, document.body.scrollHeight); document.querySelector('#write a[href=\"#1.%20Intro\"]').click(); true")
        try await Task.sleep(nanoseconds: 900_000_000)
        let top = try await webView.evaluateJavaScript("Math.round(document.getElementById('1. Intro').getBoundingClientRect().top)") as? Int
        XCTAssertNotNil(top)
        XCTAssertLessThan(abs(top ?? 9_999), 40, "the link scrolled to the heading")

        let asExported = """
            (function() {
                document.querySelectorAll('.heading-anchor').forEach((a) => a.remove());
                const base = document.createElement('base');
                base.href = 'https://cdn.miaoyan.app/Resources/DownView.bundle/';
                document.head.appendChild(base);
                MiaoYanCommon.setupHeaderAnchors();
                return document.querySelectorAll('.heading-anchor').length;
            })();
            """
        let exported = try await webView.evaluateJavaScript(asExported) as? Int
        XCTAssertEqual(exported, 0, "exported HTML has no hover links")

        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let base = try String(contentsOf: root.appendingPathComponent("Resources/DownView.bundle/css/base.css"), encoding: .utf8)
        XCTAssertTrue(base.contains("@media print {\n  #write .heading-anchor {\n    display: none !important;"), "print")
        XCTAssertTrue(base.contains("@media (prefers-reduced-motion: no-preference) {\n  #write .heading-anchor {\n    transition"), "Reduce Motion")
        XCTAssertTrue(HtmlManager.paginatedPrintCSS().contains(".heading-anchor"), "PDF")
        let export = try String(contentsOf: root.appendingPathComponent("Extensions/MPreviewView+Export.swift"), encoding: .utf8)
        XCTAssertTrue(export.contains(".heading-anchor { display: none !important; }"), "PNG")
    }

    /// A sync from another device rewrote the paragraph at the top of the
    /// view and added text above it. The update held only that paragraph in
    /// place, and it was the one replaced, so the page fell back to the
    /// source line it read before the update: with lines added above, that
    /// line named text further up and the reader's place jumped. The next
    /// block in view that the update keeps now holds still instead.
    @MainActor
    func testAnOutsideEditToTheTopBlockInViewKeepsTheReaderInPlace() async throws {
        let filler = String(repeating: "word ", count: 30)
        let paragraphs = (1...80).map { "Paragraph \($0) \(filler)" }
        var edited = paragraphs
        edited[39] = "Paragraph 40 rewritten on another device."
        edited.insert(contentsOf: ["Added one.", "Added two.", "Added three."], at: 10)
        let webView = try await loadRenderedPage(paragraphs.joined(separator: "\n\n"))
        // As in the app's window: animation frames run (an offscreen test
        // view never runs them) and the source-line index is installed.
        _ = try await webView.evaluateJavaScript("window.requestAnimationFrame = (callback) => setTimeout(callback, 16); 0")
        _ = try await webView.evaluateJavaScript(MPreviewView.scrollSyncScript + "; 0")
        let topOfFortyOne = """
            (function() {
                const p = Array.from(document.querySelectorAll('#write > p')).find((p) => p.textContent.startsWith('Paragraph 41 '));
                return p.getBoundingClientRect().top;
            })();
            """
        // Paragraph 40 straddles the top edge of the view, 41 sits below it.
        _ = try await webView.evaluateJavaScript(
            """
            (function() {
                const p = Array.from(document.querySelectorAll('#write > p'))[39];
                window.scrollTo(0, p.getBoundingClientRect().top + window.pageYOffset + 10);
                window.__miaoyanSync.rebuild();
                return 0;
            })();
            """)
        let beforeRaw = try await webView.evaluateJavaScript(topOfFortyOne)
        let before = try XCTUnwrap(beforeRaw as? Double)
        XCTAssertGreaterThan(before, 0)
        XCTAssertLessThan(before, 600, "paragraph 41 is in view")

        let html = try XCTUnwrap(
            MPreviewView.previewHTML(markdown: edited.joined(separator: "\n\n"), useGithubLineBreak: false, imagesStorage: tempDirectory))
        _ = try await webView.evaluateJavaScript(
            MPreviewView.buildUpdateScript(html: html, initializeMath: false, initializeDiagrams: false, preserveScroll: true))
        try await Task.sleep(nanoseconds: 300_000_000)

        let afterRaw = try await webView.evaluateJavaScript(topOfFortyOne)
        let after = try XCTUnwrap(afterRaw as? Double)
        XCTAssertEqual(after, before, accuracy: 1, "the words under the reader stay put")
    }

    /// With the editor scrolled to its end the split preview showed the
    /// block for the editor's top line and stopped there, short of its own
    /// end whenever the note's tail is taller in the page than in the
    /// source. The page now adds what is missing as the editor nears its
    /// end, takes a place part way down a line, and shows its top edge when
    /// the editor is on the first line.
    @MainActor
    func testTheSplitPreviewReachesItsEdgesWithTheEditor() async throws {
        let filler = String(repeating: "word ", count: 30)
        let paragraphs = (1...60).map { "Paragraph \($0) \(filler)" }
        let webView = try await loadRenderedPage(paragraphs.joined(separator: "\n\n"))
        // The app's page has a margin above the note's first block.
        _ = try await webView.evaluateJavaScript("document.getElementById('write').style.paddingTop = '80px'; 0")
        _ = try await webView.evaluateJavaScript(MPreviewView.scrollSyncScript + "; 0")
        func scrolled(_ call: String) async throws -> Double {
            let script = "(function() { window.__miaoyanSync.rebuild(); window.__miaoyanSync.\(call); return window.scrollY; })();"
            let value = try await webView.evaluateJavaScript(script)
            return try XCTUnwrap(value as? Double)
        }
        let maxScrollRaw = try await webView.evaluateJavaScript("document.documentElement.scrollHeight - window.innerHeight")
        let maxScroll = try XCTUnwrap(maxScrollRaw as? Double)

        // Paragraph n is on source line 2n - 1. The editor's end is line 91.
        let alone = try await scrolled("scrollToLine(91)")
        XCTAssertLessThan(alone, maxScroll - 300, "the tail is taller than a screen")
        let far = try await scrolled("scrollToLine(41, 91, 0)")
        let farAlone = try await scrolled("scrollToLine(41)")
        XCTAssertEqual(far, farAlone, accuracy: 0.5, "away from the end the line alone decides")
        let half = try await scrolled("scrollToLine(71, 91, 0.5)")
        let halfAlone = try await scrolled("scrollToLine(71)")
        XCTAssertEqual(half, halfAlone + (maxScroll - alone) / 2, accuracy: 1)
        let atEnd = try await scrolled("scrollToLine(91, 91, 1)")
        XCTAssertEqual(atEnd, maxScroll, accuracy: 1, "both panes at their end")

        // The same through the script the editor's call runs.
        let fromEditor = try XCTUnwrap(MPreviewView.scrollToLineScript(91.25, end: (91.25, 1)))
        XCTAssertTrue(fromEditor.contains("scrollToLine(91.25, 91.25, 1.0)"), fromEditor)
        _ = try await scrolled("scrollToLine(1)")
        _ = try await webView.evaluateJavaScript(fromEditor + "; 0")
        let viaSwiftRaw = try await webView.evaluateJavaScript("window.scrollY")
        XCTAssertEqual(try XCTUnwrap(viaSwiftRaw as? Double), maxScroll, accuracy: 1)
        let alonePlain = try XCTUnwrap(MPreviewView.scrollToLineScript(41))
        XCTAssertTrue(alonePlain.contains("scrollToLine(41.0)"), "preview mode's callers pass a line alone")
        XCTAssertNil(MPreviewView.scrollToLineScript(.nan))

        let first = try await scrolled("scrollToLine(1)")
        XCTAssertEqual(first, 0, "the first line shows the page from its top edge")
        let third = try await scrolled("scrollToLine(3)")
        let between = try await scrolled("scrollToLine(2.5)")
        XCTAssertGreaterThan(third, 20)
        XCTAssertEqual(between, third * 0.75, accuracy: 1, "a place part way down a line")
    }

    /// The page reports its scrolls so the editor can follow, and the
    /// editor ignored them for 50ms after moving the page itself. An echo
    /// later than that read as the reader scrolling the preview and moved
    /// the editor on its own; the page now knows where it was put and keeps
    /// quiet while it is still there.
    @MainActor
    func testThePageDoesNotReportTheScrollTheEditorGaveIt() async throws {
        let filler = String(repeating: "word ", count: 30)
        let paragraphs = (1...60).map { "Paragraph \($0) \(filler)" }
        let webView = try await loadRenderedPage(paragraphs.joined(separator: "\n\n"))
        let setUp = """
            window.requestAnimationFrame = (callback) => setTimeout(callback, 16);
            window.__reported = [];
            Object.defineProperty(window, 'webkit', { configurable: true, value: { messageHandlers: { previewScroll: {
                postMessage: (message) => window.__reported.push(message.line)
            } } } });
            0
            """
        _ = try await webView.evaluateJavaScript(setUp)
        _ = try await webView.evaluateJavaScript(MPreviewView.scrollSyncScript + "; 0")
        func reported() async throws -> Int {
            try await Task.sleep(nanoseconds: 150_000_000)
            let count = try await webView.evaluateJavaScript("window.__reported.length")
            return try XCTUnwrap(count as? Int)
        }

        _ = try await webView.evaluateJavaScript("window.__miaoyanSync.rebuild(); window.__miaoyanSync.scrollToLine(41); 0")
        let afterEditor = try await reported()
        XCTAssertEqual(afterEditor, 0, "the editor's own move is not a scroll to follow")
        _ = try await webView.evaluateJavaScript("window.scrollBy(0, 400); 0")
        let afterReader = try await reported()
        XCTAssertEqual(afterReader, 1, "the reader's scroll is")
    }

    /// Split view loaded its page again from the top when the open note
    /// changed on disk, so a sync from another device threw the reader back
    /// to the start. A change from outside now patches the page in place in
    /// split view too; typing and opening notes keep their own paths.
    @MainActor
    func testAnOutsideChangePatchesTheSplitPreviewInPlace() {
        let outside = FillOptions(highlight: true, saveTyping: false, force: false, needScrollToCursor: false, keepPlace: true)
        let plain = FillOptions(highlight: true, saveTyping: false, force: false, needScrollToCursor: true)
        func patches(preview: Bool = false, split: Bool = false, presentation: Bool = false, _ options: FillOptions, same: Bool = true) -> Bool {
            EditTextView.patchesPreviewInPlace(preview: preview, split: split, presentation: presentation, options: options, showsSameNote: same)
        }
        XCTAssertTrue(patches(split: true, outside))
        XCTAssertFalse(patches(split: true, plain), "split view's other refills still load")
        XCTAssertTrue(patches(preview: true, outside))
        XCTAssertTrue(patches(preview: true, plain), "preview mode already patched the note it shows")
        XCTAssertFalse(patches(split: true, outside, same: false), "another note loads")
        XCTAssertFalse(patches(split: true, presentation: true, outside))
        XCTAssertFalse(patches(split: true, .forced))
    }

    /// A remote image never seen before renders unmeasured; once its size
    /// is learnt the next render writes it into the tag. That changed the
    /// paragraph's key, so the first edit after it replaced the paragraph
    /// and loaded the picture again, though the page had already sized it.
    @MainActor
    func testALearntRemoteImageSizeKeepsItsParagraph() async throws {
        let first = "https://example.invalid/\(UUID().uuidString).png"
        let styled = "https://example.invalid/\(UUID().uuidString).png"
        let markdown = "Intro.\n\n![](\(first))\n\n<p><img src=\"\(styled)\" style=\"zoom:50%\"></p>\n\nAfter."
        let webView = try await loadRenderedPage(markdown)
        _ = try await webView.evaluateJavaScript("document.querySelectorAll('#write img').forEach((img) => img.__mark = 'kept'); true")

        RemoteImageSizes.shared.record(url: first, width: 640, height: 480)
        RemoteImageSizes.shared.record(url: styled, width: 300, height: 200)
        let sized = try XCTUnwrap(MPreviewView.previewHTML(markdown: markdown + " Edited.", useGithubLineBreak: false, imagesStorage: tempDirectory))
        XCTAssertTrue(sized.contains("aspect-ratio: 640 / 480"), sized)
        XCTAssertTrue(sized.contains("aspect-ratio: 300 / 200; zoom:50%"), sized)
        let script = """
            (function() {
                const inserted = MiaoYanCommon.patchContent(document.getElementById('write'), \(HtmlManager.jsStringLiteral(sized)));
                return {
                    inserted: inserted.filter((n) => n.nodeType === 1).length,
                    kept: Array.from(document.querySelectorAll('#write img'), (img) => img.__mark === 'kept')
                };
            })();
            """
        let raw = try await webView.evaluateJavaScript(script)
        let result = try XCTUnwrap(raw as? [String: Any])
        XCTAssertEqual(result["inserted"] as? Int, 1, "only the edited paragraph")
        XCTAssertEqual(result["kept"] as? [Bool], [true, true])

        let rewritten = "<p><img src=\"\(styled)\" width=\"120\" style=\"zoom:50%\"></p>"
        let html = try XCTUnwrap(
            MPreviewView.previewHTML(
                markdown: markdown.replacingOccurrences(of: "<p><img src=\"\(styled)\" style=\"zoom:50%\"></p>", with: rewritten) + " Edited.",
                useGithubLineBreak: false, imagesStorage: tempDirectory))
        let again = try await webView.evaluateJavaScript(
            "MiaoYanCommon.patchContent(document.getElementById('write'), \(HtmlManager.jsStringLiteral(html))).filter((n) => n.nodeType === 1).length")
        XCTAssertEqual(again as? Int, 1, "a width the note writes itself still counts")
    }

    /// A reload while an in-place switch is still rendering (the app comes
    /// back to the front, WebContent restarts) loaded the note being
    /// replaced, which cancelled the switch and left the preview on it while
    /// the list showed the next one.
    func testReloadsMidSwitchLoadTheNoteOnItsWayIn() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("Views/MPreviewView.swift"), encoding: .utf8)
        XCTAssertTrue(source.contains("if let note = inPlaceNote ?? self.note {\n            self.load(note: note, force: true)"), "WebContent restart")
        XCTAssertTrue(source.contains("guard let note = inPlaceNote ?? note else { return }\n        load(note: note, force: true)"), "app reactivation")
    }

    /// The first Command-3 on a long note showed its top, and so did the split
    /// pane back from preview: the scroll to the editor's line ran on a page
    /// that was ready but still held another note (the blank one preloaded
    /// before the first preview) and was lost when the note arrived. A closure
    /// for a note now waits until the page shows that note, through a full
    /// load and through an in-place switch, and one for a note the page did
    /// not end up showing never runs.
    @MainActor
    func testAClosureForANoteWaitsUntilThePageShowsIt() async throws {
        let project = Project(url: tempDirectory, label: "test", isRoot: true)
        func makeNote(_ name: String, _ body: String) throws -> Note {
            let url = tempDirectory.appendingPathComponent(name)
            try body.write(to: url, atomically: true, encoding: .utf8)
            let note = Note(url: url, with: project)
            note.content = NSMutableAttributedString(string: body)
            note.markContentAsLoaded()
            return note
        }
        let first = try makeNote("first.md", "First.")
        let second = try makeNote("second.md", "Second.")
        let third = try makeNote("third.md", "Third.")
        let preview = MPreviewView(frame: NSRect(x: 0, y: 0, width: 400, height: 300), note: first, closure: nil)

        let firstShown = expectation(description: "first note shown")
        preview.load(note: first)
        preview.runWhenShowing(first) { firstShown.fulfill() }
        await fulfillment(of: [firstShown], timeout: 20)

        // Text Position changed since the page was built: it loads again.
        let wasCentred = UserDefaultsManagement.centersText
        XCTAssertTrue(preview.pageStyleIsCurrent)
        UserDefaultsManagement.centersText.toggle()
        XCTAssertFalse(preview.pageStyleIsCurrent, "a page from before the change would be patched in place")
        UserDefaultsManagement.centersText = wasCentred

        var shownWith: [Note?] = []
        preview.runWhenShowing(second) { shownWith.append(preview.displayedNote) }
        XCTAssertTrue(shownWith.isEmpty, "the page is ready but holds the first note")

        let secondShown = expectation(description: "second note shown")
        let secondLoaded = expectation(description: "second load completion fired after scroll")
        var events: [String] = []
        preview.load(note: second) {
            events.append("revealed")
            secondLoaded.fulfill()
        }
        preview.runWhenShowing(first) { XCTFail("the page did not show the first note again") }
        preview.runWhenShowing(second) {
            events.append("shown")
            secondShown.fulfill()
        }
        // The page that was up finishing while the second note still renders
        // (the blank preload, on a Command-3 right after launch) dropped the
        // closure for the second note, and it opened at the top (2026-11-22).
        // It must also not fire the newer load's reveal completion prematurely.
        preview.webView(preview, didFinish: nil)
        XCTAssertTrue(events.isEmpty, "a superseded didFinish must not reveal or drain the newer note")
        await fulfillment(of: [secondShown, secondLoaded], timeout: 20)
        XCTAssertEqual(events, ["shown", "revealed"])
        XCTAssertEqual(shownWith.count, 1)
        XCTAssertTrue(shownWith.first.flatMap { $0 } === second)

        var ranAtOnce = false
        preview.runWhenShowing(second) { ranAtOnce = true }
        XCTAssertTrue(ranAtOnce, "a page already showing the note runs it at once")

        let thirdShown = expectation(description: "third note shown in place")
        var thirdShownWith: Note?
        preview.runWhenShowing(third) {
            thirdShownWith = preview.displayedNote
            thirdShown.fulfill()
        }
        preview.showNoteInPlace(third)
        await fulfillment(of: [thirdShown], timeout: 20)
        XCTAssertTrue(thirdShownWith === third)
    }
}
