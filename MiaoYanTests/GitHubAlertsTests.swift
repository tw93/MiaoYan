import XCTest

@testable import MiaoYan

final class GitHubAlertsTests: XCTestCase {

    // MARK: - Full render pipeline

    func testRenderConvertsNoteAlert() {
        let markdown = "> [!NOTE]\n> Useful information."
        let html = renderMarkdownHTML(markdown: markdown, useGithubLineBreak: false)!

        XCTAssertTrue(html.contains("markdown-alert markdown-alert-note"))
        XCTAssertTrue(html.contains("markdown-alert-title"))
        XCTAssertTrue(html.contains(">Note</p>"))
        XCTAssertTrue(html.contains("Useful information."))
        XCTAssertFalse(html.contains("[!NOTE]"))
        XCTAssertFalse(html.contains("<blockquote"))
    }

    func testRenderConvertsAlertWithGithubLineBreak() {
        let markdown = "> [!WARNING]\n> Careful here."
        let html = renderMarkdownHTML(markdown: markdown, useGithubLineBreak: true)!

        XCTAssertTrue(html.contains("markdown-alert-warning"))
        XCTAssertTrue(html.contains("Careful here."))
        XCTAssertFalse(html.contains("[!WARNING]"))
    }

    func testRenderAllFiveKinds() {
        for (marker, className) in [
            ("NOTE", "note"), ("TIP", "tip"), ("IMPORTANT", "important"),
            ("WARNING", "warning"), ("CAUTION", "caution"),
        ] {
            let html = renderMarkdownHTML(markdown: "> [!\(marker)]\n> body", useGithubLineBreak: false)!
            XCTAssertTrue(html.contains("markdown-alert-\(className)"), "missing class for \(marker)")
        }
    }

    // MARK: - Transform edge cases

    func testMarkerOnlyBlockquote() {
        let html = renderMarkdownHTML(markdown: "> [!TIP]", useGithubLineBreak: false)!

        XCTAssertTrue(html.contains("markdown-alert-tip"))
        XCTAssertFalse(html.contains("[!TIP]"))
        XCTAssertFalse(html.contains("<p></p>"))
    }

    func testMarkerIsCaseInsensitive() {
        let html = renderMarkdownHTML(markdown: "> [!note]\n> lower", useGithubLineBreak: false)!
        XCTAssertTrue(html.contains("markdown-alert-note"))
    }

    func testUnknownMarkerStaysBlockquote() {
        let html = renderMarkdownHTML(markdown: "> [!DANGER]\n> not a github kind", useGithubLineBreak: false)!

        XCTAssertTrue(html.contains("<blockquote"))
        XCTAssertFalse(html.contains("markdown-alert"))
    }

    func testMarkerGluedToTextStaysBlockquote() {
        let html = transformGitHubAlerts(in: "<blockquote>\n<p>[!NOTE]: glued</p>\n</blockquote>")

        XCTAssertTrue(html.contains("<blockquote"))
        XCTAssertFalse(html.contains("markdown-alert"))
    }

    func testPlainBlockquoteUntouched() {
        let input = "<blockquote>\n<p>ordinary quote</p>\n</blockquote>"
        XCTAssertEqual(transformGitHubAlerts(in: input), input)
    }

    func testMarkerInsideCodeBlockUntouched() {
        let html = renderMarkdownHTML(markdown: "```\n> [!NOTE]\n```", useGithubLineBreak: false)!

        XCTAssertTrue(html.contains("[!NOTE]"))
        XCTAssertFalse(html.contains("markdown-alert"))
    }

    func testNestedBlockquoteInsideAlertKeepsBalance() {
        let markdown = "> [!NOTE]\n> outer\n> > inner quote"
        let html = renderMarkdownHTML(markdown: markdown, useGithubLineBreak: false)!

        XCTAssertTrue(html.contains("markdown-alert-note"))
        XCTAssertTrue(html.contains("inner quote"))
        // Inner plain blockquote survives, and tags stay balanced.
        XCTAssertEqual(html.components(separatedBy: "<blockquote").count - 1, 1)
        XCTAssertEqual(html.components(separatedBy: "</blockquote>").count - 1, 1)
        XCTAssertEqual(html.components(separatedBy: "</div>").count - 1, 1)
    }

    func testTwoSiblingAlerts() {
        let markdown = "> [!NOTE]\n> first\n\n> [!CAUTION]\n> second"
        let html = renderMarkdownHTML(markdown: markdown, useGithubLineBreak: false)!

        XCTAssertTrue(html.contains("markdown-alert-note"))
        XCTAssertTrue(html.contains("markdown-alert-caution"))
        XCTAssertFalse(html.contains("<blockquote"))
    }

    func testMultiParagraphAlertBody() {
        let markdown = "> [!IMPORTANT]\n> first paragraph\n>\n> second paragraph"
        let html = renderMarkdownHTML(markdown: markdown, useGithubLineBreak: false)!

        XCTAssertTrue(html.contains("markdown-alert-important"))
        XCTAssertTrue(html.contains("first paragraph"))
        XCTAssertTrue(html.contains("second paragraph"))
        XCTAssertFalse(html.contains("<blockquote"))
    }

    func testSourcePosAttributePreserved() {
        let markdown = "> [!NOTE]\n> body"
        let html = renderMarkdownHTML(markdown: markdown, useGithubLineBreak: false)!

        // cmark renders with SOURCEPOS; the wrapper div keeps the blockquote's attrs.
        XCTAssertTrue(html.contains("<div class=\"markdown-alert markdown-alert-note\" data-sourcepos="))
    }

    // MARK: - Highlight (==text==) and Footnote Rendering

    func testHighlightMarksProseAndNestedEmphasis() {
        let html = renderMarkdownHTML(
            markdown: "Read ==key **point**== and ==中文重点==.", useGithubLineBreak: false)!
        XCTAssertTrue(html.contains("<mark>key <strong>point</strong></mark>"), html)
        XCTAssertTrue(html.contains("<mark>中文重点</mark>"), html)
    }

    func testHighlightSkipsCodeMathOperatorsUrlsAndEscapes() {
        let markdown = """
            Inline `==code==` and comparison a == b && c === d and \\==escaped==.
            Link [search](https://example.com/?q==1&r==2), bare https://example.com/?a==1&b==2 and math $x == y$.

            ```swift
            let x = "==not highlighted=="
            ```
            """
        let html = renderMarkdownHTML(markdown: markdown, useGithubLineBreak: false)!
        XCTAssertFalse(html.contains("<mark>"), html)
        XCTAssertTrue(html.contains("==escaped=="), html)
        XCTAssertTrue(html.contains("https://example.com/?q==1&amp;r==2"), html)
    }

    /// `==` inside math is an operator; a line with two formulas was wrapped
    /// from the first formula's `==` to the second's, breaking both.
    func testHighlightLeavesMathWithoutSpacesAlone() {
        let markdown = """
            Inline $a==b$ and $c==d$, display $$x==y==z$$ with ==real==.

            $$
            f==g
            $$
            """
        let html = renderMarkdownHTML(markdown: markdown, useGithubLineBreak: false)!
        XCTAssertTrue(html.contains("$a==b$ and $c==d$"), html)
        XCTAssertTrue(html.contains("$$x==y==z$$"), html)
        XCTAssertTrue(html.contains("<mark>real</mark>"), html)
        XCTAssertEqual(html.components(separatedBy: "<mark>").count, 2, html)
        let around = renderMarkdownHTML(markdown: "==note $a==b$ here==", useGithubLineBreak: false)!
        XCTAssertTrue(around.contains("<mark>note $a==b$ here</mark>"), around)
        let latexParens = renderMarkdownHTML(markdown: #"Compare \(a==b\) and \(c==d\), plus \[p==q\]."#, useGithubLineBreak: false)!
        XCTAssertFalse(latexParens.contains("<mark>"), latexParens)
    }

    @MainActor
    func testEditorHighlightsMarkSpanAndClearsInsideCodeFence() {
        let dir = FileManager.default.temporaryDirectory
        let project = Project(url: dir, label: "test", isRoot: true)
        let note = Note(url: dir.appendingPathComponent("HighlightTest.md"), with: project)
        let storage = NSTextStorage(string: "Keep ==warm mark== plain\n\n```\n==in code==\n```\n")
        MarkdownRuleHighlighter.highlightMarkdown(attributedString: storage, note: note)
        NotesTextProcessor.highlightFencedAndIndentCodeBlocks(attributedString: storage)

        let ns = storage.string as NSString
        let openDelimRange = ns.range(of: "==")
        let innerRange = ns.range(of: "warm mark")
        let codeInnerRange = ns.range(of: "in code")
        let plainFont = storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        let delimFont = storage.attribute(.font, at: openDelimRange.location, effectiveRange: nil) as? NSFont
        XCTAssertEqual(delimFont, plainFont, "closing == keeps the prose font so typing does not jitter")
        XCTAssertNotNil(storage.attribute(.markHighlight, at: innerRange.location, effectiveRange: nil))
        XCTAssertNotNil(storage.attribute(.backgroundColor, at: innerRange.location, effectiveRange: nil))
        XCTAssertNil(storage.attribute(.markHighlight, at: codeInnerRange.location, effectiveRange: nil))
        XCTAssertNil(storage.attribute(.backgroundColor, at: codeInnerRange.location, effectiveRange: nil))
    }

    /// The editor pairs `==` where the preview does: not across two inline
    /// formulas, inside a bare URL or over a table row's pipe, while a
    /// highlight around a formula still holds it.
    @MainActor
    func testEditorHighlightSkipsMathURLsAndTableCellsAsThePreviewDoes() {
        let dir = FileManager.default.temporaryDirectory
        let note = Note(url: dir.appendingPathComponent("HighlightMasks.md"), with: Project(url: dir, label: "test", isRoot: true))
        for (text, washed) in [
            ("$a==b$ and $c==d$", "and"),
            ("see https://example.com/?q==1&r==2 now", "1&r"),
            ("| x==1 | y==2 |\n| --- | --- |", " | "),
            (#"\(a==b\) and \(c==d\)"#, "and"),
        ] {
            let storage = NSTextStorage(string: text)
            MarkdownRuleHighlighter.highlightMarkdown(attributedString: storage, note: note)
            let at = (text as NSString).range(of: washed).location
            XCTAssertNil(storage.attribute(.markHighlight, at: at, effectiveRange: nil), text)
            XCTAssertFalse((renderMarkdownHTML(markdown: text, useGithubLineBreak: false) ?? "").contains("<mark>"), text)
        }
        let around = NSTextStorage(string: "==note $a==b$ here==")
        MarkdownRuleHighlighter.highlightMarkdown(attributedString: around, note: note)
        XCTAssertNotNil(around.attribute(.markHighlight, at: (around.string as NSString).range(of: "here").location, effectiveRange: nil))
    }

    /// A highlight around inline code closes in the preview as in the editor,
    /// and `\==x==` is literal in the editor as in the preview: the preview
    /// read the code span as a line break and left `==` on screen, while the
    /// editor painted the escaped span.
    @MainActor
    func testHighlightAroundCodeAndEscapedEqualsMatchTheEditor() {
        let html = renderMarkdownHTML(markdown: "==run `npm i` now== and <kbd>==k==</kbd>", useGithubLineBreak: false)!
        XCTAssertTrue(html.contains("<mark>run <code>npm i</code> now</mark>"), html)
        XCTAssertFalse(html.contains("<kbd><mark>"), html)
        // A `$` inside code does not pair with a later one as math.
        let money = renderMarkdownHTML(markdown: "`$HOME` is ==key== for $5", useGithubLineBreak: false)!
        XCTAssertTrue(money.contains("<mark>key</mark>"), money)
        let dir = FileManager.default.temporaryDirectory
        let note = Note(url: dir.appendingPathComponent("HighlightEscape.md"), with: Project(url: dir, label: "test", isRoot: true))
        let storage = NSTextStorage(string: #"keep \==plain== and ==warm=="#)
        MarkdownRuleHighlighter.highlightMarkdown(attributedString: storage, note: note)
        let ns = storage.string as NSString
        XCTAssertNil(storage.attribute(.markHighlight, at: ns.range(of: "plain").location, effectiveRange: nil))
        XCTAssertNotNil(storage.attribute(.markHighlight, at: ns.range(of: "warm").location, effectiveRange: nil))
    }

    func testFootnotesEmitFootnoteSectionAndRefAnchors() {
        let html = renderMarkdownHTML(markdown: "Claim[^1]\n\n[^1]: Grounded source.", useGithubLineBreak: false)!
        XCTAssertTrue(html.contains("class=\"footnotes\""), html)
        XCTAssertTrue(html.contains("class=\"footnote-ref\""), html)
        XCTAssertTrue(html.contains("Grounded source."), html)
    }

    func testSingleTildeStaysLiteralWhileDoubleTildeStrikesThrough() {
        let html = renderMarkdownHTML(
            markdown: "预计 ~900/多~，另 ~5kg~，以及 ~~已删除~~ 与 ~foo~。",
            useGithubLineBreak: false
        )!
        XCTAssertTrue(html.contains("预计 ~900/多~，另 ~5kg~"), html)
        XCTAssertTrue(html.contains("~foo~"), html)
        XCTAssertTrue(html.contains("<del>已删除</del>"), html)
        XCTAssertFalse(html.contains("<del>900/多</del>"), html)
        XCTAssertFalse(html.contains("<del>5kg</del>"), html)
        XCTAssertFalse(html.contains("<del>foo</del>"), html)
    }
}
