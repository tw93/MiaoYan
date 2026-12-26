import Foundation
import XCTest

@testable import MiaoYanCore

final class NoteSearchIndexTests: XCTestCase {
    func testSQLiteFTS5SearchSyncRankingOperatorsAndShortCJK() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("MiaoYanFTS-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let index = NoteSearchIndex(databaseURL: dir.appendingPathComponent("search.sqlite"))
        XCTAssertTrue(index.isAvailable)

        let docs: [String: NoteSearchIndex.Document] = [
            "/lib/Work/Architecture.md": .init(
                path: "/lib/Work/Architecture.md", folder: "Work", title: "Architecture",
                body: "# Architecture\n\nFast native search engine with SQLite FTS5.\n- [ ] Ship v5 #work", mtime: 100, size: 80),
            "/lib/Personal/Journal.md": .init(
                path: "/lib/Personal/Journal.md", folder: "Personal", title: "Journal",
                body: "Today I read about architecture and draft ideas. 周报总结。\n#life", mtime: 200, size: 70),
            "/lib/Work/Draft Plan.md": .init(
                path: "/lib/Work/Draft Plan.md", folder: "Work", title: "Draft Plan",
                body: "This is a draft architecture note with old text.", mtime: 300, size: 50),
        ]

        var readCount = 0
        let stamps = docs.values.map { NoteSearchIndex.FileStamp(path: $0.path, mtime: $0.mtime, size: $0.size) }
        index.sync(stamps: stamps) { path in
            readCount += 1
            return docs[path]
        }
        XCTAssertEqual(readCount, 3)

        // Second sync with identical (mtime, size) must read 0 files.
        index.sync(stamps: stamps) { path in
            readCount += 1
            return docs[path]
        }
        XCTAssertEqual(readCount, 3)

        // Title match ranks above body match.
        let archHits = index.search(query: "architecture")
        XCTAssertEqual(archHits.first?.path, "/lib/Work/Architecture.md")
        XCTAssertEqual(archHits.count, 3)

        // Exact phrase + exclusion (`-draft`).
        let phraseNoDraft = index.search(query: "\"native search\" -draft")
        XCTAssertEqual(phraseNoDraft.map(\.path), ["/lib/Work/Architecture.md"])

        // `path:` and `title:` field filters.
        XCTAssertEqual(index.search(query: "path:work -draft").map(\.path), ["/lib/Work/Architecture.md"])
        XCTAssertEqual(index.search(query: "title:journal").map(\.path), ["/lib/Personal/Journal.md"])

        // `#tag` + `todo:` structured queries.
        XCTAssertEqual(index.search(query: "#work todo:").map(\.path), ["/lib/Work/Architecture.md"])

        // Short 1-2 char CJK query still finds Journal via fallback verification.
        XCTAssertEqual(index.search(query: "周报").map(\.path), ["/lib/Personal/Journal.md"])

        // Incremental deletion removes stale note.
        index.sync(stamps: stamps.filter { $0.path != "/lib/Work/Draft Plan.md" }) { docs[$0] }
        XCTAssertEqual(index.search(query: "architecture").count, 2)
    }

    func testSearchQueryTokenizerAndSnippetExtraction() {
        let parsed = NoteSearchQuery.parse(#""exact phrase" -draft title:"Q1 Plan" path:Work #eng todo:"#)
        XCTAssertEqual(parsed.textTerms, ["exact phrase"])
        XCTAssertEqual(parsed.excludedTerms, ["draft"])
        XCTAssertEqual(parsed.titleTerms, ["q1 plan"])
        XCTAssertEqual(parsed.pathTerms, ["work"])
        XCTAssertEqual(parsed.tags, ["eng"])
        XCTAssertTrue(parsed.requiresOpenTask)

        let md = "---\ntitle: Demo\n---\n\n# Heading\n\nSome intro text before the **target keyword** appears here in prose."
        let snippet = NotePreview.searchSnippet(in: md, query: "target keyword", maxLength: 60)
        XCTAssertNotNil(snippet)
        XCTAssertTrue(snippet?.contains("target keyword") == true, snippet ?? "")
        XCTAssertFalse(snippet?.contains("**") == true, snippet ?? "")
    }

    func testWikilinkPathDisambiguationHeadingRenameRelativeLinksAndMentions() {
        let split = WikilinkEditing.splitPathTarget("Work/Design")
        XCTAssertEqual(split.folderPath, "Work")
        XCTAssertEqual(split.title, "Design")

        let literalSlash = WikilinkEditing.splitPathTarget("S3 / R2") { $0 == "S3 / R2" }
        XCTAssertNil(literalSlash.folderPath)
        XCTAssertEqual(literalSlash.title, "S3 / R2")

        XCTAssertEqual(
            WikilinkEditing.flattenForExport(in: "See [[Work/Design]] and [[Work/Design|Spec]]."),
            "See Design and Spec."
        )

        let renamedHeading = WikilinkEditing.rewriteRenamedHeading(
            in: "Jump to [[Guide#Old Setup|Setup]] and `[[Guide#Old Setup]]`.",
            targetTitle: "Guide",
            from: "Old Setup",
            to: "Quick Start"
        )
        XCTAssertEqual(renamedHeading, "Jump to [[Guide#Quick Start|Setup]] and `[[Guide#Old Setup]]`.")

        let renamedRel = WikilinkEditing.rewriteRelativeMarkdownLink(
            in: "Read [Spec](../Work/Old%20Spec.md#intro) and `[Spec](../Work/Old%20Spec.md)`.",
            from: "../Work/Old Spec.md",
            to: "../Work/New Spec.md"
        )
        XCTAssertEqual(renamedRel, "Read [Spec](../Work/New%20Spec.md#intro) and `[Spec](../Work/Old%20Spec.md)`.")

        let body = "# Notes\n\nLine linking [[Work/Design]] here.\n\nPlain mention of Design in prose.\n`Design` in code."
        let snippets = WikilinkEditing.backlinkSnippets(in: body, targeting: "Design", folderPath: "Work")
        XCTAssertEqual(snippets.count, 1)
        XCTAssertEqual(snippets.first?.line, 3)

        let mentions = WikilinkEditing.unlinkedMentions(in: body, of: "Design")
        XCTAssertEqual(mentions.count, 1)
        XCTAssertEqual(mentions.first?.line, 5)
    }

    func testVersionChangesInlineChangedRangesForLatinAndCJK() {
        let older = "Hello world\n今天天气不错\n"
        let newer = "Hello Swift world\n今天天气非常好\n"
        let ranges = VersionChanges.inlineChangedRanges(older: older, newer: newer)
        let ns = newer as NSString
        let slices = ranges.map { ns.substring(with: $0) }
        XCTAssertTrue(slices.contains { $0.contains("Swift") }, "\(slices)")
        XCTAssertTrue(slices.contains { $0.contains("非常好") }, "\(slices)")
        XCTAssertFalse(slices.contains { $0.contains("Hello") }, "\(slices)")
        XCTAssertFalse(slices.contains { $0.contains("今天天气") }, "\(slices)")
    }
}
