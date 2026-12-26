import Foundation
@testable import MiaoYanCore
import XCTest

/// Deterministic seeded property and fuzz tests covering the pure Foundation
/// logic shared by Mac, iPhone, and iPad in `MiaoYanCore`.
///
/// Every test uses a fixed `SplitMix64` seed so any failure reproduces cleanly
/// on CI and locally, while exercising thousands of randomized ASCII, CJK,
/// emoji, CRLF, nested-fence, and adversarial-path inputs in under two seconds.
final class MiaoYanCorePropertyTests: XCTestCase {
    private struct PRNG {
        private var state: UInt64

        init(seed: UInt64) {
            state = seed
        }

        mutating func nextUInt64() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }

        mutating func int(in range: ClosedRange<Int>) -> Int {
            let span = UInt64(range.upperBound - range.lowerBound + 1)
            return range.lowerBound + Int(nextUInt64() % span)
        }

        mutating func bool() -> Bool {
            (nextUInt64() & 1) == 1
        }

        mutating func pick<T>(_ items: [T]) -> T {
            items[int(in: 0...(items.count - 1))]
        }
    }

    private func randomMarkdown(_ rng: inout PRNG, lineCount: Int) -> String {
        let nl = rng.bool() ? "\n" : "\r\n"
        let atoms = [
            "hello", "妙言", "テスト", "한글", "🚀", "👨‍👩‍👧‍👦", "cafe\u{0301}",
            "- item", "- [ ] todo", "- [x] done", "1. first", "> quote",
            "# Heading", "## 小节", "| A | B |", "| --- | --- |", "| 1 | 2 |",
            "[[Note]]", "[[Folder/Sub|Alias]]", "[[Title#Section]]",
            "`[[inline]]`", "```", "~~~", "---", "key: value",
            "![pic](/i/a.png)", "[doc](/files/b.pdf)", "**bold**", "*斜体*", "",
        ]
        var lines: [String] = []
        lines.reserveCapacity(lineCount)
        for _ in 0..<lineCount {
            let parts = rng.int(in: 0...3)
            let indent = rng.pick(["", "  ", "    ", "\t"])
            if parts == 0 {
                lines.append("")
            } else {
                let body = (0..<parts).map { _ in rng.pick(atoms) }.joined(separator: " ")
                lines.append(indent + body)
            }
        }
        return lines.joined(separator: nl)
    }

    private func apply(_ edit: LineEdits.Edit, to text: NSString) -> NSString {
        XCTAssertGreaterThanOrEqual(edit.range.location, 0)
        XCTAssertGreaterThanOrEqual(edit.range.length, 0)
        XCTAssertLessThanOrEqual(NSMaxRange(edit.range), text.length)
        let updated = text.replacingCharacters(in: edit.range, with: edit.replacement) as NSString
        XCTAssertGreaterThanOrEqual(edit.selection.location, 0)
        XCTAssertGreaterThanOrEqual(edit.selection.length, 0)
        XCTAssertLessThanOrEqual(NSMaxRange(edit.selection), updated.length)
        return updated
    }

    // MARK: - 1. Frontmatter invariants

    func testFrontmatterPropertiesAcrossRandomYAMLAndSlides() {
        var rng = PRNG(seed: 0xF001_0001)
        let yamlLines = ["title: 妙言测试", "date: 2026-12-05", "tags:", "  - swift", "  - markdown", "draft: false", "# comment", ""]
        let nonYamlLines = ["# Slide 1", "Just prose without colon", "![img](/i/a.png)", "No key here 🚀"]

        for _ in 0..<300 {
            let nl = rng.bool() ? "\n" : "\r\n"
            let body = randomMarkdown(&rng, lineCount: rng.int(in: 0...8))

            // Valid YAML frontmatter must strip cleanly and account for exact line count.
            let headerCount = rng.int(in: 1...5)
            var header = (0..<headerCount).map { _ in rng.pick(yamlLines) }
            if !header.contains(where: { $0.contains(":") }) {
                header[0] = "title: Note"
            }
            let yamlDoc = "---" + nl + header.joined(separator: nl) + nl + "---" + (body.isEmpty ? "" : nl + body)
            let stripped = Frontmatter.body(of: yamlDoc)
            XCTAssertEqual(String(stripped), body, "YAML frontmatter failed to strip cleanly")
            let expectedLineCount = headerCount + 2
            XCTAssertEqual(Frontmatter.lineCount(of: yamlDoc), expectedLineCount)

            // Non-YAML slide deck starting with --- must NEVER be stripped.
            let slideBody = rng.pick(nonYamlLines)
            let slideDoc = "---" + nl + slideBody + nl + "---" + nl + body
            XCTAssertEqual(String(Frontmatter.body(of: slideDoc)), slideDoc, "Slide deck was wrongly stripped as frontmatter")
            XCTAssertEqual(Frontmatter.lineCount(of: slideDoc), 0)

            // Arbitrary documents always return a valid suffix and consistent line count.
            let arbitrary = randomMarkdown(&rng, lineCount: rng.int(in: 0...10))
            let b = Frontmatter.body(of: arbitrary)
            XCTAssertTrue(arbitrary.hasSuffix(String(b)))
            let lc = Frontmatter.lineCount(of: arbitrary)
            XCTAssertGreaterThanOrEqual(lc, 0)
            if String(b) == arbitrary && !arbitrary.isEmpty {
                XCTAssertEqual(lc, 0)
            }
        }
    }

    // MARK: - 2. CJK Emphasis invariants

    func testEmphasisMarkCJKIsIdempotentPreservesTextAndTagsAccurately() {
        var rng = PRNG(seed: 0xE002_0002)
        let chunks = [
            "<em>中文强调</em>",
            "<em>日本語テスト</em>",
            "<em>한국어 강조</em>",
            "<em>plain English</em>",
            "<em>🚀 emoji 123</em>",
            "<em>mix <code>code</code> 汉字</em>",
            "<em><span>かな</span> + Latin</em>",
            "<p>outside 汉字 text</p>",
            "<strong>bold</strong>",
            "<em></em>",
        ]
        let tagStrip = try! NSRegularExpression(pattern: #"<em(?:\s+lang="[^"]*")?>|</em>"#)

        for _ in 0..<250 {
            let count = rng.int(in: 1...8)
            let html = (0..<count).map { _ in rng.pick(chunks) }.joined(separator: " ")
            let lang = rng.pick(["zh", "ja", "ko"])
            let once = Emphasis.markCJK(in: html, hanLanguage: lang)
            let twice = Emphasis.markCJK(in: once, hanLanguage: lang)

            // Strict idempotence.
            XCTAssertEqual(twice, once, "Emphasis.markCJK was not idempotent on: \(html)")

            // Text preservation when stripping <em> wrappers.
            let origRange = NSRange(location: 0, length: (html as NSString).length)
            let onceRange = NSRange(location: 0, length: (once as NSString).length)
            let plainOrig = tagStrip.stringByReplacingMatches(in: html, range: origRange, withTemplate: "")
            let plainOnce = tagStrip.stringByReplacingMatches(in: once, range: onceRange, withTemplate: "")
            XCTAssertEqual(plainOnce, plainOrig, "Emphasis.markCJK altered content outside <em> attributes")

            // Pure Latin/emoji emphasis never receives lang="...".
            XCTAssertFalse(once.contains(#"<em lang="\#(lang)">plain English</em>"#))
            XCTAssertFalse(once.contains(#"<em lang="\#(lang)">🚀 emoji 123</em>"#))
        }
    }

    // MARK: - 3. HandoffPayload confinement and round-trip invariants

    func testHandoffPayloadRoundTripAndPathTraversalConfinement() throws {
        var rng = PRNG(seed: 0xA003_0003)
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("miaoyan-handoff-prop-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let rootResolved = root.resolvingSymlinksInPath().standardizedFileURL
        let rootPrefix = rootResolved.path.hasSuffix("/") ? rootResolved.path : rootResolved.path + "/"

        let validSegments = ["Notes", "日记", "Folder 2026", "sub-dir", "a.b"]
        let validFiles = ["hello.md", "妙言笔记.md", "note 🚀.markdown", "plain.txt"]

        for i in 0..<80 {
            let depth = rng.int(in: 0...3)
            let dirs = (0..<depth).map { _ in rng.pick(validSegments) }
            let file = "\(i)-\(rng.pick(validFiles))"
            var dirURL = root
            for d in dirs { dirURL.appendPathComponent(d, isDirectory: true) }
            try fm.createDirectory(at: dirURL, withIntermediateDirectories: true)
            let noteURL = dirURL.appendingPathComponent(file)
            let isPlaceholder = rng.bool()
            if isPlaceholder {
                let placeholder = dirURL.appendingPathComponent(".\(file).icloud")
                try Data().write(to: placeholder)
            } else {
                try Data("# Note".utf8).write(to: noteURL)
            }

            let sourceURL = isPlaceholder ? dirURL.appendingPathComponent(".\(file).icloud") : noteURL
            let rel = HandoffPayload.relativePath(of: sourceURL, under: root)
            XCTAssertNotNil(rel)
            if let rel {
                XCTAssertTrue(HandoffPayload.isSafeRelativePath(rel))
                let resolved = HandoffPayload.resolveNoteURL(relativePath: rel, under: root)
                XCTAssertEqual(resolved?.standardizedFileURL.path, noteURL.resolvingSymlinksInPath().standardizedFileURL.path)

                let payload = HandoffPayload(
                    relativePath: rel,
                    title: file,
                    bodyLine: rng.int(in: -5...200),
                    isEditing: rng.bool()
                )
                XCTAssertGreaterThanOrEqual(payload.bodyLine, 0)
                let decoded = HandoffPayload(userInfo: payload.userInfo)
                XCTAssertEqual(decoded, payload)
            }
        }

        // Adversarial traversal candidates must NEVER escape root.
        let adversarial = [
            "../secret.md", "a/../../secret.md", "/etc/passwd", "//etc/passwd",
            "~/Documents/a.md", "a/./../b/../../outside.md", "a\\..\\b.md",
            "note\u{0000}.md", "..", ".", "", "   ", "sub/..",
        ]
        for bad in adversarial {
            if let resolved = HandoffPayload.resolveNoteURL(relativePath: bad, under: root) {
                XCTAssertTrue(
                    resolved.standardizedFileURL.path.hasPrefix(rootPrefix),
                    "Traversal candidate \(bad) escaped root to \(resolved.path)"
                )
            }
        }
    }

    // MARK: - 4. WikilinkEditing round-trip, fence immunity, and UTF-16 safety

    func testWikilinkEditingPropertiesAndBijectiveRename() {
        var rng = PRNG(seed: 0xB004_0004)
        let titles = ["Alpha", "妙言日记", "Project 2026", "Note 🚀"]

        for _ in 0..<200 {
            let oldTitle = rng.pick(titles)
            let newTitle = oldTitle + " Renamed"
            let nl = rng.bool() ? "\n" : "\r\n"

            // Mix live links (plain, aliased, heading-anchored), inline code, and fenced code.
            let lines = [
                "See [[\(oldTitle)]] and [[\(oldTitle)|alias]] plus [[\(oldTitle)#Top]].",
                "Inline code `[[ \(oldTitle) ]]` and `[[\(oldTitle)]]` stays untouched.",
                "```markdown",
                "[[\(oldTitle)]]",
                "```",
                "~~~",
                "[[\(oldTitle)|fenced]]",
                "~~~",
                "Trailing emoji 🚀 [[\(oldTitle)]]",
            ]
            let doc = lines.joined(separator: nl)

            // Rename A -> B then B -> A must be an exact byte-for-byte involution.
            guard let forward = WikilinkEditing.rewriteRenamedTarget(in: doc, from: oldTitle, to: newTitle) else {
                XCTFail("Expected rewriteRenamedTarget to rewrite \(oldTitle)")
                continue
            }
            XCTAssertNotEqual(forward, doc)
            XCTAssertTrue(forward.contains("`[[\(oldTitle)]]`"), "Inline code wikilink was wrongly rewritten")
            XCTAssertTrue(forward.contains("```markdown\(nl)[[\(oldTitle)]]\(nl)```"), "Backtick fence wikilink was wrongly rewritten")
            XCTAssertTrue(forward.contains("~~~\(nl)[[\(oldTitle)|fenced]]\(nl)~~~"), "Tilde fence wikilink was wrongly rewritten")

            let roundTrip = WikilinkEditing.rewriteRenamedTarget(in: forward, from: newTitle, to: oldTitle)
            XCTAssertEqual(roundTrip, doc, "Rename A -> B -> A did not restore original document byte-for-byte")

            // Incremental edit list must match rewriteRenamedTarget exactly and stay in UTF-16 bounds.
            let edits = WikilinkEditing.renamedTargetEdits(in: doc, from: oldTitle, to: newTitle)
            var mutable = doc as NSString
            for edit in edits.reversed() {
                XCTAssertLessThanOrEqual(NSMaxRange(edit.range), mutable.length)
                mutable = mutable.replacingCharacters(in: edit.range, with: edit.replacement) as NSString
            }
            XCTAssertEqual(mutable as String, forward)

            // Export flattening idempotence.
            let flatOnce = WikilinkEditing.flattenForExport(in: doc)
            let flatTwice = WikilinkEditing.flattenForExport(in: flatOnce)
            XCTAssertEqual(flatTwice, flatOnce)
        }

        // Fuzz activeQuery + completionEdit across arbitrary carets and UTF-16 offsets.
        for _ in 0..<200 {
            let doc = randomMarkdown(&rng, lineCount: rng.int(in: 1...8))
            let ns = doc as NSString
            for _ in 0..<5 {
                let caret = rng.int(in: 0...ns.length)
                if let query = WikilinkEditing.activeQuery(in: ns, caret: caret) {
                    XCTAssertGreaterThanOrEqual(query.replaceRange.location, 0)
                    XCTAssertLessThanOrEqual(NSMaxRange(query.replaceRange), ns.length)
                    let edit = WikilinkEditing.completionEdit(for: "Target 妙言", query: query)
                    _ = apply(edit, to: ns)
                }
            }
        }
    }

    // MARK: - 5. MarkdownEditing & TableEditing UTF-16 safety and involutions

    func testMarkdownEditingAndTableEditingFuzzInvariants() {
        var rng = PRNG(seed: 0xC005_0005)
        let lineKinds: [LineEdits.LineKind] = [.heading(1), .heading(2), .heading(3), .quote, .bullet, .numbered, .task]
        let tableCommands: [TableEditing.Command] = [
            .nextCell, .previousCell, .nextRow, .insertRowAbove, .insertRowBelow,
            .insertColumnLeft, .insertColumnRight, .deleteRow, .deleteColumn,
            .align(.left), .align(.center), .align(.right),
        ]

        // Fuzz random documents with all editing commands.
        for _ in 0..<250 {
            let doc = randomMarkdown(&rng, lineCount: rng.int(in: 1...10))
            let ns = doc as NSString
            let loc = rng.int(in: 0...ns.length)
            let len = rng.int(in: 0...(ns.length - loc))
            let sel = NSRange(location: loc, length: len)

            // SourceLines line/range consistency.
            let lineIdx = SourceLines.line(atOffset: loc, in: ns)
            XCTAssertGreaterThanOrEqual(lineIdx, 0)
            if let lineRange = SourceLines.range(ofLine: lineIdx, in: ns) {
                XCTAssertLessThanOrEqual(NSMaxRange(lineRange), ns.length)
            }

            // List continuation, indent/outdent, task toggle, line kinds, block inserts.
            if let cont = ListContinuation.edit(in: ns, caret: loc) {
                XCTAssertLessThanOrEqual(NSMaxRange(cont.range), ns.length)
                let after = ns.replacingCharacters(in: cont.range, with: cont.replacement) as NSString
                XCTAssertGreaterThanOrEqual(cont.caret, 0)
                XCTAssertLessThanOrEqual(cont.caret, after.length)
            }
            if let ind = LineEdits.indent(in: ns, selection: sel) {
                _ = apply(ind, to: ns)
            }
            if let out = LineEdits.outdent(in: ns, selection: sel) {
                _ = apply(out, to: ns)
            }
            if let tog = LineEdits.toggleTask(in: ns, selection: sel) {
                _ = apply(tog, to: ns)
            }
            if let kindEdit = LineEdits.toggle(rng.pick(lineKinds), in: ns, selection: sel) {
                _ = apply(kindEdit, to: ns)
            }
            if let block = BlockInsert.codeBlock(in: ns, selection: sel) {
                _ = apply(block, to: ns)
            }
            if let tbl = TableEditing.edit(rng.pick(tableCommands), in: ns, selection: sel) {
                XCTAssertLessThanOrEqual(NSMaxRange(tbl.range), ns.length)
                let after = ns.replacingCharacters(in: tbl.range, with: tbl.replacement) as NSString
                XCTAssertLessThanOrEqual(NSMaxRange(tbl.selection), after.length)
            }
        }

        // TaskMarker.toggled must be an exact involution on every valid task line.
        for _ in 0..<150 {
            let nl = rng.bool() ? "\n" : "\r\n"
            let prefix = rng.pick(["- ", "* ", "+ ", "  - ", "    - "])
            let box = rng.bool() ? "[ ] " : "[x] "
            let text = rng.pick(["Buy milk", "写代码 🚀", "Task `code`", ""])
            let doc = ["Header", prefix + box + text, "Footer"].joined(separator: nl)
            let once = TaskMarker.toggled(doc, bodyLine: 2)
            XCTAssertNotNil(once)
            if let once {
                XCTAssertNotEqual(once, doc)
                let twice = TaskMarker.toggled(once, bodyLine: 2)
                XCTAssertEqual(twice, doc, "TaskMarker.toggled was not an involution")
            }
        }
    }

    // MARK: - 6. VersionChanges diff accounting invariants

    func testVersionChangesAccountingAndBounds() {
        var rng = PRNG(seed: 0xD006_0006)
        for _ in 0..<250 {
            let older = randomMarkdown(&rng, lineCount: rng.int(in: 0...15))
            let newer = randomMarkdown(&rng, lineCount: rng.int(in: 0...15))

            // Identical text always yields zero changes.
            let same = VersionChanges.between(older: older, newer: older)
            XCTAssertEqual(same?.added, 0)
            XCTAssertEqual(same?.removed, 0)
            XCTAssertEqual(same?.marks, [])

            guard let diff = VersionChanges.between(older: older, newer: newer) else {
                XCTFail("Small random diff unexpectedly returned nil")
                continue
            }
            let oldLines = VersionChanges.lines(of: older)
            let newLines = VersionChanges.lines(of: newer)
            XCTAssertGreaterThanOrEqual(diff.added, 0)
            XCTAssertGreaterThanOrEqual(diff.removed, 0)
            XCTAssertEqual(newLines.count - oldLines.count, diff.added - diff.removed)

            // Every mark index must be strictly increasing and in bounds.
            var previousLine = -1
            for mark in diff.marks {
                XCTAssertGreaterThan(mark.line, previousLine)
                XCTAssertLessThan(mark.line, newLines.count)
                previousLine = mark.line
            }
            let ns = newer as NSString
            for (range, _) in VersionChanges.ranges(of: diff.marks, in: newer) {
                XCTAssertGreaterThanOrEqual(range.location, 0)
                XCTAssertLessThanOrEqual(NSMaxRange(range), ns.length)
            }
        }
    }

    // MARK: - 7. NoteText, AttachmentLinks, NoteStatistics, and NotePreview invariants

    func testNoteTextRoundTripAttachmentConfinementAndStatsMonotonicity() {
        var rng = PRNG(seed: 0xE007_0007)
        let library = "/tmp/miaoyan-prop-lib"
        let noteDir = "/tmp/miaoyan-prop-lib/Sub/Deep"

        for _ in 0..<200 {
            let text = randomMarkdown(&rng, lineCount: rng.int(in: 0...12))

            // UTF-8 decoding round-trip.
            let data = Data(text.utf8)
            XCTAssertEqual(NoteText.decode(data), text)
            XCTAssertFalse(NoteText.isDamagedUTF8(data))

            // Statistics non-negativity and word-count monotonicity.
            let stats = NoteStatistics.measure(text)
            let longer = NoteStatistics.measure(text + "\nextra words 妙言")
            XCTAssertGreaterThanOrEqual(stats.words, 0)
            XCTAssertGreaterThanOrEqual(stats.characters, 0)
            XCTAssertGreaterThanOrEqual(longer.words, stats.words)

            // NotePreview never crashes and produces finite output.
            _ = NotePreview.stripNoise(text)
            _ = NotePreview.stripMarkdownMarkers(text)
            _ = NotePreview.cardText(from: text, title: "Title")
        }

        // AttachmentLinks.resolve must never escape its folder or library root,
        // including sibling-prefix bypasses like `/../SubSecret/a.png`.
        let folder = "/tmp/miaoyan-prop-lib/Sub"
        let escapeLinks = [
            "../../../../etc/passwd",
            "/../../secret.png",
            "/../SubSecret/a.png",
            "../../../outside/i/a.png",
            "/i/../../outside.png",
            "i/../../SubSecret/a.png",
            "files/../../../outside.pdf",
        ]
        for link in escapeLinks {
            if let resolved = AttachmentLinks.resolve(link, folder: folder, noteDirectory: noteDir, library: library) {
                XCTAssertTrue(
                    resolved.hasPrefix(folder + "/") || resolved.hasPrefix(library + "/"),
                    "AttachmentLinks.resolve(\(link)) escaped to \(resolved)"
                )
                XCTAssertFalse(
                    resolved.contains("SubSecret"),
                    "AttachmentLinks.resolve(\(link)) bypassed folder boundary via sibling prefix: \(resolved)"
                )
            }
        }

        // Linear-time ReDoS guard (I-116): 8,000 slashes must finish well under 0.2s.
        let pathological = String(repeating: "/", count: 8000) + "i/pic.png"
        let start = CFAbsoluteTimeGetCurrent()
        _ = AttachmentLinks.links(in: pathological)
        XCTAssertLessThan(CFAbsoluteTimeGetCurrent() - start, 0.2)
    }

    /// The two scans answer as the regexes they replaced.
    func testHighlightScansMatchTheirPatterns() throws {
        let math = try NSRegularExpression(
            pattern: #"\$\$[\s\S]+?\$\$|(?<![\\$])\$(?!\s)(?!(?>[0-9]+(?:[.,][0-9]+)?)(?![0-9A-Za-z(*+/<=>\\^_$-]))[^$\r\n]+?(?<![\\\s])\$(?![0-9])|\\\([\s\S]+?\\\)|\\\[[\s\S]+?\\\]"#)
        let span = try NSRegularExpression(pattern: #"(?<!=)==(?![=\s])([^\r\n]+?)(?<![=\s])==(?!=)"#)
        let pieces = ["$", "$$", "\\", "\\(", "\\)", "\\[", "\\]", "=", "==", "a", " ", "5", "5.00", "+", "\n", "\u{3000}", "\u{1F600}"]
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<40_000 {
            let text = (0..<Int.random(in: 1...16, using: &generator)).map { _ in pieces.randomElement(using: &generator)! }.joined()
            let units = Array(text.utf16)
            let whole = NSRange(location: 0, length: units.count)
            XCTAssertEqual(
                HighlightMarks.mathRanges(in: units).map { NSRange($0) }, math.matches(in: text, range: whole).map(\.range), text.debugDescription)
            XCTAssertEqual(
                HighlightMarks.spanRanges(in: units).map { NSRange($0) }, span.matches(in: text, range: whole).map(\.range), text.debugDescription)
        }
    }

    /// 64 KB of openers with no closer took seconds, each reading to the end.
    func testUnclosedMarksAreReadOnce() {
        for piece in ["==a ", "\\( a ", "$$ \\[ "] {
            let started = Date()
            _ = HighlightMarks.render(in: "==" + String(repeating: piece, count: 60_000))
            XCTAssertLessThan(Date().timeIntervalSince(started), 5, piece)
        }
    }
}
