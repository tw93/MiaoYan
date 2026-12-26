import Foundation
import MiaoYanCore
import XCTest

final class InlineMarksTests: XCTestCase {
    func testPricesLeaveProseAloneBesideAnInlineFormula() {
        for source in ["$5 and *words* for $6. Then $x*y*z$.", "付$5，公式$x*y*z$", "付$5.50，公式$x*y*z$"] {
            let units = Array(source.utf16)
            let math = HighlightMarks.mathRanges(in: units)
            XCTAssertEqual(math.map { String(decoding: units[$0], as: UTF16.self) }, ["$x*y*z$"])
        }
    }

    /// Runs `mark` on a text whose selection is written `[` to `]`, or whose
    /// caret is `|`, and gives the result back written the same way.
    private func toggle(_ mark: InlineMark, _ marked: String) -> String? {
        let ns = marked as NSString
        let caret = ns.range(of: "‸")
        let text: NSString
        let selection: NSRange
        if caret.location != NSNotFound {
            text = ns.replacingCharacters(in: caret, with: "") as NSString
            selection = NSRange(location: caret.location, length: 0)
        } else {
            let open = ns.range(of: "⟦")
            let close = ns.range(of: "⟧")
            text = ns.replacingOccurrences(of: "⟦", with: "").replacingOccurrences(of: "⟧", with: "") as NSString
            selection = NSRange(location: open.location, length: close.location - open.location - 1)
        }
        guard let edit = InlineMarks.toggle(mark, in: text, selection: selection) else { return nil }
        return show(text.replacingCharacters(in: edit.range, with: edit.replacement) as NSString, edit.selection)
    }

    private func show(_ text: NSString, _ selection: NSRange) -> String {
        if selection.length == 0 { return text.replacingCharacters(in: selection, with: "‸") }
        let closed = text.replacingCharacters(in: NSRange(location: NSMaxRange(selection), length: 0), with: "⟧") as NSString
        return closed.replacingCharacters(in: NSRange(location: selection.location, length: 0), with: "⟦")
    }

    private struct Case {
        let mark: InlineMark
        let from: String
        let to: String?

        init(_ mark: InlineMark, _ from: String, _ to: String?) {
            self.mark = mark
            self.from = from
            self.to = to
        }
    }

    private func check(_ cases: [Case], line: UInt = #line) {
        for item in cases {
            XCTAssertEqual(toggle(item.mark, item.from), item.to, "\(item.mark) on \(item.from)", line: line)
        }
    }

    func testEveryMarkGoesOnAndComesOffWithTheWordsStillSelected() {
        check([
            Case(.bold, "a ⟦word⟧ b", "a **⟦word⟧** b"), Case(.bold, "a **⟦word⟧** b", "a ⟦word⟧ b"),
            Case(.italic, "a ⟦word⟧ b", "a *⟦word⟧* b"), Case(.italic, "a *⟦word⟧* b", "a ⟦word⟧ b"),
            Case(.underline, "a ⟦word⟧ b", "a <u>⟦word⟧</u> b"), Case(.underline, "a <u>⟦word⟧</u> b", "a ⟦word⟧ b"),
            Case(.strikethrough, "a ⟦word⟧ b", "a ~~⟦word⟧~~ b"), Case(.strikethrough, "a ~~⟦word⟧~~ b", "a ⟦word⟧ b"),
            Case(.code, "a ⟦word⟧ b", "a `⟦word⟧` b"), Case(.code, "a `⟦word⟧` b", "a ⟦word⟧ b"),
            Case(.bold, "__⟦word⟧__", "⟦word⟧"), Case(.italic, "_⟦word⟧_", "⟦word⟧"),
            // The marks selected with the word.
            Case(.bold, "a ⟦**word**⟧ b", "a ⟦word⟧ b"), Case(.code, "⟦`word`⟧", "⟦word⟧"),
            Case(.bold, "**⟦word**⟧", "⟦word⟧"),
        ])
    }

    /// `*` and `**` are the same character, so bold must not read `*a*` as
    /// its own and italic must not take one star of two.
    func testBoldAndItalicAreToldApart() {
        check([
            Case(.italic, "**⟦word⟧**", "***⟦word⟧***"), Case(.bold, "*⟦word⟧*", "***⟦word⟧***"),
            Case(.bold, "***⟦word⟧***", "*⟦word⟧*"), Case(.italic, "***⟦word⟧***", "**⟦word⟧**"),
            Case(.bold, "⟦***word***⟧", "⟦*word*⟧"), Case(.italic, "⟦***word***⟧", "⟦**word**⟧"),
            Case(.italic, "**a *⟦b⟧* c**", "**a ⟦b⟧ c**"), Case(.bold, "2 * ⟦3⟧ * 4", "2 * **⟦3⟧** * 4"),
        ])
    }

    func testACaretTakesTheMarkOffItsWordOrGetsAnEmptyPair() {
        check([
            Case(.bold, "a **wo‸rd** b", "a wo‸rd b"), Case(.bold, "**two wor‸ds**", "two wor‸ds"),
            Case(.bold, "**word‸**", "word‸"), Case(.italic, "***wo‸rd***", "**wo‸rd**"), Case(.code, "`x‸`", "x‸"),
            Case(.bold, "a ‸", "a **‸**"), Case(.bold, "a **‸**", "a ‸"),
            Case(.italic, "**‸**", "***‸***"), Case(.italic, "***‸***", "**‸**"), Case(.bold, "***‸***", "*‸*"),
            Case(.underline, "‸", "<u>‸</u>"), Case(.underline, "<u>‸</u>", "‸"), Case(.strikethrough, "~~‸~~", "‸"), Case(.code, "`‸`", "‸"),
        ])
    }

    func testPartOfAMarkedPhraseLosesTheMarkAlone() {
        check([
            Case(.bold, "**one ⟦two⟧ three**", "**one** ⟦two⟧ **three**"), Case(.bold, "**⟦one⟧ two**", "⟦one⟧ **two**"),
            Case(.bold, "**one ⟦two⟧**", "**one** ⟦two⟧"), Case(.bold, "**\u{4F60}⟦\u{597D}⟧\u{4E16}**", "**\u{4F60}**⟦\u{597D}⟧**\u{4E16}**"),
            // Another phrase inside is not cut in two.
            Case(.bold, "**one *two ⟦three⟧* four**", "**one** *two ⟦three⟧* **four**"),
            Case(.bold, "__one ⟦two⟧ three__", "one ⟦two⟧ three"),
        ])
    }

    func testAPartlyMarkedSelectionIsMarkedAsOne() {
        check([
            Case(.bold, "⟦**one** two⟧", "**⟦one two⟧**"), Case(.bold, "**one ⟦two** three⟧", "**one ⟦two three⟧**"),
            Case(.bold, "**one**⟦two⟧", "**one⟦two⟧**"), Case(.bold, "⟦**one** **two**⟧", "⟦one two⟧"),
            // Marks nest: a phrase the selection cuts into is marked on both sides of the cut.
            Case(.strikethrough, "**one ⟦two** three⟧", "**one ~~⟦two~~** ~~three⟧~~"),
        ])
    }

    func testMarksGoAroundInlineCodeNotIntoIt() {
        check([
            Case(.bold, "`⟦word⟧`", "**`⟦word⟧`**"), Case(.bold, "**`⟦word⟧`**", "`⟦word⟧`"),
            Case(.italic, "`a*b` ⟦c⟧ `d*e`", "`a*b` *⟦c⟧* `d*e`"), Case(.code, "⟦a`b⟧", "``⟦a`b⟧``"), Case(.code, "``⟦a`b⟧``", "⟦a`b⟧"),
            // Selected with its marks, a word still gets the code inside them.
            Case(.code, "⟦***word***⟧", "⟦***`word`***⟧"), Case(.code, "⟦one\n**two**⟧", "`⟦one`\n**`two`**⟧"),
        ])
    }

    /// A mark does not reach across lines, and one put before `- ` ends the list.
    func testEveryLineIsMarkedPastItsMarker() {
        check([
            Case(.bold, "⟦- one\n- two⟧", "- **⟦one**\n- **two⟧**"), Case(.bold, "- **⟦one**\n- **two⟧**", "- ⟦one\n- two⟧"),
            Case(.bold, "⟦# Title\n\n> quote\n1. [ ] task⟧", "# **⟦Title**\n\n> **quote**\n1. [ ] **task⟧**"),
            Case(.italic, "⟦* one⟧", "* *⟦one⟧*"), Case(.bold, "⟦**one**\ntwo⟧", "⟦**one**\n**two⟧**"),
            Case(.bold, "⟦one\r\ntwo\r\n⟧", "**⟦one**\r\n**two⟧**\r\n"),
            Case(.bold, "⟦one\n```\ncode\n```\ntwo⟧", "**⟦one**\n```\ncode\n```\n**two⟧**"),
            Case(.bold, "⟦| a | b |\n| --- | --- |\n| c |  |⟧", "| **⟦a** | **b** |\n| --- | --- |\n| **c⟧** |  |"),
        ])
    }

    func testSpacesStayOutsideAndNothingToMarkIsNil() {
        check([
            Case(.bold, "a⟦ word ⟧b", "a **⟦word⟧** b"), Case(.bold, "a⟦  ⟧b", nil), Case(.bold, "⟦---⟧", nil),
            Case(.bold, "⟦\u{4F60}\u{597D}⟧\u{FF0C}\u{4E16}\u{754C}", "**⟦\u{4F60}\u{597D}⟧**\u{FF0C}\u{4E16}\u{754C}"),
            Case(.bold, "⟦\u{1F600}⟧", "**⟦\u{1F600}⟧**"), Case(.italic, "snake_⟦case⟧_name", "snake_*⟦case⟧*_name"),
            // Read as marked although its punctuation keeps cmark from it.
            Case(.bold, "**⟦(\u{4F60})⟧**\u{597D}", "⟦(\u{4F60})⟧\u{597D}"),
        ])
    }

    /// Any marks in any order over plain words come off again to the text
    /// that was there, and on any text the edit stays inside it, keeps every
    /// letter and selects something real.
    func testMarksComeOffAgainAndNoTextIsLost() {
        var state: UInt64 = 42
        func below(_ n: Int) -> Int {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return Int((z ^ (z >> 31)) % UInt64(n))
        }
        let plain = ["word", "two words", "\u{4E2D}\u{6587}", " ", "\n", "- ", "\u{1F600}", "a_b", "\r\n", "# ", "> "]
        let odd = plain + ["*", "**", "***", "~~", "`", "``", "_", "<u>", "</u>", "\\", "|", "```\n", "$$\n", "**bold**", "*em*", "`c`"]
        for run in 0..<6000 {
            let isPlain = run % 2 == 0
            let text = (0..<(1 + below(9))).map { _ in (isPlain ? plain : odd)[below(isPlain ? plain.count : odd.count)] }.joined() as NSString
            var range = NSRange(location: below(text.length + 1), length: 0)
            range.length = below(text.length - range.location + 1)
            range = text.rangeOfComposedCharacterSequences(for: range)
            var current = text
            var selection = range
            func apply(_ mark: InlineMark) -> Bool {
                guard let edit = InlineMarks.toggle(mark, in: current, selection: selection) else { return false }
                current = current.replacingCharacters(in: edit.range, with: edit.replacement) as NSString
                selection = edit.selection
                XCTAssertLessThanOrEqual(NSMaxRange(selection), current.length, "\(text) \(range)")
                return true
            }
            func letters(_ string: NSString) -> String {
                (string as String).filter { !"*_~`<>/u".contains($0) }
            }
            let marks = InlineMark.allCases.filter { _ in below(2) == 0 }.sorted { _, _ in below(2) == 0 }
            var applied: [InlineMark] = []
            for mark in marks where apply(mark) { applied.append(mark) }
            if NSMaxRange(selection) > current.length { return }
            XCTAssertEqual(letters(current), letters(text), "\((text as String).debugDescription) \(range) \(marks)")
            guard isPlain else { continue }
            // Pairs with nothing in them come off from the inside out.
            let order = selection.length == 0 ? applied.reversed() : applied.shuffled(by: below)
            for mark in order { _ = apply(mark) }
            XCTAssertEqual((current as String).debugDescription, (text as String).debugDescription, "\(range) \(applied) \(order)")
        }
    }
}

extension Array {
    fileprivate func shuffled(by below: (Int) -> Int) -> [Element] {
        var rest = self
        var result: [Element] = []
        while !rest.isEmpty { result.append(rest.remove(at: below(rest.count))) }
        return result
    }
}
