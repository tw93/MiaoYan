import XCTest

@testable import MiaoYan

final class TypographyCleanerTests: XCTestCase {

    // MARK: - Pangu spacing

    func testInsertsSpaceBetweenCJKAndLatin() {
        XCTAssertEqual(TypographyCleaner.clean("使用Swift开发"), "使用 Swift 开发")
    }

    func testInsertsSpaceBetweenCJKAndDigits() {
        XCTAssertEqual(TypographyCleaner.clean("第3章共10节"), "第 3 章共 10 节")
    }

    func testExistingSpacingUntouched() {
        XCTAssertEqual(TypographyCleaner.clean("使用 Swift 开发"), "使用 Swift 开发")
    }

    func testPureEnglishUntouched() {
        let text = "Plain English sentence, nothing to do."
        XCTAssertEqual(TypographyCleaner.clean(text), text)
    }

    // MARK: - Punctuation width

    func testHalfwidthCommaAfterCJKBecomesFullwidth() {
        XCTAssertEqual(TypographyCleaner.clean("你好,世界"), "你好\u{FF0C}世界")
    }

    func testHalfwidthPeriodAtClauseEndBecomesFullwidth() {
        XCTAssertEqual(TypographyCleaner.clean("结束了. 下一句"), "结束了。下一句")
    }

    func testVersionNumberDotUntouched() {
        XCTAssertEqual(TypographyCleaner.clean("版本 3.5 发布"), "版本 3.5 发布")
    }

    func testTimeColonUntouched() {
        XCTAssertEqual(TypographyCleaner.clean("时间 10:00 开始"), "时间 10:00 开始")
    }

    func testColonAfterCJKBecomesFullwidth() {
        XCTAssertEqual(TypographyCleaner.clean("注意:这是重点"), "注意\u{FF1A}这是重点")
    }

    func testFullwidthAlphanumericsBecomeHalfwidth() {
        XCTAssertEqual(TypographyCleaner.clean("\u{FF21}\u{FF22}\u{FF23}\u{FF11}\u{FF12}\u{FF13}"), "ABC123")
    }

    func testImageSyntaxBangUntouched() {
        XCTAssertEqual(TypographyCleaner.clean("如图![](i/a.png)"), "如图![](i/a.png)")
    }

    // MARK: - Em dash and ellipsis

    func testSingleEmDashBetweenCJKBecomesComma() {
        XCTAssertEqual(TypographyCleaner.clean("这个功能—很有用"), "这个功能\u{FF0C}很有用")
    }

    func testSingleEmDashWithSpacesBetweenCJKBecomesComma() {
        XCTAssertEqual(TypographyCleaner.clean("这个功能 — 很有用"), "这个功能\u{FF0C}很有用")
    }

    func testDoubleEmDashKept() {
        XCTAssertEqual(TypographyCleaner.clean("真正的破折号——保留"), "真正的破折号——保留")
    }

    func testEmDashInEnglishKept() {
        let text = "an em dash — in English stays"
        XCTAssertEqual(TypographyCleaner.clean(text), text)
    }

    func testAsciiEllipsisAfterCJKBecomesChinese() {
        XCTAssertEqual(TypographyCleaner.clean("等等..."), "等等……")
    }

    // MARK: - Fullwidth punctuation spacing

    func testSpacesAroundFullwidthPunctuationRemoved() {
        XCTAssertEqual(TypographyCleaner.clean("你好, 世界 。好"), "你好\u{FF0C}世界。好")
    }

    // MARK: - Protected regions

    func testFencedCodeBlockUntouched() {
        let text = "前面3行\n```\nlet a=中文123\n```\n后面3行"
        XCTAssertEqual(TypographyCleaner.clean(text), "前面 3 行\n```\nlet a=中文123\n```\n后面 3 行")
    }

    func testInlineCodeContentUntouchedButSpacedAtBoundary() {
        XCTAssertEqual(TypographyCleaner.clean("使用`git status`命令"), "使用 `git status` 命令")
    }

    func testLinkTargetUntouched() {
        XCTAssertEqual(TypographyCleaner.clean("看[文档3](path/图3.png)吧"), "看[文档 3](path/图3.png)吧")
    }

    func testWikilinkUntouched() {
        XCTAssertEqual(TypographyCleaner.clean("参考[[笔记A1]]内容"), "参考[[笔记A1]]内容")
    }

    func testBareURLUntouched() {
        let text = "访问 https://example.com/中文path?q=1 查看"
        XCTAssertEqual(TypographyCleaner.clean(text), text)
    }

    func testInlineMathUntouched() {
        XCTAssertEqual(TypographyCleaner.clean("公式$a_1+b$成立"), "公式$a_1+b$成立")
    }

    func testDollarAmountsNotTreatedAsMath() {
        // "$100和$200" must not become a protected math span; the CJK inside
        // rejects the pairing and the text still gets pangu spacing.
        XCTAssertEqual(TypographyCleaner.clean("我有$100和$200的钱"), "我有$100 和$200 的钱")
    }

    func testMathMustNotStealInlineCodeBacktick() {
        let text = "单价$5 `inline $x$ 中文,好` 结束"
        XCTAssertEqual(TypographyCleaner.clean(text), text)
    }

    func testIndentedCodeBlockUntouched() {
        let text = "段落\n\n    print(\"中文,好\")\n\n结束"
        XCTAssertEqual(TypographyCleaner.clean(text), text)
    }

    func testFenceInsideBlockquoteProtected() {
        let text = "> ```\n> let a = 中文,好\n> ```"
        XCTAssertEqual(TypographyCleaner.clean(text), text)
    }

    func testCRLFDocumentStillCleaned() {
        let text = "---\r\ntitle: x\r\n---\r\n正文,好abc"
        XCTAssertEqual(TypographyCleaner.clean(text), "---\r\ntitle: x\r\n---\r\n正文\u{FF0C}好 abc")
    }

    func testHardLineBreakPreserved() {
        XCTAssertEqual(TypographyCleaner.clean("第一行,  \n第二行"), "第一行\u{FF0C}  \n第二行")
    }

    func testURLFollowedByCommaThenTextStillCleaned() {
        // The halfwidth comma glued to CJK ends the URL; text after it is cleaned.
        XCTAssertEqual(
            TypographyCleaner.clean("详见https://a.com,这段中文abc继续"),
            "详见https://a.com,这段中文 abc 继续")
    }

    func testPunctuationAfterInlineCodeConverted() {
        XCTAssertEqual(TypographyCleaner.clean("执行`git status`,然后继续"), "执行 `git status`\u{FF0C}然后继续")
    }

    func testFrontmatterUntouched() {
        let text = "---\ntitle: 标题123\n---\n正文123"
        XCTAssertEqual(TypographyCleaner.clean(text), "---\ntitle: 标题123\n---\n正文 123")
    }

    // MARK: - Blank lines

    func testBlankLineRunsCollapse() {
        XCTAssertEqual(TypographyCleaner.clean("一\n\n\n\n二"), "一\n\n二")
    }

    func testBlankLinesInsideFenceKept() {
        let text = "```\na\n\n\n\nb\n```"
        XCTAssertEqual(TypographyCleaner.clean(text), text)
    }

    func testTrailingNewlinePreserved() {
        XCTAssertEqual(TypographyCleaner.clean("正文abc\n"), "正文 abc\n")
    }

    // MARK: - Reference definitions

    func testReferenceLinkDefinitionUntouched() {
        let input = "[ref]: ./说明doc.md"
        XCTAssertEqual(TypographyCleaner.clean(input), input)
    }

    func testReferenceDefinitionCommaTargetUntouched() {
        let input = "[ref]: /a/中,文.md"
        XCTAssertEqual(TypographyCleaner.clean(input), input)
    }

    func testFootnoteDefinitionUntouched() {
        let input = "[^1]: 脚注target1说明"
        XCTAssertEqual(TypographyCleaner.clean(input), input)
    }

    func testReferenceUsageInProseStillCleaned() {
        XCTAssertEqual(TypographyCleaner.clean("见[说明][ref]和正文abc"), "见[说明][ref]和正文 abc")
    }

    // MARK: - Display math

    func testBlockMathUntouched() {
        let input = "$$\n\\text{中,文}\u{2014}x\n$$"
        XCTAssertEqual(TypographyCleaner.clean(input), input)
    }

    func testBlockMathClosingOnContentLine() {
        let input = "$$\na + b = c$$"
        XCTAssertEqual(TypographyCleaner.clean(input), input)
    }

    func testTextAfterBlockMathStillCleaned() {
        let input = "$$\nx=1\n$$\n正文abc"
        XCTAssertEqual(TypographyCleaner.clean(input), "$$\nx=1\n$$\n正文 abc")
    }

    func testSingleLineDollarDollarStillInlineProtected() {
        XCTAssertEqual(TypographyCleaner.clean("$$x,y$$后面正文abc"), "$$x,y$$后面正文 abc")
    }

    // MARK: - Idempotency

    func testCleaningTwiceIsStable() {
        let messy = "用AI写的文档,标点—很乱...使用`code`时看https://a.b/c第2次"
        let once = TypographyCleaner.clean(messy)
        XCTAssertEqual(TypographyCleaner.clean(once), once)
    }

    /// A space put inside a tag ended it there: `#2026复盘` lost its tag, as a
    /// number alone is none.
    func testATagStaysAsWritten() {
        for text in ["#AI笔记 今天", "#2026复盘 内容", "- #项目A计划/第2期", "看 #读书2024笔记\u{FF0C}很好"] {
            XCTAssertEqual(TypographyCleaner.clean(text), text)
        }
        XCTAssertEqual(TypographyCleaner.clean("代码#AI笔记"), "代码#AI 笔记", "no tag starts inside a word")
    }

    /// The caret kept its number, not its place, so every space added above
    /// moved it back by one.
    func testTheCaretStaysAfterTheSameWords() {
        let text = "使用Swift开发\n\n\n\n第3章共10节\n尾行"
        let cleaned = TypographyCleaner.clean(text)
        for word in ["开发", "第", "章共", "尾行"] {
            XCTAssertEqual(
                TypographyCleaner.caret((text as NSString).range(of: word).location + 1, in: text, cleaned: cleaned),
                (cleaned as NSString).range(of: word).location + 1, word)
        }
        XCTAssertEqual(
            TypographyCleaner.caret((text as NSString).range(of: "第").location, in: text, cleaned: cleaned),
            (cleaned as NSString).range(of: "第").location, "the start of a line under blank ones")
    }

    // MARK: - Format (Prettier)

    func testOverlappingHTMLTagsComeBackWhole() {
        for text in ["a <br></br> b", "x <img src=\"a\"></img> y", "<div>hi</div> <br> <u>x</u>"] {
            let (protected, placeholders) = HtmlManager.protectHTMLTags(in: text)
            XCTAssertEqual(HtmlManager.restoreHTMLTags(in: protected, with: placeholders), text)
        }
    }

    /// The length of every tag, those under the caret included, used to be
    /// added to the caret, counted in characters beside UTF-16 offsets.
    func testTheCaretIsMovedOnlyByTheTagsBeforeIt() {
        let text = "😀 one <br> two <img src=\"a-long-address.png\"> three"
        let (protected, placeholders) = HtmlManager.protectHTMLTags(in: text)
        for word in ["one", "two", "three"] {
            let caret = (text as NSString).range(of: word).location
            let inside = HtmlManager.cursorInProtected(caret, protected: protected, placeholders: placeholders)
            XCTAssertEqual(inside, (protected as NSString).range(of: word).location, word)
            XCTAssertEqual(HtmlManager.cursorInRestored(inside, formatted: protected, placeholders: placeholders), caret, word)
        }
    }

    func testHTMLAttributesReferenceLabelsAndTeXChineseSurviveCleanup() {
        let htmlImg = "见<img src=\"/i/截屏2026.png\" alt=\"图1\">和<span>使用Swift3</span>"
        XCTAssertEqual(
            TypographyCleaner.clean(htmlImg),
            "见<img src=\"/i/截屏2026.png\" alt=\"图1\">和<span>使用 Swift3</span>"
        )

        let formula = #"数值$2\text{千米3} + x_{温度1}$之后"#
        XCTAssertEqual(TypographyCleaner.clean(formula), formula)
        let refUsage = "参考[说明1][中文ref1]继续abc"
        XCTAssertEqual(TypographyCleaner.clean(refUsage), "参考[说明 1][中文ref1]继续 abc")

        let texChinese = "公式$v_{\\text{最大}} = 10, x > 0$成立,而付了$100和$200也对"
        XCTAssertEqual(
            TypographyCleaner.clean(texChinese),
            "公式$v_{\\text{最大}} = 10, x > 0$成立\u{FF0C}而付了$100 和$200 也对"
        )
    }

    func testPrettierProtectsTableWikilinkAndMathPipesAndSkipsCodeSpans() async throws {
        let input = """
            | Link | Math | Code |
            | --- | --- | --- |
            | [[Roadmap|2026 Plan]] | $|a| + |b|$ | `<br>` |
            """
        let output = try await MarkdownFormatWorker().format(content: input + "\n", cursor: 0)
        let restored = HtmlManager.restoreHTMLTags(in: output.formattedString, with: output.placeholders)
        XCTAssertTrue(restored.contains("[[Roadmap|2026 Plan]]"), restored)
        XCTAssertTrue(restored.contains("$|a| + |b|$"), restored)
        XCTAssertTrue(restored.contains("`<br>`"), restored)
        // Must remain a 3-column table (4 pipes per row outside escaped/inner spans)
        let headerLine = try XCTUnwrap(restored.components(separatedBy: "\n").first)
        XCTAssertEqual(headerLine.filter { $0 == "|" }.count, 4, restored)
    }

    func testFormatPreservesTheCellAfterCodeAndBetweenPrices() async throws {
        let original = """
            Kind | Cost | Value | Math
            ---- | ---- | ----- | ----
            `<br>` | $10 | $20 | [[Swift|语言]] $|x|$
            """
        let worker = MarkdownFormatWorker()
        let first = try await worker.format(content: original, cursor: 0)
        let text = HtmlManager.restoreHTMLTags(in: first.formattedString, with: first.placeholders)
        XCTAssertTrue(text.contains("[[Swift|语言]] $|x|$"), text)
        XCTAssertEqual(text.split(separator: "\n").last?.filter { $0 == "|" }.count, 8, text)
        let second = try await worker.format(content: text, cursor: 0)
        XCTAssertEqual(HtmlManager.restoreHTMLTags(in: second.formattedString, with: second.placeholders), text)
    }

    func testCleaningKeepsMultilineImageAttributes() {
        let image = "<img\n  alt=\"x > y\"\n  src=\"/i/截屏2026.png\">"
        XCTAssertEqual(TypographyCleaner.clean(image + "\n使用Mac"), image + "\n使用 Mac")
    }
}
