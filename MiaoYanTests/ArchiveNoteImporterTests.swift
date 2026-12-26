import Compression
import Foundation
import XCTest

@testable import MiaoYan

final class ArchiveNoteImporterTests: XCTestCase {

    // MARK: - Helpers to build real STORE and DEFLATE ZIP archives in memory

    private func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                crc = (crc & 1) != 0 ? (0xEDB8_8320 ^ (crc >> 1)) : (crc >> 1)
            }
        }
        return crc ^ 0xFFFF_FFFF
    }

    private func deflateRaw(_ data: Data) -> Data {
        guard !data.isEmpty else { return Data() }
        let dstCap = max(data.count * 2, 1024)
        let dst = UnsafeMutablePointer<UInt8>.allocate(capacity: dstCap)
        defer { dst.deallocate() }
        let encodedSize = data.withUnsafeBytes { srcRaw -> Int in
            guard let srcPtr = srcRaw.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return compression_encode_buffer(dst, dstCap, srcPtr, data.count, nil, COMPRESSION_ZLIB)
        }
        XCTAssertGreaterThan(encodedSize, 0)
        return Data(bytes: dst, count: encodedSize)
    }

    private struct ZipFixtureEntry {
        let path: String
        let data: Data
        let deflate: Bool
        /// The name's bytes as an older tool wrote them, without the UTF-8 flag.
        var legacyName: Data?
    }

    private func makeZip(entries: [ZipFixtureEntry]) -> Data {
        var localParts = Data()
        var centralParts = Data()
        var offset: UInt32 = 0

        func appendU16(_ buf: inout Data, _ value: UInt16) {
            var le = value.littleEndian
            buf.append(Data(bytes: &le, count: 2))
        }
        func appendU32(_ buf: inout Data, _ value: UInt32) {
            var le = value.littleEndian
            buf.append(Data(bytes: &le, count: 4))
        }

        for entry in entries {
            let nameData = entry.legacyName ?? Data(entry.path.utf8)
            let flags: UInt16 = entry.legacyName == nil ? 0x0800 : 0
            let method: UInt16 = entry.deflate ? 8 : 0
            let payload = entry.deflate ? deflateRaw(entry.data) : entry.data
            let checksum = crc32(entry.data)

            var local = Data()
            appendU32(&local, 0x0403_4B50)
            appendU16(&local, 20)
            appendU16(&local, flags)
            appendU16(&local, method)
            appendU16(&local, 0)
            appendU16(&local, 0)
            appendU32(&local, checksum)
            appendU32(&local, UInt32(payload.count))
            appendU32(&local, UInt32(entry.data.count))
            appendU16(&local, UInt16(nameData.count))
            appendU16(&local, 0)
            local.append(nameData)
            local.append(payload)

            var central = Data()
            appendU32(&central, 0x0201_4B50)
            appendU16(&central, 20)
            appendU16(&central, 20)
            appendU16(&central, flags)
            appendU16(&central, method)
            appendU16(&central, 0)
            appendU16(&central, 0)
            appendU32(&central, checksum)
            appendU32(&central, UInt32(payload.count))
            appendU32(&central, UInt32(entry.data.count))
            appendU16(&central, UInt16(nameData.count))
            appendU16(&central, 0)
            appendU16(&central, 0)
            appendU16(&central, 0)
            appendU16(&central, 0)
            appendU32(&central, 0)
            appendU32(&central, offset)
            central.append(nameData)

            localParts.append(local)
            centralParts.append(central)
            offset += UInt32(local.count)
        }

        var eocd = Data()
        appendU32(&eocd, 0x0605_4B50)
        appendU16(&eocd, 0)
        appendU16(&eocd, 0)
        appendU16(&eocd, UInt16(entries.count))
        appendU16(&eocd, UInt16(entries.count))
        appendU32(&eocd, UInt32(centralParts.count))
        appendU32(&eocd, offset)
        appendU16(&eocd, 0)

        var archive = Data()
        archive.append(localParts)
        archive.append(centralParts)
        archive.append(eocd)
        return archive
    }

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MiaoYanArchiveTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    private func importZip(_ entries: [(String, String)], named name: String = "Vault.zip") throws -> ArchiveImportResult {
        try importZip(makeZip(entries: entries.map { ZipFixtureEntry(path: $0.0, data: Data($0.1.utf8), deflate: false) }), named: name)
    }

    private func importZip(_ zip: Data, named name: String = "Vault.zip") throws -> ArchiveImportResult {
        let workDir = try makeTempDir()
        let library = workDir.appendingPathComponent("Library", isDirectory: true)
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        let zipURL = workDir.appendingPathComponent(name)
        try zip.write(to: zipURL)
        return try ArchiveNoteImporter.importArchive(at: zipURL, into: library)
    }

    private func text(_ path: String, in result: ArchiveImportResult) throws -> String {
        try String(contentsOf: result.destinationFolder.appendingPathComponent(path), encoding: .utf8)
    }

    // MARK: - Notion Double-ZIP Import

    func testNotionDoubleZipStripsUUIDsRewritesLinksMovesAssetsAndConvertsFrontmatter() throws {
        let workDir = try makeTempDir()
        let destLibrary = workDir.appendingPathComponent("Library", isDirectory: true)
        try FileManager.default.createDirectory(at: destLibrary, withIntermediateDirectories: true)

        let uuidPlan = "a1b2c3d4e5f678901234567890abcdef"
        let uuidDup1 = "11111111111111111111111111111111"
        let uuidDup2 = "22222222222222222222222222222222"
        let uuidDir = "00112233445566778899aabbccddeeff"

        let planMD = """
            # Weekly Plan

            Status: In Progress
            Tags: Work, Planning

            <aside>
            💡 Keep notes as plain Markdown.
            </aside>

            <aside>
            ⚠️ Watch database exports.
            </aside>

            Links: [First](Notes%20\(uuidDup1).md) and [Second](Notes%20\(uuidDup2).md).
            Image: ![Arch](Weekly%20Plan%20\(uuidPlan)/arch%20diagram.png)
            Doc: [Spec](Weekly%20Plan%20\(uuidPlan)/Q1%20Spec.pdf)

            ```html
            <aside>Leave code fences untouched</aside>
            ```
            """

        let innerZip = makeZip(entries: [
            ZipFixtureEntry(path: "Work \(uuidDir)/Weekly Plan \(uuidPlan).md", data: Data(planMD.utf8), deflate: true),
            ZipFixtureEntry(path: "Work \(uuidDir)/Notes \(uuidDup1).md", data: Data("# Notes A\n".utf8), deflate: true),
            ZipFixtureEntry(path: "Work \(uuidDir)/Notes \(uuidDup2).md", data: Data("# Notes B\n".utf8), deflate: true),
            ZipFixtureEntry(
                path: "Work \(uuidDir)/Weekly Plan \(uuidPlan)/arch diagram.png",
                data: Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]),
                deflate: false
            ),
            ZipFixtureEntry(
                path: "Work \(uuidDir)/Weekly Plan \(uuidPlan)/Q1 Spec.pdf",
                data: Data("%PDF-1.4\n".utf8),
                deflate: true
            ),
            ZipFixtureEntry(
                path: "Work \(uuidDir)/Tasks \(uuidDir).csv",
                data: Data("Name,Status\nShip,Done\n".utf8),
                deflate: true
            ),
            ZipFixtureEntry(path: "__MACOSX/._junk.md", data: Data("junk".utf8), deflate: false),
        ])

        let outerZip = makeZip(entries: [
            ZipFixtureEntry(path: "ExportPart-1.zip", data: innerZip, deflate: false)
        ])
        let zipURL = workDir.appendingPathComponent("Export-98765432-abcd.zip")
        try outerZip.write(to: zipURL)

        let result = try ArchiveNoteImporter.importArchive(at: zipURL, into: destLibrary)
        XCTAssertEqual(result.source, .notion)
        XCTAssertEqual(result.destinationFolder.lastPathComponent, "Work")
        XCTAssertEqual(result.noteCount, 4)
        XCTAssertEqual(result.imageCount, 1)
        XCTAssertEqual(result.attachmentCount, 1)
        XCTAssertEqual(result.csvCount, 1)

        let generatedTable = result.destinationFolder.appendingPathComponent("Tasks.md")
        let tableText = try String(contentsOf: generatedTable, encoding: .utf8)
        XCTAssertTrue(tableText.contains("| Name | Status |\n| --- | --- |\n| Ship | Done |"), tableText)

        let importedPlan = result.destinationFolder.appendingPathComponent("Weekly Plan.md")
        let planText = try String(contentsOf: importedPlan, encoding: .utf8)
        XCTAssertTrue(planText.hasPrefix("---\nStatus: In Progress\ntags: [Work, Planning]\n---"), planText)
        XCTAssertTrue(planText.contains("> [!TIP]\n> Keep notes as plain Markdown."), planText)
        XCTAssertTrue(planText.contains("> [!WARNING]\n> Watch database exports."), planText)
        // Duplicate filenames deduplicate to Notes and Notes 2, and UUID-matched links stay exact.
        XCTAssertTrue(planText.contains("[[Notes|First]]"), planText)
        XCTAssertTrue(planText.contains("[[Notes 2|Second]]"), planText)
        XCTAssertTrue(planText.contains("![Arch](/i/arch-diagram.png)"), planText)
        XCTAssertTrue(planText.contains("[Spec](/files/Q1-Spec.pdf)"), planText)
        XCTAssertTrue(planText.contains("<aside>Leave code fences untouched</aside>"), planText)

        XCTAssertTrue(FileManager.default.fileExists(atPath: result.destinationFolder.appendingPathComponent("i/arch-diagram.png").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.destinationFolder.appendingPathComponent("files/Q1-Spec.pdf").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.destinationFolder.appendingPathComponent("Tasks.csv").path))
    }

    // MARK: - Roam Research Export

    func testRoamZipConvertsTasksDatesHighlightsAndProtectsInlineCode() throws {
        let workDir = try makeTempDir()
        let destLibrary = workDir.appendingPathComponent("Library", isDirectory: true)
        try FileManager.default.createDirectory(at: destLibrary, withIntermediateDirectories: true)

        let roamNote = """
            - {{[[TODO]]}} Review [[January 2nd, 2026]] #[[Product Plan]]
                - {{[[DONE]]}} Highlight ^^local-first Markdown^^
                - Author:: [[Tw93]]
                - Ref ((AbCd12345)) and ![](https://firebasestorage.googleapis.com/v0/b/roam/img.png)
            - Inline code stays raw: `{{[[TODO]]}} ^^raw^^`
            """

        let zipData = makeZip(entries: [
            ZipFixtureEntry(path: "January 5th, 2026.md", data: Data(roamNote.utf8), deflate: true)
        ])
        let zipURL = workDir.appendingPathComponent("Roam-Export-1734000000.zip")
        try zipData.write(to: zipURL)

        let result = try ArchiveNoteImporter.importArchive(at: zipURL, into: destLibrary)
        XCTAssertEqual(result.source, .roam)
        XCTAssertEqual(result.destinationFolder.lastPathComponent, "Roam Import")
        XCTAssertEqual(result.noteCount, 1)
        XCTAssertEqual(result.blockRefWarnings, 1)
        XCTAssertEqual(result.remoteImageWarnings, 1)

        let dailyURL = result.destinationFolder.appendingPathComponent("2026-01-05.md")
        let text = try String(contentsOf: dailyURL, encoding: .utf8)
        XCTAssertTrue(text.contains("- [ ] Review [[2026-01-02]] [[Product Plan]]"), text)
        XCTAssertTrue(text.contains("- [x] Highlight ==local-first Markdown=="), text)
        XCTAssertTrue(text.contains("**Author:** [[Tw93]]"), text)
        XCTAssertTrue(text.contains("`{{[[TODO]]}} ^^raw^^`"), text)
    }

    // MARK: - Logseq & Obsidian Cleanup

    func testLogseqAndObsidianSyntaxCleanup() {
        let input = """
            - TODO Ship release
              id:: 65f0a1b2-3c4d-5e6f-7a8b-9c0d1e2f3a4b
              collapsed:: true
            - DONE Verify [[Project Plan#^blk123|plan]] and ![[Screen Shot.png|600]]
            """
        let cleaned = ArchiveNoteImporter.cleanMarkdown(input, source: .logseq, flattenBullets: false)
        XCTAssertFalse(cleaned.text.contains("id::"))
        XCTAssertFalse(cleaned.text.contains("collapsed::"))
        XCTAssertTrue(cleaned.text.contains("- [ ] Ship release"), cleaned.text)
        XCTAssertTrue(cleaned.text.contains("[[Project Plan|plan]]"), cleaned.text)
        XCTAssertTrue(cleaned.text.contains("![Screen Shot.png](/i/Screen-Shot.png)"), cleaned.text)
    }

    // MARK: - Content stays as written

    func testAPlainZipKeepsItsTextAsWritten() throws {
        let note = """
            # Plain\u{20}\u{20}
            first line\u{20}\u{20}
            second line



            ```python
            a = 1\u{20}\u{20}



            b = 2
            ```

                indented\u{20}\u{20}



                code

            Inline `a  ` stays.
            - TODO keep this word
            Note:: not an attribute
            heading:: not a property
            """
        let result = try importZip([("Plain.md", note)])
        XCTAssertEqual(result.source, .generic)
        XCTAssertEqual(try text("Plain.md", in: result), note)
    }

    func testCalloutsKeepLineBreaksAndNestedLists() {
        let cleaned = ArchiveNoteImporter.cleanMarkdown("<aside>\n  one  \n  two\n  - a\n      - b\n</aside>", source: .notion)
        XCTAssertEqual(cleaned.text, "> [!NOTE]\n> one  \n> two\n> - a\n>     - b")
    }

    func testCodeInsideAnOutlinerBulletIsLeftAlone() {
        let input = """
            - Top
            \t- ```md
            \t  - TODO raw


            \t  id:: raw
            \t  ```
            \t- TODO real
            """
        let cleaned = ArchiveNoteImporter.cleanMarkdown(input, source: .logseq, flattenBullets: true)
        XCTAssertEqual(cleaned.text, "Top\n- ```md\n  - TODO raw\n\n\n  id:: raw\n  ```\n- [ ] real")
    }

    func testAnOpeningSentenceIsNotTakenForNotionProperties() throws {
        let id = "a1b2c3d4e5f678901234567890abcdef"
        let sentence = "# Page\n\nSummary: text\n\nBody\n"
        let row = "# Row\n\nSummary: text\n\nBody\n"
        let result = try importZip([
            ("Page \(id).md", sentence),
            ("Tasks \(id).csv", "\u{FEFF}Name,Summary\nRow,text\n"),
            ("Tasks/Row \(id).md", row),
        ])
        XCTAssertEqual(result.source, .notion)
        XCTAssertEqual(try text("Page.md", in: result), sentence)
        XCTAssertEqual(try text("Tasks/Row.md", in: result), "---\nSummary: text\n---\n\n# Row\n\nBody\n")
    }

    // MARK: - Links to renamed files

    /// Every local target in `note` has to name a file that exists.
    private func assertLinksResolve(_ path: String, in result: ArchiveImportResult, count: Int, line: UInt = #line) throws {
        let note = try text(path, in: result)
        let folder = result.destinationFolder.appendingPathComponent(path).deletingLastPathComponent()
        let regex = try NSRegularExpression(pattern: #"(?:\]\(|src="|\]: )([^) "\n#]+)"#)
        let targets = regex.matches(in: note, range: NSRange(note.startIndex..., in: note))
            .compactMap { Range($0.range(at: 1), in: note).map { String(note[$0]) } }
        XCTAssertEqual(targets.count, count, note, line: line)
        for target in targets {
            let file = folder.appendingPathComponent(target.removingPercentEncoding ?? target).path
            XCTAssertTrue(FileManager.default.fileExists(atPath: file), "\(target) in \(note)", line: line)
        }
    }

    func testLinksFollowFilesWhoseNamesWereCleaned() throws {
        let shot = "Screenshot 2026-12-01 at 10.11.12\u{202F}PM (1).png"
        let encoded = try XCTUnwrap(shot.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed))
        let unescaped = "shot\u{202F}2.png"
        let note = """
            ![](../assets/\(encoded))
            ![a](<../assets/\(shot)> "Title")
            ![b](../assets/\(unescaped))
            [![c](../assets/\(encoded))](../assets/a%3Ab.pdf#page=2)
            [`code`](../assets/a%3Ab.pdf)
            <img src="../assets/\(encoded)" width="200">
            [ref]: ../assets/a%3Ab.pdf
            ![same](../assets/same%20name.png)
            ![[\(shot)|300]]
            `![](../assets/\(encoded))`
            """
        let result = try importZip([
            ("Vault/notes/n.md", note),
            ("Vault/assets/\(shot)", "x"),
            ("Vault/assets/\(unescaped)", "x"),
            ("Vault/assets/a:b.pdf", "x"),
            ("Vault/assets/same name.png", "x"),
        ])
        XCTAssertEqual(result.source, .generic)
        let cleaned = try text("notes/n.md", in: result)
        XCTAssertTrue(cleaned.contains("![same](../assets/same%20name.png)"), cleaned)
        XCTAssertTrue(cleaned.contains("a%20b.pdf#page=2)"), cleaned)
        XCTAssertTrue(cleaned.contains(" \"Title\")"), cleaned)
        XCTAssertTrue(cleaned.hasSuffix("`![](../assets/\(encoded))`"), cleaned)
        let withoutCode = cleaned.replacingOccurrences(of: "`![](../assets/\(encoded))`", with: "")
        try withoutCode.write(to: result.destinationFolder.appendingPathComponent("notes/n.md"), atomically: true, encoding: .utf8)
        try assertLinksResolve("notes/n.md", in: result, count: 10)
    }

    func testLogseqAssetLinksFollowTheirFiles() throws {
        let result = try importZip([
            ("pages/n.md", "- One\n  id:: 65f0a1b2\n- ![x](../assets/pic\u{202F}1.png)\n"),
            ("assets/pic\u{202F}1.png", "x"),
        ])
        XCTAssertEqual(result.source, .logseq)
        try assertLinksResolve("pages/n.md", in: result, count: 1)
    }

    // MARK: - Names

    func testNamesWithoutTheUTF8FlagReadAsChinese() throws {
        let gb18030 = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        let body = Data("# x\n".utf8)
        let zip = makeZip(entries: [
            ZipFixtureEntry(path: "", data: body, deflate: false, legacyName: "学习笔记.md".data(using: gb18030)),
            ZipFixtureEntry(path: "", data: body, deflate: false, legacyName: "café.md".data(using: .isoLatin1)),
            ZipFixtureEntry(path: "", data: body, deflate: false, legacyName: Data("周报.md".utf8)),
        ])
        let names = try importZip(zip).importedNoteURLs.map(\.lastPathComponent)
        XCTAssertEqual(Set(names), ["学习笔记.md", "café.md", "周报.md"])
    }

    func testNamesAMacVolumeTakesAsOneAreKeptApart() throws {
        let result = try importZip([
            ("Caf\u{E9}.md", "composed"), ("Cafe\u{301}.md", "decomposed"),
            ("Log.md", "upper"), ("log.md", "lower"),
            ("\u{3C3}.md", "sigma"), ("\u{3C2}.md", "final sigma"),
            ("A.png", "big"), ("a.png", "small"),
            ("Links.md", "![](a.png)"),
        ])
        XCTAssertEqual(result.noteCount, 7)
        let bodies = try result.importedNoteURLs.map { try String(contentsOf: $0, encoding: .utf8) }
        XCTAssertEqual(
            Set(bodies), ["composed", "decomposed", "upper", "lower", "sigma", "final sigma", "![](a%202.png)"])
        XCTAssertEqual(try text("a 2.png", in: result), "small")
    }

    // MARK: - Damaged and oversized archives

    private func littleEndian(_ value: UInt64, bytes: Int) -> Data {
        Data((0..<bytes).map { UInt8(truncatingIfNeeded: value >> (8 * UInt64($0))) })
    }

    func testZip64NumbersOutOfRangeAreAnInvalidArchive() throws {
        func assertInvalid(_ zip: Data, _ label: String) {
            var budget = ArchiveNoteImporter.UnpackBudget()
            XCTAssertThrowsError(try ArchiveNoteImporter.readZipEntries(from: zip, budget: &budget), label) { error in
                guard case ArchiveImportError.invalidArchive = error else { return XCTFail("\(label): \(error)") }
            }
        }
        let plain = makeZip(entries: [ZipFixtureEntry(path: "a.md", data: Data("hello".utf8), deflate: false)])
        let end = plain.count - 22
        let directory = 30 + 4 + 5
        for value in [UInt64.max, UInt64(Int64.max), UInt64(Int64.max) - 20, 1 << 40] {
            // The size, then the offset, moved to a ZIP64 field of the entry.
            for field in [20, 42] {
                var zip = plain
                zip.replaceSubrange(end + 16..<end + 20, with: littleEndian(UInt64(directory), bytes: 4))
                zip.replaceSubrange(directory + field..<directory + field + 4, with: Data(repeating: 0xFF, count: 4))
                zip.replaceSubrange(directory + 30..<directory + 32, with: littleEndian(12, bytes: 2))
                zip.insert(
                    contentsOf: littleEndian(1, bytes: 2) + littleEndian(8, bytes: 2) + littleEndian(value, bytes: 8), at: end)
                assertInvalid(zip, "field \(field) value \(value)")
            }
            // The directory's offset, and the place of the ZIP64 record itself.
            var record = Data(littleEndian(0x0606_4B50, bytes: 4)) + Data(repeating: 0, count: 52)
            record.replaceSubrange(32..<40, with: littleEndian(1, bytes: 8))
            record.replaceSubrange(48..<56, with: littleEndian(value, bytes: 8))
            for recordOffset in [UInt64(end), value] {
                var zip = plain.prefix(end) + record
                zip += littleEndian(0x0706_4B50, bytes: 4) + littleEndian(0, bytes: 4) + littleEndian(recordOffset, bytes: 8)
                zip += littleEndian(1, bytes: 4)
                var tail = Data(plain.suffix(22))
                tail.replaceSubrange(16..<20, with: Data(repeating: 0xFF, count: 4))
                assertInvalid(Data(zip + tail), "record at \(recordOffset), directory at \(value)")
            }
        }
    }

    func testNestedZipsShareOneBudget() throws {
        func inner(_ name: String) -> Data {
            makeZip(entries: [ZipFixtureEntry(path: name, data: Data(repeating: 0x61, count: 50_000), deflate: true)])
        }
        let zip = makeZip(entries: [
            ZipFixtureEntry(path: "1.zip", data: inner("a.md"), deflate: false),
            ZipFixtureEntry(path: "2.zip", data: inner("b.md"), deflate: false),
        ])
        func unpack(entries: Int, bytes: Int) throws -> Int {
            var budget = ArchiveNoteImporter.UnpackBudget(entries: entries, bytes: bytes)
            return try ArchiveNoteImporter.extractEntriesRecursively(from: zip, depth: 0, budget: &budget).count
        }
        XCTAssertEqual(try unpack(entries: 4, bytes: 100_000), 2)
        for (entries, bytes) in [(4, 99_999), (3, 100_000)] {
            XCTAssertThrowsError(try unpack(entries: entries, bytes: bytes)) { error in
                guard case ArchiveImportError.archiveTooLarge = error else { return XCTFail("\(error)") }
            }
        }
    }

    @MainActor
    func testTheToastSaysWhenSomeArchivesFailed() throws {
        let result = try importZip([("a.md", "x")])
        let clean = ArchiveNoteImporter.summaryToast(for: [result], failedCount: 0)
        let partial = ArchiveNoteImporter.summaryToast(for: [result], failedCount: 1)
        XCTAssertEqual(clean.style, .success)
        XCTAssertEqual(partial.style, .failure)
        XCTAssertNotEqual(clean.message, partial.message)
        XCTAssertTrue(partial.message.contains("1"), partial.message)
    }

    // MARK: - Security & Edge Cases

    func testRejectsPathTraversalEntriesAndInvalidArchives() throws {
        let workDir = try makeTempDir()
        let destLibrary = workDir.appendingPathComponent("Library", isDirectory: true)
        try FileManager.default.createDirectory(at: destLibrary, withIntermediateDirectories: true)

        let traversalZip = makeZip(entries: [
            ZipFixtureEntry(path: "../../escaped.md", data: Data("# Bad\n".utf8), deflate: false),
            ZipFixtureEntry(path: "Safe.md", data: Data("# Safe\n".utf8), deflate: false),
        ])
        let zipURL = workDir.appendingPathComponent("Mixed.zip")
        try traversalZip.write(to: zipURL)

        let result = try ArchiveNoteImporter.importArchive(at: zipURL, into: destLibrary)
        XCTAssertEqual(result.noteCount, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: workDir.appendingPathComponent("escaped.md").path))

        let badURL = workDir.appendingPathComponent("Broken.zip")
        try Data("not a zip".utf8).write(to: badURL)
        XCTAssertThrowsError(try ArchiveNoteImporter.importArchive(at: badURL, into: destLibrary))
    }

    /// A parent step can be spelled so that it only appears once the name is
    /// cleaned: a trailing space, a leading colon, a Notion id behind it.
    @MainActor
    func testNamesThatCleanIntoAParentStepStayInsideTheLibrary() throws {
        let spellings = [".. ", ":..", "..  abcdef0123456789abcdef0123456789", " .. ", "..:"]
        for (index, step) in spellings.enumerated() {
            let workDir = try makeTempDir()
            let library = workDir.appendingPathComponent("Library", isDirectory: true)
            try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
            let zipURL = workDir.appendingPathComponent("Named.zip")
            try makeZip(entries: [
                ZipFixtureEntry(path: "\(step)/\(step)/escaped.md", data: Data("# Bad\n".utf8), deflate: false),
                ZipFixtureEntry(path: "\(step)/\(step)/escaped.txt", data: Data("bad".utf8), deflate: false),
                ZipFixtureEntry(path: "Safe.md", data: Data("# Safe\n[a](\(step)/\(step)/escaped.txt)\n".utf8), deflate: false),
            ]).write(to: zipURL)

            _ = try? ArchiveNoteImporter.importArchive(at: zipURL, into: library)

            XCTAssertEqual(
                try FileManager.default.contentsOfDirectory(atPath: workDir.path).sorted(), ["Library", "Named.zip"], "spelling \(index)")
        }
    }

    // MARK: - Real /usr/bin/zip Compatibility + Live Storage & WikilinkIndex Registration

    @MainActor
    func testRealSystemZipArchiveRegistersProjectsAndBuildsBacklinks() async throws {
        let workDir = try makeTempDir()
        let stageDir = workDir.appendingPathComponent("Stage", isDirectory: true)
        let uuidHub = "abcdef0123456789abcdef0123456789"
        let uuidChild = "fedcba9876543210fedcba9876543210"
        let folder = stageDir.appendingPathComponent("Product \(uuidHub)", isDirectory: true)
        let subAssetDir = folder.appendingPathComponent("Overview \(uuidHub)", isDirectory: true)
        try FileManager.default.createDirectory(at: subAssetDir, withIntermediateDirectories: true)

        let overviewMD = """
            # Overview

            See [Roadmap](Roadmap%20\(uuidChild).md) and ![Logo](Overview%20\(uuidHub)/logo.png).
            """
        try overviewMD.write(
            to: folder.appendingPathComponent("Overview \(uuidHub).md"),
            atomically: true,
            encoding: .utf8)
        try "# Roadmap\n\nShip v5.\n".write(
            to: folder.appendingPathComponent("Roadmap \(uuidChild).md"),
            atomically: true,
            encoding: .utf8)
        try Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]).write(
            to: subAssetDir.appendingPathComponent("logo.png"))

        let realZipURL = workDir.appendingPathComponent("NotionReal.zip")
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        proc.currentDirectoryURL = stageDir
        proc.arguments = ["-r", "-q", realZipURL.path, "Product \(uuidHub)"]
        try proc.run()
        proc.waitUntilExit()
        XCTAssertEqual(proc.terminationStatus, 0)

        let storage = AppEnvironment.current.storage
        let mainURL = storage.getMainProject().url
        let imported = try ArchiveNoteImporter.importArchive(at: realZipURL, into: mainURL)
        addTeardownBlock { try? FileManager.default.removeItem(at: imported.destinationFolder) }

        let project = storage.registerImportedFolder(
            at: imported.destinationFolder,
            noteURLs: imported.importedNoteURLs)
        XCTAssertEqual(project.url.standardizedFileURL, imported.destinationFolder.standardizedFileURL)
        XCTAssertNotNil(storage.getBy(url: imported.destinationFolder.appendingPathComponent("Overview.md")))
        XCTAssertNotNil(storage.getBy(url: imported.destinationFolder.appendingPathComponent("Roadmap.md")))

        let wikilinks = AppEnvironment.current.wikilinkIndex
        wikilinks.rebuildFromAllNotes(in: storage)
        await wikilinks.waitForRebuild()
        XCTAssertTrue(wikilinks.getBacklinks(for: "Roadmap").contains("Overview"))
    }

    func testImportDirectoryTextBundleEmbedsFragmentsAndPreservesTimestamps() throws {
        let workDir = try makeTempDir()
        let srcDir = workDir.appendingPathComponent("Vault", isDirectory: true)
        let subDir = srcDir.appendingPathComponent("Guides", isDirectory: true)
        let bundleDir = srcDir.appendingPathComponent("Bear Note.textbundle", isDirectory: true)
        let assetsDir = bundleDir.appendingPathComponent("assets", isDirectory: true)
        let destLibrary = workDir.appendingPathComponent("Library", isDirectory: true)
        for dir in [subDir, assetsDir, destLibrary] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        let pastDate = Date(timeIntervalSince1970: 1_700_000_000)
        let guideURL = subDir.appendingPathComponent("Intro.md")
        let uuid = "1234567890abcdef1234567890abcdef"
        try "See ![[spec.pdf]] and [Details](Target%20\(uuid).md#section-2)".write(to: guideURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: pastDate], ofItemAtPath: guideURL.path)
        try Data("%PDF-1.4".utf8).write(to: subDir.appendingPathComponent("spec.pdf"))
        try "# Target".write(to: subDir.appendingPathComponent("Target \(uuid).md"), atomically: true, encoding: .utf8)

        try "{\"type\":\"net.daringfireball.markdown\"}".write(to: bundleDir.appendingPathComponent("info.json"), atomically: true, encoding: .utf8)
        try "# Bear Body\n\n![Pic](assets/pic.png)".write(to: bundleDir.appendingPathComponent("text.markdown"), atomically: true, encoding: .utf8)
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: assetsDir.appendingPathComponent("pic.png"))

        let result = try ArchiveNoteImporter.importDirectory(at: srcDir, into: destLibrary)
        XCTAssertEqual(result.noteCount, 3)

        let importedGuide = result.destinationFolder.appendingPathComponent("Guides/Intro.md")
        let guideText = try String(contentsOf: importedGuide, encoding: .utf8)
        XCTAssertTrue(guideText.contains("[spec.pdf](spec.pdf)"), guideText)
        XCTAssertTrue(guideText.contains("[[Target#section-2|Details]]"), guideText)

        let attrs = try FileManager.default.attributesOfItem(atPath: importedGuide.path)
        let mtime = try XCTUnwrap(attrs[.modificationDate] as? Date)
        XCTAssertEqual(mtime.timeIntervalSince1970, pastDate.timeIntervalSince1970, accuracy: 2.0)

        let bearNote = result.destinationFolder.appendingPathComponent("Bear Note.md")
        XCTAssertTrue(FileManager.default.fileExists(atPath: bearNote.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: result.destinationFolder.appendingPathComponent("info.json").path))

        let bear2bk = workDir.appendingPathComponent("backup.bear2bk")
        let textpack = workDir.appendingPathComponent("note.textpack")
        try Data().write(to: bear2bk)
        try Data().write(to: textpack)
        let selection = ArchiveNoteImporter.partitionImportSelection([bear2bk, textpack, srcDir, guideURL])
        XCTAssertEqual(selection.archives.count, 2)
        XCTAssertEqual(selection.directories.count, 1)
        XCTAssertEqual(selection.others.count, 1)
    }
}
