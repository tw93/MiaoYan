import XCTest

@testable import MiaoYanCore

final class NoteMetadataIndexTests: XCTestCase {
    func testExtractsFrontmatterAndInlineTagsWhileSkippingHeadingsCodeURLsAndHexColors() {
        let md = """
            ---
            title: Architecture
            tags: [roadmap/2026, SwiftUI]
            ---
            # Heading Not A Tag

            Working on #work/miaoyan and #周报 with #coffee.
            Skip hex #FDFCF9 and #1C5D33 and #333 and issue #524.
            Skip inline `#notatag` and [docs](https://miaoyan.app/#anchor) and https://example.com/#frag.

            ```swift
            // #codecomment
            let hex = "#abcdef"
            ```
            """
        let tags = NoteMetadataIndex.extractTags(from: md)
        XCTAssertEqual(tags, ["roadmap/2026", "SwiftUI", "work/miaoyan", "周报", "coffee"])
        XCTAssertTrue(NoteMetadataIndex.hasTag("roadmap", in: md))
        XCTAssertTrue(NoteMetadataIndex.hasTag("work", in: md))
        XCTAssertTrue(NoteMetadataIndex.hasTag("work/miaoyan", in: md))
        XCTAssertTrue(NoteMetadataIndex.hasTag("#周报", in: md))
        XCTAssertFalse(NoteMetadataIndex.hasTag("FDFCF9", in: md))
        XCTAssertFalse(NoteMetadataIndex.hasTag("notatag", in: md))
    }

    func testExtractsYAMLListTagsAndRanksTopTags() {
        let first = "---\ntags:\n  - Design\n  - iOS\n---\nBody"
        let second = "Notes for #ios and #mac"
        XCTAssertEqual(NoteMetadataIndex.extractTags(from: first), ["Design", "iOS"])
        let top = NoteMetadataIndex.topTags(in: [first, second], limit: 5)
        XCTAssertEqual(top.first?.lowercased(), "ios")
        XCTAssertEqual(top.count, 3)
    }

    func testExtractsOpenTasksOutsideCodeFencesAndFindsFirstMatchPositions() {
        let md = """
            ---
            title: Sprint
            ---
            Intro line
            - [x] finished item
            - [ ] ship search highlight
            ```
            - [ ] fenced literal
            ```
            """
        let tasks = NoteMetadataIndex.extractOpenTasks(from: md)
        XCTAssertEqual(tasks.count, 1)
        XCTAssertEqual(tasks.first?.bodyLine, 3)
        XCTAssertEqual(tasks.first?.text, "ship search highlight")
        XCTAssertEqual(NoteMetadataIndex.firstOpenTaskSnippet(in: md), "- [ ] ship search highlight")

        XCTAssertEqual(NoteMetadataIndex.firstMatchBodyLine(for: "todo:", in: md), 3)
        XCTAssertEqual(NoteMetadataIndex.firstMatchBodyLine(for: "search", in: md), 3)
        XCTAssertNil(NoteMetadataIndex.firstPresentHighlightTerm(for: "todo:", in: md))
        XCTAssertEqual(NoteMetadataIndex.firstPresentHighlightTerm(for: "todo: highlight", in: md), "highlight")
    }

    /// The term to find is matched as list search matches, ignoring accents,
    /// and given as the note writes it; a term the note lacks opened Find on
    /// a word that was not there.
    func testTheHighlightTermIsOneTheNoteHolds() {
        let md = "Notes from the Café on Tuesday"
        XCTAssertEqual(NoteMetadataIndex.firstPresentHighlightTerm(for: "cafe", in: md), "Café")
        XCTAssertEqual(NoteMetadataIndex.firstPresentHighlightTerm(for: "missing cafe", in: md), "Café")
        XCTAssertNil(NoteMetadataIndex.firstPresentHighlightTerm(for: "absent", in: md))
    }

    func testStructuredSearchMatchesTagsAndOpenTodos() {
        let candidates = [
            NoteSearchCandidate(index: 0, title: "todo list", url: URL(fileURLWithPath: "/a"), loadedText: "- [x] all done #work"),
            NoteSearchCandidate(index: 1, title: "notes", url: URL(fileURLWithPath: "/b"), loadedText: "- [ ] buy milk #home"),
            NoteSearchCandidate(index: 2, title: "plan", url: URL(fileURLWithPath: "/c"), loadedText: "- [ ] ship v4 #work/q4"),
        ]

        let openTodos = NoteContentMatcher.match(candidates, terms: ["todo:"], limit: 50, isCancelled: { false })
        XCTAssertEqual(openTodos.map(\.index), [1, 2])

        let workTag = NoteContentMatcher.match(candidates, terms: ["#work"], limit: 50, isCancelled: { false })
        XCTAssertEqual(workTag.map(\.index), [0, 2])

        let workOpenTodos = NoteContentMatcher.match(
            candidates, terms: ["#work", "todo:", "ship"], limit: 50, isCancelled: { false })
        XCTAssertEqual(workOpenTodos.map(\.index), [2])
        XCTAssertEqual(workOpenTodos.first?.priority, 4)
    }

    func testHexColorQueriesMatchPlainBodyTextRegardlessOfCase() {
        let candidates = [
            NoteSearchCandidate(index: 0, title: "palette", url: URL(fileURLWithPath: "/a"), loadedText: "Background is #FFFFFF and accent #1C5D33."),
            NoteSearchCandidate(index: 1, title: "architecture", url: URL(fileURLWithPath: "/b"), loadedText: "Pattern notes #facade"),
        ]

        XCTAssertEqual(
            NoteContentMatcher.match(candidates, terms: ["#FFFFFF"], limit: 50, isCancelled: { false }).map(\.index),
            [0])
        XCTAssertEqual(
            NoteContentMatcher.match(candidates, terms: ["#ffffff"], limit: 50, isCancelled: { false }).map(\.index),
            [0])
        XCTAssertEqual(
            NoteContentMatcher.match(candidates, terms: ["#1C5D33"], limit: 50, isCancelled: { false }).map(\.index),
            [0])
        XCTAssertEqual(
            NoteContentMatcher.match(candidates, terms: ["#facade"], limit: 50, isCancelled: { false }).map(\.index),
            [1])
    }

    func testHeadingMatchRangeSkipsEarlierProseAndFencedCode() {
        let markdown = """
            ---
            title: Guide
            ---
            See Overview below before reading.

            ```markdown
            ## Overview
            ```

            ## Overview

            Body text.
            """
        let ns = markdown as NSString
        let range = NoteMetadataIndex.headingMatchRange(for: "Overview", in: markdown)
        XCTAssertNotNil(range)
        if let range {
            let lineRange = ns.lineRange(for: range)
            XCTAssertEqual(ns.substring(with: lineRange).trimmingCharacters(in: .whitespacesAndNewlines), "## Overview")
        }
        XCTAssertEqual(NoteMetadataIndex.headingMatchBodyLine(for: "overview", in: markdown), 7)
    }

    func testHexColorsAndListIndentedFencesBehaveSymmetrically() {
        let noteBody = """
            Theme colours: #FAFAFA and #abcdef, tags #DAD and #Facade.
            - List item:
                ```
                #inside-list-fence
                - [ ] fenced todo
                ## Fenced Heading
                ```
            """
        XCTAssertEqual(NoteMetadataIndex.extractTags(from: noteBody), ["DAD", "Facade"])
        XCTAssertFalse(NoteMetadataIndex.hasOpenTask(in: noteBody))
        XCTAssertNil(NoteMetadataIndex.headingMatchRange(for: "Fenced Heading", in: noteBody))

        let candidates = [
            NoteSearchCandidate(
                index: 0, title: "palette", url: URL(fileURLWithPath: "/tmp/palette.md"), loadedText: noteBody)
        ]
        XCTAssertEqual(
            NoteContentMatcher.match(candidates, terms: ["#fafafa"], limit: 10, isCancelled: { false }).map(\.index),
            [0])
        XCTAssertEqual(
            NoteContentMatcher.match(candidates, terms: ["#ABCDEF"], limit: 10, isCancelled: { false }).map(\.index),
            [0])
        XCTAssertEqual(
            NoteContentMatcher.match(candidates, terms: ["#dad"], limit: 10, isCancelled: { false }).map(\.index),
            [0])
        XCTAssertEqual(
            NoteContentMatcher.match(candidates, terms: ["#facade"], limit: 10, isCancelled: { false }).map(\.index),
            [0])
    }
}
