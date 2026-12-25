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

    /// The sidebar's rename and delete used to act on the folder a link
    /// points to, outside the library, and left the link broken.
    func testRenamingALinkedFolderRenamesOnlyTheLink() throws {
        let (rootURL, linkedNote) = try makeLinkedFolder()
        let target = linkedNote.deletingLastPathComponent()
        for name in ["Alpha", "Zeta"] {
            _ = try makeNote("\(name)/Note.md", under: rootURL)
        }
        let storage = loadLibrary(rootURL)
        let root = try XCTUnwrap(storage.getRootProject())
        let order = FolderOrderSync.cloud
        defer { order.saveOrder([], in: rootURL) }
        func shown(_ storage: Storage) -> [String] {
            order.ordered(storage.getChildProjects(project: root), in: rootURL, url: \.listedURL, name: \.label).map(\.label)
        }
        let folder = try XCTUnwrap(storage.getProjects().first { $0.label == "Linked" })
        XCTAssertEqual(folder.url.path, target.path)

        // Dragged between the other two, it stays there.
        let listed = try ["Zeta", "Linked", "Alpha"].map { name in
            try XCTUnwrap(storage.getProjects().first { $0.label == name }).listedURL
        }
        FolderOrderSync.saveOrder(listed, in: rootURL)
        XCTAssertEqual(shown(storage), ["Zeta", "Linked", "Alpha"], "a linked folder keeps its place")

        let note = try XCTUnwrap(storage.getBy(url: linkedNote))
        note.sharedStorage = storage
        note.load()
        note.addPin()
        NoteVersionManager.shared.saveVersionIfNeeded(for: note, force: true)
        NoteVersionManager.shared.waitForPendingWork()
        defer { NoteVersionManager.shared.removeVersions(for: note) }
        // Indexed from the walk, by its path through the link.
        let index = WikilinkIndex.shared
        let throughLink = rootURL.appendingPathComponent("Linked/Unlisted.md")
        _ = try makeNote("Unlisted.md", under: target)
        index.updateNote(title: "Unlisted", content: "", url: throughLink)
        defer { for title in ["Unlisted", "Linked note"] { index.removeNote(title: title) } }

        XCTAssertNotNil(try storage.renameFolder(folder, to: "Renamed"))

        let manager = FileManager.default
        let link = rootURL.appendingPathComponent("Renamed")
        XCTAssertEqual(try manager.destinationOfSymbolicLink(atPath: link.path), target.path, "the link was renamed")
        XCTAssertFalse(Storage.isLink(rootURL.appendingPathComponent("Linked")))
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: target.path).sorted(), ["Linked note.md", "Unlisted.md"], "the folder it points to is as it was")
        XCTAssertEqual(folder.label, "Renamed")
        XCTAssertEqual(folder.url.path, target.path)
        XCTAssertEqual(note.url.path, linkedNote.path)
        XCTAssertTrue(PinSync.isPinned(note.url))
        XCTAssertEqual(NoteVersionManager.shared.versions(for: note).count, 1)
        XCTAssertEqual(shown(storage), ["Zeta", "Renamed", "Alpha"], "a renamed link keeps its place")
        XCTAssertTrue(index.hasOtherIndexedNote(titled: "Unlisted", excludingResolvedPath: "", trashPaths: []), "indexed where it can be opened")
        note.save(attributed: NSAttributedString(string: "typed after the rename"))
        XCTAssertTrue(note.flushPendingSave(globalStorage: false))
        XCTAssertEqual(try String(contentsOf: linkedNote, encoding: .utf8), "typed after the rename")

        let relaunched = loadLibrary(rootURL)
        XCTAssertEqual(relaunched.getBy(url: linkedNote)?.project.label, "Renamed", "listed after a relaunch")
        XCTAssertEqual(relaunched.getBy(url: linkedNote)?.isPinned, true)
        XCTAssertEqual(shown(relaunched), ["Zeta", "Renamed", "Alpha"])

        // A folder holding a link takes the link's path along.
        let holder = try XCTUnwrap(relaunched.getProjects().first { $0.label == "Alpha" })
        try manager.moveItem(at: link, to: holder.url.appendingPathComponent("Renamed"))
        let nested = loadLibrary(rootURL)
        XCTAssertNotNil(try nested.renameFolder(XCTUnwrap(nested.getProjects().first { $0.label == "Alpha" }), to: "Beta"))
        XCTAssertNotNil(try nested.renameFolder(XCTUnwrap(nested.getProjects().first { $0.label == "Renamed" }), to: "Again"))
        XCTAssertTrue(Storage.isLink(rootURL.appendingPathComponent("Beta/Again")))
    }

    func testDeletingALinkedFolderTrashesOnlyTheLink() throws {
        let (rootURL, linkedNote) = try makeLinkedFolder()
        let target = linkedNote.deletingLastPathComponent()
        let storage = loadLibrary(rootURL)
        let folder = try XCTUnwrap(storage.getProjects().first { $0.label == "Linked" })
        let note = try XCTUnwrap(storage.getBy(url: linkedNote))
        note.sharedStorage = storage
        note.load()
        note.save(attributed: NSAttributedString(string: "typed just now"))

        XCTAssertTrue(folder.deleteQuestion.contains(I18n.str("Move the link \u{201C}%@\u{201D} to the Trash? The folder it opens stays where it is.").suffix(8)), folder.deleteQuestion)
        let trashed = try XCTUnwrap(storage.trashFolder(folder))
        addTeardownBlock { try? FileManager.default.removeItem(at: trashed) }
        storage.removeBy(project: folder)

        let manager = FileManager.default
        XCTAssertEqual(try manager.destinationOfSymbolicLink(atPath: trashed.path), target.path, "the link is what went")
        XCTAssertFalse(Storage.isLink(rootURL.appendingPathComponent("Linked")))
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: target.path), ["Linked note.md"])
        XCTAssertEqual(try String(contentsOf: linkedNote, encoding: .utf8), "typed just now", "the waiting edit was written")
        XCTAssertNil(storage.getBy(url: linkedNote))
        XCTAssertNil(loadLibrary(rootURL).getBy(url: linkedNote))

        // A second link of that name finds the first in the Trash, whose
        // target may be gone by then.
        try manager.createSymbolicLink(at: rootURL.appendingPathComponent("Linked"), withDestinationURL: target)
        let again = loadLibrary(rootURL)
        let second = try XCTUnwrap(again.trashFolder(XCTUnwrap(again.getProjects().first { $0.label == "Linked" })))
        addTeardownBlock { try? FileManager.default.removeItem(at: second) }
        XCTAssertNotEqual(second.path, trashed.path)

        // Put back from the Trash, the folder and its notes return.
        try manager.moveItem(at: trashed, to: rootURL.appendingPathComponent("Linked"))
        XCTAssertNotNil(loadLibrary(rootURL).getBy(url: linkedNote))
    }

    /// The rescan compares paths first and resolves links only for a file it
    /// does not find: a note loaded under another spelling is still one note.
    func testARescanFindsNotesLoadedUnderAnotherSpelling() throws {
        let rootURL = try makeLibrary()
        let real = try makeNote("Real.md", under: rootURL.deletingLastPathComponent())
        try FileManager.default.createSymbolicLink(at: rootURL.appendingPathComponent("Alias.md"), withDestinationURL: real)
        let plain = try makeNote("Plain.md", under: rootURL)
        let storage = Storage(loadsLibrary: false)
        let root = Project(url: rootURL, isRoot: true, isDefault: true)
        _ = storage.add(project: root)
        storage.noteList = [real, URL(fileURLWithPath: "/private" + plain.path)].map { Note(url: $0, with: root) }

        storage.loadMissingNotes(for: root)
        XCTAssertEqual(storage.noteList.count, 2)

        let added = try makeNote("Added.md", under: rootURL)
        storage.loadMissingNotes(for: root)
        XCTAssertEqual(storage.noteList.map(\.url.path).filter { $0 == added.path }.count, 1)
        XCTAssertEqual(storage.noteList.count, 3)
    }

    /// Notes left behind by the last folder counted as open, so a rename
    /// skipped them on disk and their links kept the old title.
    func testSwitchingFoldersLetsGoOfTheLastOnesOpenNotes() async throws {
        let rootURL = try makeLibrary()
        let linking = try makeNote("A.md", under: rootURL)
        try "See [[B]].".write(to: linking, atomically: true, encoding: .utf8)
        _ = try makeNote("B.md", under: rootURL)
        let other = try makeNote("Other/C.md", under: rootURL.deletingLastPathComponent())
        let defaults = UserDefaultsManagement.self
        let previous = (defaults.isSingleMode, defaults.singleModePath, defaults.singleModeBookmark, defaults.singleModeAccessBookmark, defaults.recentSingleLocations)
        defer {
            (defaults.isSingleMode, defaults.singleModePath, defaults.singleModeBookmark, defaults.singleModeAccessBookmark, defaults.recentSingleLocations) = previous
        }
        let storage = loadLibrary(rootURL)
        let open = try XCTUnwrap(storage.getBy(url: linking))
        open.sharedStorage = storage
        open.load()
        XCTAssertTrue(storage.residentNotePaths.contains(linking.path))

        defaults.beginSingleMode(for: other)
        storage.reconfigureForSingleMode(originalFileURL: other, siblingFiles: [other])
        XCTAssertFalse(storage.residentNotePaths.contains(linking.path))
        let opened = try XCTUnwrap(storage.getBy(url: other))
        opened.sharedStorage = storage
        opened.load()

        defaults.isSingleMode = false
        storage.reconfigureForLibrary()
        XCTAssertFalse(storage.residentNotePaths.contains(other.path))
    }

    /// Importing read every note on the main thread and rebuilt the whole
    /// link index once per note.
    func testAnImportedFolderIsListedWithoutReadingItsNotes() async throws {
        let rootURL = try makeLibrary()
        let storage = loadLibrary(rootURL)
        var urls: [URL] = []
        for number in 1...30 {
            let url = try makeNote("Import/Part \(number % 3)/Page \(number).md", under: rootURL)
            try "See [[Page \(number % 30 + 1)]].".write(to: url, atomically: true, encoding: .utf8)
            urls.append(url)
        }
        let index = WikilinkIndex.shared
        defer { for number in 1...30 { index.removeNote(title: "Page \(number)") } }
        _ = index.indexedTitleKeys
        let before = index.derivedRebuilds

        _ = storage.registerImportedFolder(at: rootURL.appendingPathComponent("Import"), noteURLs: urls + urls)
        index.rebuildFromAllNotes(in: storage)
        await index.waitForRebuild()

        XCTAssertEqual(storage.noteList.count, 30)
        XCTAssertFalse(storage.noteList.contains(where: \.isContentLoaded))
        XCTAssertEqual(storage.getBy(url: urls[0])?.project.label, "Part 1")
        XCTAssertEqual(index.getBacklinks(for: "Page 2"), ["Page 1"])
        XCTAssertEqual(index.derivedRebuilds - before, 1)
    }

    private func makeLinkedFolder() throws -> (root: URL, note: URL) {
        let rootURL = try makeLibrary()
        let note = try makeNote("Outside/Linked note.md", under: rootURL.deletingLastPathComponent())
        try FileManager.default.createSymbolicLink(
            at: rootURL.appendingPathComponent("Linked"), withDestinationURL: note.deletingLastPathComponent())
        return (rootURL, note)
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

    @MainActor
    func testANewFolderNeedsANameTheSidebarLists() {
        let storage = Storage.sharedInstance()
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent("Folder")
        for name in ["", "..", ".hidden", "a/b", "i", "files", String(repeating: "长", count: 90)] {
            XCTAssertFalse(storage.isUsableFolderName(name, in: parent), name)
        }
        XCTAssertTrue(storage.isUsableFolderName("Trash", in: parent), "only the library's own Trash is taken")
        XCTAssertTrue(storage.isUsableFolderName("旅行 2026", in: parent))
    }
}
