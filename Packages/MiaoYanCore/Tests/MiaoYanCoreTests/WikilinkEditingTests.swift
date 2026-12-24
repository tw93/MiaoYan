import MiaoYanCore
import XCTest

final class WikilinkEditingTests: XCTestCase {
    func testActiveQueryDetectsOpenBracketsAndPairedClosers() {
        let plain = "See [[Proj" as NSString
        let q1 = WikilinkEditing.activeQuery(in: plain, caret: plain.length)
        XCTAssertEqual(
            q1,
            WikilinkEditing.ActiveQuery(
                openLocation: 4, replaceRange: NSRange(location: 4, length: 6), query: "Proj"))

        let paired = "See [[Proj]] next" as NSString
        let q2 = WikilinkEditing.activeQuery(in: paired, caret: 10)
        XCTAssertEqual(
            q2,
            WikilinkEditing.ActiveQuery(
                openLocation: 4, replaceRange: NSRange(location: 4, length: 8), query: "Proj"))

        let edit = WikilinkEditing.completionEdit(for: "Project Plan", query: q2!)
        XCTAssertEqual(paired.replacingCharacters(in: edit.range, with: edit.replacement), "See [[Project Plan]] next")
        XCTAssertEqual(edit.selection, NSRange(location: 20, length: 0))
    }

    func testActiveQueryRejectsAliasCodeAndEscapes() {
        let afterPipe = "See [[Project|al" as NSString
        XCTAssertNil(WikilinkEditing.activeQuery(in: afterPipe, caret: afterPipe.length))

        let inlineCode = "Use `[[NotLink" as NSString
        XCTAssertNil(WikilinkEditing.activeQuery(in: inlineCode, caret: inlineCode.length))

        let fenced = "```\n[[InFence\n```" as NSString
        XCTAssertNil(WikilinkEditing.activeQuery(in: fenced, caret: 13))

        let escaped = #"Escaped \[[Literal"# as NSString
        XCTAssertNil(WikilinkEditing.activeQuery(in: escaped, caret: escaped.length))
    }

    func testRankCandidatesOrdersPrefixSubstringAndFuzzyWhileSkippingSelf() {
        let titles = ["Current Note", "Weekly Review", "MiaoYan Plan", "Plan Archive", "Design"]
        XCTAssertEqual(
            WikilinkEditing.rankCandidates(titles: titles, query: "", excluding: "Current Note", limit: 3),
            ["Weekly Review", "MiaoYan Plan", "Plan Archive"])
        XCTAssertEqual(
            WikilinkEditing.rankCandidates(titles: titles, query: "plan", excluding: "Current Note"),
            ["Plan Archive", "MiaoYan Plan"])
        XCTAssertEqual(
            WikilinkEditing.rankCandidates(titles: titles, query: "mp", excluding: "Current Note"),
            ["MiaoYan Plan"])
    }

    /// `[`, `]` and `|` cannot sit in a link target: completion offered
    /// "Plan [v2]" and wrote `[[Plan [v2]]]`, and a rename to it wrote the
    /// same into other notes. A heading after a new title holding `#` read as
    /// another note (`[[C# X#H]]` is "C").
    func testTitlesALinkCannotNameAreNeitherOfferedNorWritten() {
        XCTAssertEqual(WikilinkEditing.rankCandidates(titles: ["Plan [v2]", "A|B", "Plan"], query: "plan"), ["Plan"])
        XCTAssertNil(WikilinkEditing.rewriteRenamedTarget(in: "See [[Plan]].", from: "Plan", to: "Plan [v2]"))
        XCTAssertNil(WikilinkEditing.rewriteRenamedTarget(in: "See [[Plan]].", from: "Plan", to: "A|B"))
        XCTAssertEqual(
            WikilinkEditing.rewriteRenamedTarget(in: "[[C]] and [[C#Setup]]", from: "C", to: "C# X"),
            "[[C# X]] and [[C#Setup]]")
    }

    func testRewriteRenamedTargetPreservesAliasesCRLFAndSkipsCode() {
        let source =
            "Read [[Old Plan]], [[Old Plan#Milestones]], [[Old Plan#Milestones|Q4]] and [[Old Plan|roadmap]], keep `[[Old Plan]]`.\r\n"
            + "```\r\n[[Old Plan]]\r\n```\r\n"
            + "~~~\r\n- [ ] [[Old Plan]]\r\n~~~\r\n"
            + "Leave [[Other Note]] untouched.\r\n"
        let rewritten = WikilinkEditing.rewriteRenamedTarget(in: source, from: "Old Plan", to: "New Plan")
        XCTAssertEqual(
            rewritten,
            "Read [[New Plan]], [[New Plan#Milestones]], [[New Plan#Milestones|Q4]] and [[New Plan|roadmap]], keep `[[Old Plan]]`.\r\n"
                + "```\r\n[[Old Plan]]\r\n```\r\n"
                + "~~~\r\n- [ ] [[Old Plan]]\r\n~~~\r\n"
                + "Leave [[Other Note]] untouched.\r\n")
        XCTAssertNil(WikilinkEditing.rewriteRenamedTarget(in: source, from: "Missing", to: "New Plan"))

        // A link opens its note whatever the case (`Storage.getBy(title:)`),
        // so a rename rewrites it whatever the case too; `[[old plan]]` was
        // left pointing at a title that no longer existed.
        XCTAssertEqual(
            WikilinkEditing.rewriteRenamedTarget(in: "See [[old plan]] and [[OLD PLAN|it]].", from: "Old Plan", to: "New Plan"),
            "See [[New Plan]] and [[New Plan|it]].")
        XCTAssertEqual(
            WikilinkEditing.rewriteRenamedTarget(in: "See [[plan]] and [[PLAN]].", from: "Plan", to: "plan"),
            "See [[plan]] and [[plan]].", "a case-only rename settles every spelling on the new one")

        // The open editor applies the same edits in place: positions are the
        // whole text's, past CRLF lines and an image's attachment character.
        let editorText = "\u{FFFC}\r\nSee [[Old Plan|it]]\r\n```\r\n[[Old Plan]]\r\n```\r\n[[old plan#A]]"
        let edits = WikilinkEditing.renamedTargetEdits(in: editorText, from: "Old Plan", to: "New Plan")
        XCTAssertEqual(edits.map(\.replacement), ["New Plan|it", "New Plan#A"])
        let applied = NSMutableString(string: editorText)
        for edit in edits.reversed() { applied.replaceCharacters(in: edit.range, with: edit.replacement) }
        XCTAssertEqual(applied as String, WikilinkEditing.rewriteRenamedTarget(in: editorText, from: "Old Plan", to: "New Plan"))
        XCTAssertEqual(
            applied as String, "\u{FFFC}\r\nSee [[New Plan|it]]\r\n```\r\n[[Old Plan]]\r\n```\r\n[[New Plan#A]]")

        // A title holding `#` is the whole title when that note exists, as
        // opening the link tries the whole title first: renaming "C" left
        // "C# Notes" alone only by luck, and renaming "C# Notes" missed it.
        let sharp = "See [[C# Notes]] and [[C#Intro]]."
        let titles: Set<String> = ["c# notes", "c"]
        XCTAssertEqual(
            WikilinkEditing.rewriteRenamedTarget(in: sharp, from: "C", to: "D", titleExists: { titles.contains($0.lowercased()) }),
            "See [[C# Notes]] and [[D#Intro]].")
        XCTAssertEqual(
            WikilinkEditing.rewriteRenamedTarget(in: sharp, from: "C# Notes", to: "Swift Notes"),
            "See [[Swift Notes]] and [[C#Intro]].")

        // What the backlink index reads: links outside code, headings resolved.
        XCTAssertEqual(
            WikilinkEditing.linkedTitles(
                in: "[[Plan#Goals]] `[[Inline]]`\n```\n[[Fenced]]\n```\n[[C# Notes|c]] [[Other]]",
                titleExists: { titles.contains($0.lowercased()) }),
            ["Plan", "C# Notes", "Other"])

        let tildeTask = "~~~\n- [ ] inside tilde fence\n~~~" as NSString
        XCTAssertNil(TaskMarker.toggleEdit(at: 8, in: tildeTask))

        let indentedFence = "- item\n    ```\n    [[Target]]\n    ```\nSee [[Target|label]] and `[[CodeSpan]]` and [[Other#Sec]]."
        XCTAssertEqual(WikilinkEditing.linkedTitles(in: indentedFence), ["Target", "Other"])
        XCTAssertEqual(
            WikilinkEditing.flattenForExport(in: indentedFence),
            "- item\n    ```\n    [[Target]]\n    ```\nSee label and `[[CodeSpan]]` and Other.")
    }

    func testDoubleBracketsThatAreNoLinkAreLeftAlone() {
        let literal = [
            "See [[Old]](https://example.com/a).", "$$x[[Old]]$$", "Inline $x[[Old]]$ here.",
            "Para\n\n    [[Old]]\n    [[Old]]", "\t[[Old]]", "- item\n\n      [[Old]]",
        ]
        for text in literal {
            XCTAssertEqual(WikilinkEditing.linkedTitles(in: text), [], text)
            XCTAssertNil(WikilinkEditing.rewriteRenamedTarget(in: text, from: "Old", to: "New"), text)
            XCTAssertEqual(WikilinkEditing.flattenForExport(in: text), text)
        }
        let links = [
            "Costs $5 [[Old]] and $6", "$x [[Old]] y $z", "\\$x[[Old]]\\$", "- item\n\n    [[Old]]",
            "- a\n\n    - b\n\n        - [[Old]]", "Text\n    [[Old]]", "[[Old]]\u{FF08}note\u{FF09}",
        ]
        for text in links {
            XCTAssertEqual(WikilinkEditing.linkedTitles(in: text), ["Old"], text)
        }
    }

    /// Picking a note inside a link already closed wrote a second `]]` in
    /// front of the rest: `[[|label]]` became `[[Bar]]|label]]`.
    func testAcceptingInsideAClosedLinkReplacesOnlyItsTarget() throws {
        func accept(_ text: String) throws -> String {
            let caret = (text as NSString).range(of: "^").location
            let note = (text as NSString).replacingOccurrences(of: "^", with: "") as NSString
            let query = try XCTUnwrap(WikilinkEditing.activeQuery(in: note, caret: caret), text)
            let edit = WikilinkEditing.completionEdit(for: "Bar", query: query)
            let result = note.replacingCharacters(in: edit.range, with: edit.replacement) as NSString
            return result.replacingCharacters(in: edit.selection, with: "^")
        }
        XCTAssertEqual(try accept("a [[^|label]] b"), "a [[Bar|label]]^ b")
        XCTAssertEqual(try accept("a [[Pro^ Plan]] b"), "a [[Bar]]^ b")
        XCTAssertEqual(try accept("[[Fo^o#Part one|label]]\r\nnext"), "[[Bar#Part one|label]]^\r\nnext")
        XCTAssertEqual(try accept("| [[Fo^o\\|label]] |"), "| [[Bar\\|label]]^ |", "the bar as a table row writes it")
        XCTAssertEqual(try accept("[[Pro^]"), "[[Bar]]^")
        // Nothing closes this one: what follows it is not its own.
        XCTAssertEqual(try accept("[[Pro^ and [[Other]]"), "[[Bar]]^ and [[Other]]")
        XCTAssertEqual(try accept("[[Pro^ tail | x\n]]"), "[[Bar]]^ tail | x\n]]")
    }

    func testPreparedTitlesRankAsThePlainOnes() {
        let titles = [" Plan ", "Plan", "Current", "Überplan", "p l a n", "A|B", "", "current", "Weekly plan"]
        let ready = WikilinkEditing.Candidates(titles: titles)
        for query in ["", "plan", "uber", "current", "zzz"] {
            XCTAssertEqual(
                WikilinkEditing.rankCandidates(ready, query: query, excluding: "Current"),
                WikilinkEditing.rankCandidates(titles: titles, query: query, excluding: "Current"), query)
        }
        XCTAssertEqual(WikilinkEditing.rankCandidates(ready, query: "", excluding: "Current"), ["Plan", "Überplan", "p l a n", "current", "Weekly plan"])
        XCTAssertEqual(WikilinkEditing.rankCandidates(ready, query: "uber"), ["Überplan"])
    }
}
