import XCTest

@testable import MiaoYan

@MainActor
final class StorageLibraryTests: XCTestCase {
    func testLibraryLoadsNestedNotesBeforeAnyFolderIsOpened() throws {
        let rootURL = try makeLibrary()
        let nested = try makeNote("Work/2026/Q4/Quarterly plan.md", under: rootURL)
        let other = try makeNote("Personal/Reading list.md", under: rootURL)
        let rootNote = try makeNote("Inbox.md", under: rootURL)
        for path in ["Work/i/Image notes.md", "Work/files/Export.md", "Work/.hidden/Hidden.md", "Trash/Deleted.md"] {
            _ = try makeNote(path, under: rootURL)
        }

        let storage = loadLibrary(rootURL)

        let expected = [nested, other, rootNote].map(\.lastPathComponent).sorted()
        XCTAssertEqual(storage.noteList.map(\.url.lastPathComponent).sorted(), expected)
        let note = try XCTUnwrap(storage.noteList.first { $0.url.lastPathComponent == nested.lastPathComponent })
        XCTAssertEqual(note.project.parent?.parent?.label, "Work")
        XCTAssertFalse(note.isContentLoaded)
        storage.loadMissingNotes(for: note.project)
        XCTAssertEqual(storage.noteList.filter { $0.url.lastPathComponent == nested.lastPathComponent }.count, 1)
    }

    func testLibraryWalkKeepsDirectoryLinksAndIndexesEachFolderOnce() throws {
        let rootURL = try makeLibrary()
        let nested = try makeNote("Work/2026/Quarterly plan.md", under: rootURL)
        let linked = try makeNote("Shared/2026/Linked plan.md", under: rootURL.deletingLastPathComponent())
        let trashed = try makeNote("Trash/Deleted.md", under: rootURL)
        let manager = FileManager.default
        try manager.createSymbolicLink(at: rootURL.appendingPathComponent("Alias"), withDestinationURL: nested.deletingLastPathComponent())
        try manager.createSymbolicLink(at: rootURL.appendingPathComponent("Shared"), withDestinationURL: linked.deletingLastPathComponent().deletingLastPathComponent())
        try manager.createSymbolicLink(at: nested.deletingLastPathComponent().appendingPathComponent("Back"), withDestinationURL: rootURL)
        try manager.createSymbolicLink(at: rootURL.appendingPathComponent("Deleted alias"), withDestinationURL: trashed.deletingLastPathComponent())

        let storage = loadLibrary(rootURL)

        let expected = [nested, linked].map(\.lastPathComponent).sorted()
        XCTAssertEqual(storage.noteList.map(\.url.lastPathComponent).sorted(), expected)
        XCTAssertEqual(storage.noteList.first { $0.url.lastPathComponent == nested.lastPathComponent }?.project.parent?.label, "Work")
    }

    func testSymlinkedLibraryRootExcludesTrashAliasesAndCyclesWithoutDuplicates() throws {
        let realRoot = try makeLibrary()
        let nested = try makeNote("Work/2026/Quarterly plan.md", under: realRoot)
        _ = try makeNote("Trash/Deleted.md", under: realRoot)
        _ = try makeNote("Work/i/AttachmentNote.md", under: realRoot)
        let manager = FileManager.default
        try manager.createSymbolicLink(
            at: realRoot.appendingPathComponent("Work/RootCycle"),
            withDestinationURL: realRoot)
        try manager.createSymbolicLink(
            at: realRoot.appendingPathComponent("TrashAlias"),
            withDestinationURL: realRoot.appendingPathComponent("Trash"))
        try manager.createSymbolicLink(
            at: realRoot.appendingPathComponent("ImageAlias"),
            withDestinationURL: realRoot.appendingPathComponent("Work/i"))

        let symlinkRoot = realRoot.deletingLastPathComponent().appendingPathComponent("LinkedLibrary")
        try manager.createSymbolicLink(at: symlinkRoot, withDestinationURL: realRoot)

        let storage = loadLibrary(symlinkRoot)

        XCTAssertEqual(storage.noteList.map(\.url.lastPathComponent), [nested.lastPathComponent])
        let work = try XCTUnwrap(storage.getProjects().first { $0.label == "Work" })
        let children = storage.subfolders(of: work)
        XCTAssertEqual(children.map(\.label), ["2026"])
        XCTAssertEqual(storage.getProjects().filter { $0.label == "2026" }.count, 1)
    }

    private func makeLibrary() throws -> URL {
        let manager = FileManager.default
        let scratch = manager.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("MiaoYanLibrary-\(UUID().uuidString)")
        let rootURL = scratch.appendingPathComponent("Library", isDirectory: true)
        try manager.createDirectory(at: rootURL, withIntermediateDirectories: true)
        addTeardownBlock { try manager.removeItem(at: scratch) }
        return rootURL.resolvingSymlinksInPath()
    }

    private func makeNote(_ path: String, under rootURL: URL) throws -> URL {
        let url = rootURL.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "Nested note body".write(to: url, atomically: true, encoding: .utf8)
        return url.resolvingSymlinksInPath()
    }

    private func loadLibrary(_ rootURL: URL) -> Storage {
        let storage = Storage(loadsLibrary: false)
        _ = storage.add(project: Project(url: rootURL, isRoot: true, isDefault: true))
        storage.loadProjects()
        return storage
    }
}
