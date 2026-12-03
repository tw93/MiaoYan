import XCTest

@testable import MiaoYanCore

final class UnusedAttachmentsTests: XCTestCase {
    private var root: URL!
    private let old = Date(timeIntervalSince1970: 1_700_000_000)

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath()
            .appendingPathComponent("UnusedAttachments-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func write(_ text: String, _ path: String, date: Date? = nil) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        let date = date ?? old
        try FileManager.default.setAttributes([.creationDate: date, .modificationDate: date], ofItemAtPath: url.path)
    }

    private func unused(in library: URL? = nil, before cutoff: Date = .distantFuture) -> [String]? {
        let library = library ?? root!
        guard case .found(let files) = UnusedAttachments.scan(in: library, changedBefore: cutoff) else { return nil }
        return files.map { String($0.resolvingSymlinksInPath().path.dropFirst(root.path.count + 1)) }.sorted()
    }

    func testOnlyFilesNoNoteLinksAreOffered() throws {
        try write("# Note\n\n![](/i/used.png) [r](files/used.pdf)\n", "Work/note.md")
        try write("# Deep\n\n![](../i/deep.png)\n", "Work/Deep/sub.md")
        try write("# Top\n\n<img src=\"i/top.png\">\n", "top.md")
        for path in ["Work/i/used.png", "Work/i/deep.png", "Work/i/unused.png", "Work/files/used.pdf", "Work/files/unused.pdf", "i/top.png"] {
            try write("x", path)
        }
        XCTAssertEqual(unused(), ["Work/files/unused.pdf", "Work/i/unused.png"])
    }

    /// A note kept in an attachment folder was never read and was itself
    /// offered, along with the files it links beside it.
    func testANoteInAnAttachmentFolderIsReadAndKept() throws {
        try write("# Kept\n\n![](pic.png)\n", "Work/files/kept.md")
        try write("x", "Work/files/pic.png")
        try write("x", "Work/files/i/stray.png")
        XCTAssertEqual(unused(), ["Work/files/i/stray.png"])
    }

    /// What lies in an attachment folder is attachments: a broken link or a
    /// .txt that does not decode there no longer stops the whole clean, and
    /// a package is one file, never offered piece by piece.
    func testAnAttachmentFolderNeitherStopsTheCleanNorSplitsAPackage() throws {
        try write("# Note\n\n[d](files/Report.rtfd)\n", "note.md")
        try write("x", "files/Report.rtfd/TXT.rtf")
        try write("x", "files/Unused.rtfd/TXT.rtf")
        try FileManager.default.setAttributes([.creationDate: old, .modificationDate: old], ofItemAtPath: root.appendingPathComponent("files/Unused.rtfd").path)
        try write("x", "files/stray.png")
        let undecodable = root.appendingPathComponent("files/latin.txt")
        try Data([0xFF, 0xFE, 0xFF, 0x00, 0xD8]).write(to: undecodable)
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("files/LICENSE"), withDestinationURL: root.appendingPathComponent("gone"))
        let read: (URL) throws -> String = { url in
            if url.lastPathComponent == "latin.txt" { throw CocoaError(.fileReadInapplicableStringEncoding) }
            return try UnusedAttachments.defaultRead(url)
        }
        guard case .found(let files) = UnusedAttachments.scan(in: root, changedBefore: .distantFuture, read: read) else {
            return XCTFail("the scan stopped")
        }
        // The broken link and unused .rtfd package are offered as whole items; used Report.rtfd and inner TXT.rtf are not.
        XCTAssertEqual(files.map(\.lastPathComponent).sorted(), ["LICENSE", "Unused.rtfd", "stray.png"])
    }

    /// On a disk that ignores case the preview shows photo.png for a link to
    /// `i/Photo.PNG`; resolving the link gives the name as stored, so that
    /// file stays in use.
    func testALinkInAnotherCaseKeepsItsFileWhereTheDiskIgnoresCase() throws {
        let caseless =
            (try root.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]))
            .volumeSupportsCaseSensitiveNames == false
        try XCTSkipUnless(caseless, "the scratch volume is case-sensitive")
        try write("# Note\n\n![](i/Photo.PNG)\n", "note.md")
        try write("x", "i/photo.png")
        XCTAssertEqual(unused(), [])
    }

    /// macOS 27 refuses to list a linked folder by its URL, so a library
    /// holding one could not be read at all.
    func testALinkedFolderIsReadThroughItsLink() throws {
        try write("# Linked\n\n![](i/used.png)\n", "Outside/note.md")
        try write("x", "Outside/i/used.png")
        try write("x", "Outside/i/unused.png")
        try write("# Top\n", "Library/top.md")
        let library = root.appendingPathComponent("Library")
        try FileManager.default.createSymbolicLink(at: library.appendingPathComponent("Linked"), withDestinationURL: root.appendingPathComponent("Outside"))
        XCTAssertEqual(unused(in: library), ["Outside/i/unused.png"])
    }

    func testATrashedNoteKeepsItsFilesByNameAndTheTrashIsNotCleaned() throws {
        try write("# Gone\n\n![](/i/kept.png)\n", "Trash/gone.md")
        try write("x", "Work/i/kept.png")
        try write("x", "Trash/i/inside.png")
        // A link to the Trash elsewhere must not make its notes live.
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("Work/TL"), withDestinationURL: root.appendingPathComponent("Trash"))
        XCTAssertEqual(unused(), [])
    }

    func testARecentFileIsNotOffered() throws {
        try write("# Note\n", "Work/note.md")
        try write("x", "Work/i/old.png")
        try write("x", "Work/i/new.png", date: Date())
        XCTAssertEqual(unused(before: Date().addingTimeInterval(-86_400)), ["Work/i/old.png"])
    }

    func testAnythingUnreadableCleansNothing() throws {
        try write("# Note\n", "Work/note.md")
        try write("x", "Work/i/a.png")
        try write("x", "Work/.cloud.md.icloud")
        XCTAssertNil(unused(), "a note iCloud keeps only online")
        try FileManager.default.removeItem(at: root.appendingPathComponent("Work/.cloud.md.icloud"))
        XCTAssertEqual(unused(), ["Work/i/a.png"])

        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("Gone"), withDestinationURL: URL(fileURLWithPath: "/nonexistent/folder"))
        XCTAssertNil(unused(), "a folder link whose target is gone")
        try FileManager.default.removeItem(at: root.appendingPathComponent("Gone"))

        XCTAssertEqual(UnusedAttachments.scan(in: root, changedBefore: .distantFuture) { _ in throw CocoaError(.fileReadNoPermission) }, .unreadable)
    }

    func testWithNoAttachmentFoldersAnUnreadableNoteIsNoFailure() throws {
        try write("# Note\n", "Work/note.md")
        try write("x", "Work/.cloud.md.icloud")
        XCTAssertEqual(unused(), [])
    }

    /// Every iPhone library is under /private/var; standardizing a link
    /// there dropped the prefix and every file looked unused.
    func testALibraryUnderPrivateKeepsItsLinks() throws {
        try write("# Note\n\n![](i/a.png)\n", "Work/note.md")
        try write("# Deep\n\n![](../i/b.png)\n", "Work/Deep/sub.md")
        try write("x", "Work/i/a.png")
        try write("x", "Work/i/b.png")
        try write("x", "Work/i/c.png")
        let privateRoot = URL(fileURLWithPath: root.path.hasPrefix("/private/") ? root.path : "/private" + root.path)
        XCTAssertEqual(unused(in: privateRoot), ["Work/i/c.png"])
    }

    func testAScanTellsADownloadingNoteFromAnUnreadableOne() throws {
        try write("# Note\n", "Work/note.md")
        try write("x", "Work/i/a.png")
        try write("x", "Work/.cloud.md.icloud")
        XCTAssertEqual(UnusedAttachments.scan(in: root, changedBefore: .distantFuture), .downloading)
        try FileManager.default.removeItem(at: root.appendingPathComponent("Work/.cloud.md.icloud"))
        XCTAssertEqual(
            UnusedAttachments.scan(in: root, changedBefore: .distantFuture) { _ in throw CocoaError(.fileReadNoPermission) },
            .unreadable)
        guard case .found(let files) = UnusedAttachments.scan(in: root, changedBefore: .distantFuture) else {
            return XCTFail("a readable library is scanned")
        }
        XCTAssertEqual(files.map(\.lastPathComponent), ["a.png"])
    }
}
