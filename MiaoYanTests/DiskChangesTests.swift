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

    /// Version history is filed by path, so a rename outside MiaoYan left it
    /// behind; the note need not have been opened.
    @MainActor
    func testVersionHistoryFollowsAnOutsideRenameOfAnUnopenedNote() async throws {
        try write("start", to: "Draft.md")
        let storage = makeStorage()
        let manager = FileSystemEventManager(storage: storage, delegate: DiskHostStub())
        let closed = try XCTUnwrap(storage.getBy(url: library.appendingPathComponent("Draft.md")))
        let history = AppEnvironment.current.versionManager
        history.saveConflictSnapshot(for: closed.url, text: "an older version")
        try move("Draft.md", to: "Final.md")
        send(.renamed, "Draft.md", to: manager)
        send(.renamed, "Final.md", to: manager)

        let renamed = try XCTUnwrap(storage.getBy(url: library.appendingPathComponent("Final.md")))
        history.waitForPendingWork()
        XCTAssertEqual(history.versions(for: renamed).count, 1)
        XCTAssertFalse(renamed.isContentLoaded, "it is not read for this")
        XCTAssertEqual(storage.noteList.count, 1)
        try await wait(0.1)
    }

    /// `git checkout` renames by writing the new file and deleting the old
    /// one, in either order.
    @MainActor
    func testAFileWrittenAnewUnderAnotherNameIsTheSameNote() async throws {
        for isNewFirst in [true, false] {
            let old = "Old \(isNewFirst).md"
            let new = "New \(isNewFirst).md"
            try write("the same text \(isNewFirst)", to: old)
            let storage = makeStorage()
            let manager = FileSystemEventManager(storage: storage, delegate: DiskHostStub())
            let open = try note(old, in: storage)
            let history = AppEnvironment.current.versionManager
            history.saveConflictSnapshot(for: open.url, text: "an older version")
            open.save(attributed: NSAttributedString(string: "typed"))

            try write("the same text \(isNewFirst)", to: new)
            try FileManager.default.removeItem(at: library.appendingPathComponent(old))
            if isNewFirst { send(.created, new, to: manager) }
            send(.removed, old, to: manager)
            if !isNewFirst { send(.created, new, to: manager) }
            XCTAssertTrue(open.flushPendingSave())

            XCTAssertEqual(read(new), "typed")
            XCTAssertFalse(exists(old))
            XCTAssertTrue(storage.getBy(url: library.appendingPathComponent(new)) === open)
            history.waitForPendingWork()
            XCTAssertEqual(history.versions(for: open).count, 1)
            XCTAssertEqual(backups(), [])
            try await wait(0.1)
        }
    }

    /// With nothing waiting to be saved the old row goes at once, and the
    /// history joins the new file when it comes.
    @MainActor
    func testHistoryOfANoteAlreadyLetGoJoinsTheNewFile() async throws {
        try write("the same text", to: "Old.md")
        let storage = makeStorage()
        let manager = FileSystemEventManager(storage: storage, delegate: DiskHostStub())
        let open = try note("Old.md", in: storage)
        let history = AppEnvironment.current.versionManager
        history.saveConflictSnapshot(for: open.url, text: "an older version")
        try FileManager.default.removeItem(at: library.appendingPathComponent("Old.md"))
        send(.removed, "Old.md", to: manager)
        XCTAssertTrue(storage.noteList.isEmpty)
        try write("the same text", to: "New.md")
        send(.created, "New.md", to: manager)
        history.waitForPendingWork()
        XCTAssertEqual(history.versions(for: try note("New.md", in: storage)).count, 1)
        try await wait(0.1)
    }

    @MainActor
    func testARenameOfOnlyTheCaseIsFollowed() async throws {
        try write("start", to: "draft.md")
        let storage = makeStorage()
        let manager = FileSystemEventManager(storage: storage, delegate: DiskHostStub())
        let open = try note("draft.md", in: storage)
        try move("draft.md", to: "Draft.md")
        send(.renamed, "draft.md", to: manager)
        send(.renamed, "Draft.md", to: manager)
        try await wait(0.2)
        XCTAssertEqual(open.title, "Draft")
        XCTAssertEqual(storage.noteList.count, 1)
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

    // MARK: - While typing

    /// Typing pauses file events, and what came for other notes meanwhile
    /// was dropped until the next launch.
    @MainActor
    func testChangesToOtherNotesWhileTypingAreSeenAfterThePause() async throws {
        for name in ["Open", "Changed", "Removed", "Renamed"] { try write(name, to: "\(name).md") }
        let storage = makeStorage()
        let host = DiskHostStub()
        let manager = FileSystemEventManager(storage: storage, delegate: host)
        let changed = try note("Changed.md", in: storage)
        let removed = try note("Removed.md", in: storage)
        let renamed = try note("Renamed.md", in: storage)
        EditTextView.note = try note("Open.md", in: storage)
        let userData = AppEnvironment.current.userData
        userData.fsUpdatesDisabled = true
        defer {
            userData.fsUpdatesDisabled = false
            EditTextView.note = nil
        }

        try write("Changed on the phone", to: "Changed.md")
        try write("Added", to: "Added.md")
        try FileManager.default.removeItem(at: removed.url)
        try move("Renamed.md", to: "New name.md")
        send(.created, "Changed.md", to: manager)
        send(.created, "Added.md", to: manager)
        send(.removed, "Removed.md", to: manager)
        send(.renamed, "New name.md", to: manager)
        send(.renamed, "Renamed.md", to: manager)
        try await wait(0.5)
        XCTAssertEqual(changed.content.string, "Changed", "nothing is touched while typing goes on")
        XCTAssertEqual(storage.noteList.count, 4)

        userData.fsUpdatesDisabled = false
        try await wait(0.5)
        XCTAssertEqual(changed.content.string, "Changed on the phone")
        XCTAssertNotNil(storage.getBy(url: library.appendingPathComponent("Added.md")))
        XCTAssertFalse(storage.noteList.contains { $0 === removed })
        XCTAssertEqual(renamed.title, "New name")
        XCTAssertEqual(storage.noteList.count, 4)
        XCTAssertEqual(host.inserted.map(\.title), ["Added"])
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
