import XCTest

@testable import MiaoYan

/// Files and folders renamed, moved, removed or added outside MiaoYan while
/// it runs (Finder, git, a sync client).
final class DiskChangesTests: XCTestCase {
    private var library: URL!

    override func setUpWithError() throws {
        library = FileManager.default.temporaryDirectory.appendingPathComponent("DiskChanges-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        library = library.resolvingSymlinksInPath()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: library)
    }

    @MainActor
    private func makeStorage() -> Storage {
        let storage = Storage(loadsLibrary: false)
        _ = storage.add(project: Project(url: library, label: "test", isRoot: true, isDefault: true))
        storage.checkLibraryTrash()
        storage.loadProjects()
        for note in storage.noteList { note.sharedStorage = storage }
        return storage
    }

    @MainActor
    private func note(_ path: String, in storage: Storage) throws -> Note {
        let note = try XCTUnwrap(storage.getBy(url: library.appendingPathComponent(path)))
        note.sharedStorage = storage
        note.load()
        return note
    }

    private func write(_ text: String, to path: String) throws {
        let url = library.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    private func read(_ path: String) -> String? {
        try? String(contentsOf: library.appendingPathComponent(path), encoding: .utf8)
    }

    private func exists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: library.appendingPathComponent(path).path)
    }

    private func move(_ old: String, to new: String) throws {
        try FileManager.default.moveItem(at: library.appendingPathComponent(old), to: library.appendingPathComponent(new))
    }

    /// The texts under `.miaoyan-conflicts`.
    @MainActor
    private func backups() -> [String] {
        let folder = library.appendingPathComponent(FileSystemEventManager.conflictsFolderName)
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { try? String(contentsOf: $0, encoding: .utf8) }.sorted()
    }

    private enum Change { case created, removed, renamed }

    /// The event FSEvents sends, which names the disk's own path.
    @MainActor
    private func send(_ change: Change, _ path: String, isFolder: Bool = false, to manager: FileSystemEventManager) {
        let full = library.appendingPathComponent(path).path
        let diskPath = full.hasPrefix("/var/") ? "/private" + full : full
        let kind = isFolder ? kFSEventStreamEventFlagItemIsDir : kFSEventStreamEventFlagItemIsFile
        let flag: Int
        switch change {
        case .created: flag = kFSEventStreamEventFlagItemCreated
        case .removed: flag = kFSEventStreamEventFlagItemRemoved
        case .renamed: flag = kFSEventStreamEventFlagItemRenamed
        }
        manager.handleFileSystemEvent(FileWatcherEvent(1, diskPath, UInt32(kind) | UInt32(flag)))
    }

    @MainActor
    private func wait(_ seconds: TimeInterval) async throws {
        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    // MARK: - Renamed

    /// Text typed just before a rename in Finder was dropped with the old
    /// row, and so was what was typed after it.
    @MainActor
    func testTextTypedAroundAnOutsideRenameGoesIntoTheRenamedFile() async throws {
        try write("start", to: "Draft.md")
        let storage = makeStorage()
        let host = DiskHostStub()
        let manager = FileSystemEventManager(storage: storage, delegate: host)
        let open = try note("Draft.md", in: storage)
        EditTextView.note = open
        defer { EditTextView.note = nil }

        open.save(attributed: NSAttributedString(string: "start, typed before"))
        try move("Draft.md", to: "Final.md")
        send(.renamed, "Draft.md", to: manager)
        send(.renamed, "Final.md", to: manager)
        open.save(attributed: NSAttributedString(string: "start, typed before, and after"))
        // The save's own timer, not a flush, which would hide a dropped one.
        try await wait(1.8)

        XCTAssertEqual(read("Final.md"), "start, typed before, and after")
        XCTAssertFalse(exists("Draft.md"), "the old file is never made again")
        XCTAssertEqual(storage.noteList.count, 1)
        XCTAssertTrue(storage.noteList.first === open, "the open note is the same one under its new name")
        XCTAssertEqual(open.title, "Final")
        XCTAssertTrue(host.selected.contains { $0 === open }, "the list keeps it selected")
        XCTAssertEqual(host.removed.count, 0)
        XCTAssertEqual(backups(), [])
        XCTAssertEqual(host.toasts, [])
        storage.noteList.forEach { $0.discardPendingSave() }
    }

    /// The save can come before the event does, or with no event at all when
    /// the app is quitting.
    @MainActor
    func testASaveFindsTheFileUnderItsNewNameAndPlace() throws {
        try write("start", to: "Draft.md")
        try write("other", to: "Work/Other.md")
        let storage = makeStorage()
        let moved = try note("Draft.md", in: storage)

        moved.save(attributed: NSAttributedString(string: "typed"))
        try move("Draft.md", to: "Work/Final.md")
        XCTAssertTrue(moved.flushPendingSave())

        XCTAssertEqual(read("Work/Final.md"), "typed")
        XCTAssertFalse(exists("Draft.md"))
        XCTAssertEqual(moved.project.url.lastPathComponent, "Work")
        XCTAssertEqual(backups(), [], "its own file is no version written elsewhere")
    }

    /// The list can be refreshed between the rename and its event, and then
    /// holds the new name as a note of its own.
    @MainActor
    func testANoteAlreadyListedUnderTheNewNameGivesWay() async throws {
        try write("start", to: "Draft.md")
        let storage = makeStorage()
        let manager = FileSystemEventManager(storage: storage, delegate: DiskHostStub())
        let open = try note("Draft.md", in: storage)
        open.save(attributed: NSAttributedString(string: "typed"))
        try move("Draft.md", to: "Final.md")
        storage.loadMissingNotes(for: try XCTUnwrap(storage.getRootProject()))
        XCTAssertEqual(storage.noteList.count, 2)

        send(.renamed, "Draft.md", to: manager)
        send(.renamed, "Final.md", to: manager)
        XCTAssertTrue(open.flushPendingSave())
        XCTAssertEqual(storage.noteList.count, 1)
        XCTAssertEqual(read("Final.md"), "typed")
        try await wait(0.1)
    }

    /// Moved into the library's Trash, as the iPhone deletes a note.
    @MainActor
    func testTextTypedIntoANoteTrashedElsewhereGoesIntoTheTrashCopy() async throws {
        try write("start", to: "Draft.md")
        try FileManager.default.createDirectory(at: library.appendingPathComponent("Trash"), withIntermediateDirectories: true)
        let storage = makeStorage()
        let host = DiskHostStub()
        let manager = FileSystemEventManager(storage: storage, delegate: host)
        let open = try note("Draft.md", in: storage)
        open.save(attributed: NSAttributedString(string: "typed"))
        try move("Draft.md", to: "Trash/Draft.md")
        send(.renamed, "Draft.md", to: manager)
        send(.renamed, "Trash/Draft.md", to: manager)
        try await wait(0.1)

        XCTAssertEqual(read("Trash/Draft.md"), "typed")
        XCTAssertFalse(exists("Draft.md"))
        XCTAssertTrue(open.isTrash())
        XCTAssertTrue(host.removed.contains { $0 === open }, "the row leaves the list")
    }

    // MARK: - Gone

    /// Deleted, or moved out of the library: what was typed is kept, the
    /// file is not made again, and the user is told once.
    @MainActor
    func testTextTypedIntoANoteMovedOutOfTheLibraryIsKept() async throws {
        try write("start", to: "Draft.md")
        let storage = makeStorage()
        let host = DiskHostStub()
        let manager = FileSystemEventManager(storage: storage, delegate: host)
        let open = try note("Draft.md", in: storage)
        let outside = library.deletingLastPathComponent().appendingPathComponent("Outside-\(UUID().uuidString).md")
        defer { try? FileManager.default.removeItem(at: outside) }

        open.save(attributed: NSAttributedString(string: "typed before"))
        try FileManager.default.moveItem(at: library.appendingPathComponent("Draft.md"), to: outside)
        send(.renamed, "Draft.md", to: manager)
        open.save(attributed: NSAttributedString(string: "typed before and after"))
        try await wait(FileSystemEventManager.renameGrace + 0.4)

        XCTAssertEqual(backups(), ["typed before and after"])
        XCTAssertEqual(host.toasts, [I18n.str("This note is no longer on disk. Your edits were backed up")])
        XCTAssertFalse(storage.noteList.contains { $0 === open })
        XCTAssertTrue(host.removed.contains { $0 === open })
        AppEnvironment.current.versionManager.waitForPendingWork()
        XCTAssertEqual(AppEnvironment.current.versionManager.versions(for: open).count, 1)
        try await wait(1)
        XCTAssertFalse(exists("Draft.md"))
        XCTAssertEqual(try String(contentsOf: outside, encoding: .utf8), "start", "a file outside the library is left alone")
    }

    /// The editor may hold text its note has not taken.
    @MainActor
    func testTextOnlyInTheEditorIsKeptWhenItsFileIsDeleted() async throws {
        try write("start", to: "Draft.md")
        let storage = makeStorage()
        let host = DiskHostStub()
        let manager = FileSystemEventManager(storage: storage, delegate: host)
        let open = try note("Draft.md", in: storage)
        host.buffer = (open, "only in the editor")
        try FileManager.default.removeItem(at: library.appendingPathComponent("Draft.md"))
        send(.removed, "Draft.md", to: manager)
        try await wait(FileSystemEventManager.renameGrace + 0.3)
        XCTAssertEqual(backups(), ["only in the editor"])
        XCTAssertEqual(host.toasts.count, 1)
    }

    /// Another note's text in the buffer (#543) is not this note's.
    @MainActor
    func testAnotherNotesBufferIsNotKeptForADeletedNote() async throws {
        try write("start", to: "Draft.md")
        try write("other", to: "Other.md")
        let storage = makeStorage()
        let host = DiskHostStub()
        let manager = FileSystemEventManager(storage: storage, delegate: host)
        let open = try note("Draft.md", in: storage)
        host.buffer = (try note("Other.md", in: storage), "other, typed")
        try FileManager.default.removeItem(at: library.appendingPathComponent("Draft.md"))
        send(.removed, "Draft.md", to: manager)
        try await wait(0.1)
        XCTAssertFalse(storage.noteList.contains { $0 === open })
        XCTAssertEqual(backups(), [])
        XCTAssertEqual(host.toasts, [])
    }

    /// Typing on while the file is gone keeps one backup up to date, not one
    /// for every save refused, and history keeps its older versions.
    @MainActor
    func testRefusedSavesKeepOneBackupOfTheLatestText() throws {
        try write("start", to: "Draft.md")
        let storage = makeStorage()
        let open = try note("Draft.md", in: storage)
        let previous = Note.showFailure
        defer { Note.showFailure = previous }
        let host = DiskHostStub()
        Note.showFailure = { message in
            host.fsToast(message, style: .failure)
            return true
        }
        try FileManager.default.removeItem(at: library.appendingPathComponent("Draft.md"))
        for count in 1...4 {
            open.save(attributed: NSAttributedString(string: "typed \(count)"))
            XCTAssertFalse(open.flushPendingSave(globalStorage: false))
        }
        XCTAssertEqual(backups(), ["typed 4"])
        XCTAssertEqual(host.toasts, [I18n.str("This note is no longer on disk. Your edits were backed up")])
        AppEnvironment.current.versionManager.waitForPendingWork()
        XCTAssertEqual(AppEnvironment.current.versionManager.versions(for: open).count, 1)
        XCTAssertFalse(exists("Draft.md"))
    }
}

/// Records what the event manager asks a window to do.
@MainActor
private final class DiskHostStub: FileSystemEventHost {
    var selected: [Note] = []
    var removed: [Note] = []
    var inserted: [Note] = []
    var reloaded: [Note] = []
    var toasts: [String] = []
    var sidebarReloads = 0
    var buffer: (owner: Note?, text: String)?

    func fsReloadList(selecting note: Note?, completion: (@MainActor @Sendable () -> Void)?) {
        if let note { selected.append(note) }
        completion?()
    }
    func fsInsert(_ notes: [Note]) { inserted += notes }
    func fsReloadSidebar() { sidebarReloads += 1 }
    func fsSelectFirstNote() {}
    func fsRemove(_ notes: [Note]) { removed += notes }
    func fsReload(_ note: Note) { reloaded.append(note) }
    func fsRefillEditor() {}
    var fsEditorBuffer: (owner: Note?, text: String)? { buffer }
    func fsToast(_ message: String, style: ToastStyle) { toasts.append(message) }
}
