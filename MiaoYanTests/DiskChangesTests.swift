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

    @MainActor
    private func versionTexts(of note: Note) -> [String] {
        NoteVersionManager.shared.versions(for: note).compactMap { try? String(contentsOf: $0.url, encoding: .utf8) }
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

    /// Files renumbered by a script: the old name holds another note's file
    /// when the save looks, and the text went over that one.
    @MainActor
    func testTextTypedGoesToItsOwnFileWhenItsNameIsTakenByAnother() throws {
        try write("a", to: "A.md")
        try write("c", to: "C.md")
        let storage = makeStorage()
        let first = try note("A.md", in: storage)
        let third = try note("C.md", in: storage)
        first.save(attributed: NSAttributedString(string: "a typed"))
        try move("A.md", to: "B.md")
        try move("C.md", to: "A.md")
        XCTAssertTrue(first.flushPendingSave())
        XCTAssertTrue(third.followMovedFile())

        XCTAssertEqual(read("B.md"), "a typed")
        XCTAssertEqual(read("A.md"), "c")
        XCTAssertEqual(first.title, "B")
        XCTAssertEqual(third.title, "A")
        XCTAssertEqual(backups(), [])
    }

    /// Two or three notes that traded names keep their text and history.
    @MainActor
    func testNotesThatTradeNamesKeepTheirOwnTextAndHistory() async throws {
        for names in [["A", "B"], ["A", "B", "C"]] {
            for name in names { try write("text of \(name)", to: "\(name).md") }
            let storage = makeStorage()
            let manager = FileSystemEventManager(storage: storage, delegate: DiskHostStub())
            let opened = try names.map { try note("\($0).md", in: storage) }
            for (name, note) in zip(names, opened) {
                NoteVersionManager.shared.saveConflictSnapshot(for: note.url, text: "history of \(name)")
            }
            // A takes B's name, B the next one, the last takes A's.
            try move("\(names.last!).md", to: "Spare.md")
            for index in stride(from: names.count - 2, through: 0, by: -1) { try move("\(names[index]).md", to: "\(names[index + 1]).md") }
            try move("Spare.md", to: "\(names[0]).md")
            for name in names { send(.renamed, "\(name).md", to: manager) }
            try await wait(0.5)

            XCTAssertEqual(notes(storage), names.map { "\($0).md" })
            for (index, note) in opened.enumerated() {
                let now = names[(index + 1) % names.count]
                XCTAssertEqual(note.title, now)
                XCTAssertEqual(note.content.string, "text of \(names[index])")
                XCTAssertEqual(read("\(now).md"), "text of \(names[index])")
                NoteVersionManager.shared.waitForPendingWork()
                XCTAssertEqual(versionTexts(of: note), ["history of \(names[index])"])
            }
            for name in names { try FileManager.default.removeItem(at: library.appendingPathComponent("\(name).md")) }
            for note in opened { NoteVersionManager.shared.removeVersions(for: note) }
        }
    }

    /// Names traded and one file edited, all before the first event.
    @MainActor
    func testAFollowedNoteTakesAnEditMadeInTheSameMoment() async throws {
        try write("a", to: "A.md")
        try write("b", to: "B.md")
        let storage = makeStorage()
        let manager = FileSystemEventManager(storage: storage, delegate: DiskHostStub())
        let first = try note("A.md", in: storage)
        _ = try note("B.md", in: storage)
        let handle = try FileHandle(forWritingTo: library.appendingPathComponent("A.md"))
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(" edited".utf8))
        try handle.close()
        try move("A.md", to: "Spare.md")
        try move("B.md", to: "A.md")
        try move("Spare.md", to: "B.md")
        for name in ["B", "A"] { send(.renamed, "\(name).md", to: manager) }
        try await wait(0.5)
        XCTAssertEqual(first.title, "B")
        XCTAssertEqual(first.content.string, "a edited")
        XCTAssertEqual(backups(), [])
    }

    /// Another editor moves the old file aside and writes a new one.
    @MainActor
    func testANoteStaysWhenAnEditorSavesThroughABackup() throws {
        try write("old", to: "A.md")
        let storage = makeStorage()
        let open = try note("A.md", in: storage)
        try move("A.md", to: "A backup.md")
        try write("new", to: "A.md")
        XCTAssertFalse(open.followMovedFile())
        XCTAssertEqual(open.title, "A")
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

    // MARK: - Folders

    @MainActor
    private func folders(_ storage: Storage) -> [String] {
        storage.getProjects().filter { !$0.isRoot && !$0.isTrash }.map { String($0.listedURL.path.dropFirst(library.path.count + 1)) }.sorted()
    }

    @MainActor
    private func notes(_ storage: Storage) -> [String] {
        storage.noteList.map { String($0.url.path.dropFirst(library.path.count + 1)) }.sorted()
    }

    private let folderCheck = 0.9

    @MainActor
    func testAFolderAddedOutsideIsListedWithEverythingInIt() async throws {
        try write("here", to: "Here.md")
        let storage = makeStorage()
        let host = DiskHostStub()
        let manager = FileSystemEventManager(storage: storage, delegate: host)
        for index in 0..<30 { try write("text", to: "New/Deep/Note \(index).md") }
        try write("text", to: "New/Top.md")
        try FileManager.default.createDirectory(at: library.appendingPathComponent("Empty"), withIntermediateDirectories: true)
        // A folder moved in whole brings one event, a copy one for each item.
        send(.renamed, "New", isFolder: true, to: manager)
        send(.created, "New/Deep", isFolder: true, to: manager)
        for index in 0..<30 { send(.created, "New/Deep/Note \(index).md", to: manager) }
        send(.created, "Empty", isFolder: true, to: manager)
        try await wait(folderCheck)

        XCTAssertEqual(folders(storage), ["Empty", "New", "New/Deep"])
        XCTAssertEqual(storage.noteList.count, 32)
        XCTAssertEqual(Set(notes(storage)).count, 32)
        XCTAssertEqual(host.sidebarReloads, 1)
    }

    @MainActor
    func testARenamedFolderKeepsItsNotesTextAndHistory() async throws {
        try write("start", to: "Work/Sub/Draft.md")
        try write("closed", to: "Work/Closed.md")
        let storage = makeStorage()
        let host = DiskHostStub()
        let manager = FileSystemEventManager(storage: storage, delegate: host)
        let open = try note("Work/Sub/Draft.md", in: storage)
        let closed = try XCTUnwrap(storage.getBy(url: library.appendingPathComponent("Work/Closed.md")))
        let history = AppEnvironment.current.versionManager
        history.saveConflictSnapshot(for: closed.url, text: "an older version")
        open.save(attributed: NSAttributedString(string: "typed"))
        try move("Work", to: "Job")
        send(.renamed, "Work", isFolder: true, to: manager)
        send(.renamed, "Job", isFolder: true, to: manager)
        try await wait(1.8)

        XCTAssertEqual(folders(storage), ["Job", "Job/Sub"])
        XCTAssertEqual(notes(storage), ["Job/Closed.md", "Job/Sub/Draft.md"])
        XCTAssertTrue(storage.noteList.contains { $0 === open } && storage.noteList.contains { $0 === closed })
        XCTAssertEqual(read("Job/Sub/Draft.md"), "typed")
        XCTAssertFalse(exists("Work"))
        history.waitForPendingWork()
        XCTAssertEqual(history.versions(for: closed).count, 1)
        XCTAssertEqual(host.removed.count, 0)
        XCTAssertEqual(host.sidebarReloads, 1)
        XCTAssertEqual(backups(), [])
    }

    /// The new name can belong to a folder that had another one.
    @MainActor
    func testFoldersThatSwapNamesKeepTheirOwnNotes() async throws {
        try write("a", to: "A/In A.md")
        try write("b", to: "B/In B.md")
        let storage = makeStorage()
        let manager = FileSystemEventManager(storage: storage, delegate: DiskHostStub())
        let inA = try note("A/In A.md", in: storage)
        let inB = try note("B/In B.md", in: storage)
        try move("A", to: "C")
        try move("B", to: "A")
        for path in ["A", "B", "C"] { send(.renamed, path, isFolder: true, to: manager) }
        try await wait(folderCheck)
        XCTAssertEqual(folders(storage), ["A", "C"])
        XCTAssertEqual(notes(storage), ["A/In B.md", "C/In A.md"])
        XCTAssertEqual(inA.url.lastPathComponent, "In A.md")
        XCTAssertEqual(inA.project.url.lastPathComponent, "C")
        XCTAssertEqual(inB.project.url.lastPathComponent, "A")
    }

    /// Another folder put in its place whole sends no event for its files.
    @MainActor
    func testAFolderReplacedByAnotherShowsTheNewOnesNotes() async throws {
        try write("old", to: "Work/Old.md")
        try write("new", to: ".staging/New.md")
        let storage = makeStorage()
        let manager = FileSystemEventManager(storage: storage, delegate: DiskHostStub())
        try FileManager.default.removeItem(at: library.appendingPathComponent("Work"))
        try move(".staging", to: "Work")
        send(.renamed, "Work", isFolder: true, to: manager)
        try await wait(folderCheck)
        XCTAssertEqual(notes(storage), ["Work/New.md"])
    }

    @MainActor
    func testADeletedFolderGoesAndTextTypedInItIsKept() async throws {
        try write("start", to: "Work/Sub/Draft.md")
        try write("closed", to: "Work/Closed.md")
        try write("here", to: "Here.md")
        let storage = makeStorage()
        let host = DiskHostStub()
        let manager = FileSystemEventManager(storage: storage, delegate: host)
        let open = try note("Work/Sub/Draft.md", in: storage)
        open.save(attributed: NSAttributedString(string: "typed"))
        try FileManager.default.removeItem(at: library.appendingPathComponent("Work"))
        send(.removed, "Work", isFolder: true, to: manager)
        try await wait(2)

        XCTAssertEqual(folders(storage), [])
        XCTAssertEqual(notes(storage), ["Here.md"])
        XCTAssertEqual(backups(), ["typed"])
        XCTAssertEqual(host.toasts.count, 1)
        XCTAssertEqual(host.removed.count, 2)
        XCTAssertFalse(exists("Work"), "nothing makes the folder again")
    }

    /// A drive that went away deleted nothing.
    @MainActor
    func testNothingGoesWhileTheLibraryItselfIsMissing() async throws {
        try write("text", to: "Work/Note.md")
        let storage = makeStorage()
        let manager = FileSystemEventManager(storage: storage, delegate: DiskHostStub())
        let away = library.deletingLastPathComponent().appendingPathComponent("Away-\(UUID().uuidString)")
        try FileManager.default.moveItem(at: library, to: away)
        defer { try? FileManager.default.removeItem(at: away) }
        send(.removed, "Work", isFolder: true, to: manager)
        try await wait(folderCheck)
        XCTAssertEqual(folders(storage), ["Work"])
        XCTAssertEqual(storage.noteList.count, 1)
    }

    /// A backup of the text typed meanwhile made the library's folder again,
    /// empty, and a scan of the whole tree let every note go.
    @MainActor
    func testALibraryThatWentAwayIsNotMadeAgain() async throws {
        try write("text", to: "Work/Note.md")
        let storage = makeStorage()
        let host = DiskHostStub()
        let manager = FileSystemEventManager(storage: storage, delegate: host)
        let open = try note("Work/Note.md", in: storage)
        let away = library.deletingLastPathComponent().appendingPathComponent("Away-\(UUID().uuidString)")
        try FileManager.default.moveItem(at: library, to: away)
        defer { try? FileManager.default.removeItem(at: away) }
        NoteVersionManager.shared.saveConflictSnapshot(for: open.url, text: "before")
        for count in 1...25 {
            open.save(attributed: NSAttributedString(string: "typed \(count)"))
            XCTAssertFalse(open.flushPendingSave())
        }
        let conflicts = NoteVersionManager.shared.supportFolder.appendingPathComponent(FileSystemEventManager.conflictsFolderName)
        defer { try? FileManager.default.removeItem(at: conflicts) }
        let kept = try FileManager.default.contentsOfDirectory(at: conflicts, includingPropertiesForKeys: nil)
        XCTAssertEqual(try kept.map { try String(contentsOf: $0, encoding: .utf8) }, ["typed 25"])
        manager.handleFileSystemEvent(
            FileWatcherEvent(1, library.path, UInt32(kFSEventStreamEventFlagMustScanSubDirs) | UInt32(kFSEventStreamEventFlagItemIsDir)))
        try await wait(folderCheck + 0.5)

        XCTAssertFalse(exists(""), "no empty library stands in for the real one")
        XCTAssertEqual(storage.noteList.count, 1)
        XCTAssertTrue(open.needsSave)
        NoteVersionManager.shared.waitForPendingWork()
        XCTAssertEqual(Set(versionTexts(of: open)), ["before", "typed 1"], "one refused save after another pushes no version out")
        NoteVersionManager.shared.removeVersions(for: open)
        open.discardPendingSave()
    }

    @MainActor
    func testFoldersNeverListedStayOut() async throws {
        try write("here", to: "Here.md")
        let storage = makeStorage()
        let host = DiskHostStub()
        let manager = FileSystemEventManager(storage: storage, delegate: host)
        for folder in [".git", ".git/objects", "i", "files", "Some.app", "Trash", "Trash/Old", "Pictures"] {
            try write("text", to: "\(folder)/\(folder == "Pictures" ? "a.png" : "Note.md")")
            send(.created, folder, isFolder: true, to: manager)
        }
        try await wait(folderCheck)
        XCTAssertEqual(folders(storage), [])
        XCTAssertEqual(notes(storage).filter { !$0.hasPrefix("Trash/") }, ["Here.md"])
    }

    @MainActor
    func testALinkedFolderComesAndGoesWithItsLink() async throws {
        let outside = library.deletingLastPathComponent().appendingPathComponent("Linked-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: outside) }
        let target = outside.appendingPathComponent("Note.md")
        try "linked".write(to: target, atomically: true, encoding: .utf8)
        let storage = makeStorage()
        let manager = FileSystemEventManager(storage: storage, delegate: DiskHostStub())
        let link = library.appendingPathComponent("Link")
        let isLink = UInt32(kFSEventStreamEventFlagItemIsSymlink)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        manager.handleFileSystemEvent(FileWatcherEvent(1, link.path, isLink | UInt32(kFSEventStreamEventFlagItemCreated)))
        try await wait(folderCheck)
        XCTAssertEqual(folders(storage), ["Link"])
        XCTAssertEqual(storage.noteList.count, 1)

        try FileManager.default.removeItem(at: link)
        manager.handleFileSystemEvent(FileWatcherEvent(2, link.path, isLink | UInt32(kFSEventStreamEventFlagItemRemoved)))
        try await wait(folderCheck)
        XCTAssertEqual(folders(storage), [])
        XCTAssertEqual(storage.noteList.count, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: target.path))
        XCTAssertEqual(backups(), [])
    }

    /// The save can come before the folder's event.
    @MainActor
    func testANoteMovedIntoANewFolderGoesOnThere() async throws {
        try write("start", to: "Draft.md")
        let storage = makeStorage()
        let host = DiskHostStub()
        let manager = FileSystemEventManager(storage: storage, delegate: host)
        let open = try note("Draft.md", in: storage)
        open.save(attributed: NSAttributedString(string: "typed"))
        try FileManager.default.createDirectory(at: library.appendingPathComponent("New"), withIntermediateDirectories: true)
        try move("Draft.md", to: "New/Draft.md")
        XCTAssertTrue(open.flushPendingSave())
        XCTAssertEqual(read("New/Draft.md"), "typed")
        XCTAssertEqual(notes(storage), ["New/Draft.md"])
        try await wait(0.2)
        XCTAssertGreaterThan(host.sidebarReloads, 0, "the new folder shows")
        withExtendedLifetime(manager) {}
    }

    /// FSEvents gives up on single events when too many come at once.
    @MainActor
    func testAFolderToScanAgainIsReadWhole() async throws {
        try write("one", to: "Work/One.md")
        let storage = makeStorage()
        let manager = FileSystemEventManager(storage: storage, delegate: DiskHostStub())
        try write("two", to: "Work/Two.md")
        try write("three", to: "Work/Sub/Three.md")
        try FileManager.default.removeItem(at: library.appendingPathComponent("Work/One.md"))
        manager.handleFileSystemEvent(
            FileWatcherEvent(1, library.path, UInt32(kFSEventStreamEventFlagMustScanSubDirs) | UInt32(kFSEventStreamEventFlagItemIsDir)))
        try await wait(folderCheck)
        XCTAssertEqual(notes(storage), ["Work/Sub/Three.md", "Work/Two.md"])
    }

    /// MiaoYan's own folder changes send the same events afterwards.
    @MainActor
    func testFolderChangesMadeInMiaoYanReloadNothing() async throws {
        try write("text", to: "Work/Note.md")
        try write("text", to: "Other/Note.md")
        let storage = makeStorage()
        let host = DiskHostStub()
        let manager = FileSystemEventManager(storage: storage, delegate: host)
        let work = try XCTUnwrap(storage.getProjects().first { $0.url.lastPathComponent == "Work" })
        _ = try storage.renameFolder(work, to: "Job")
        try await storage.moveFolder(work, to: library.appendingPathComponent("Other"))
        for path in ["Work", "Job", "Other/Job"] { send(.renamed, path, isFolder: true, to: manager) }
        try await wait(folderCheck)
        XCTAssertEqual(folders(storage), ["Other", "Other/Job"])
        XCTAssertEqual(host.sidebarReloads, 0)
        XCTAssertEqual(host.selected.count + host.inserted.count + host.removed.count, 0)
    }

    /// Typing pauses the watcher; folders wait with the rest.
    @MainActor
    func testAFolderAddedWhileTypingIsListedAfterwards() async throws {
        let storage = makeStorage()
        let manager = FileSystemEventManager(storage: storage, delegate: DiskHostStub())
        UserDataService.instance.fsUpdatesDisabled = true
        defer { UserDataService.instance.fsUpdatesDisabled = false }
        try write("text", to: "New/Note.md")
        send(.created, "New", isFolder: true, to: manager)
        try await wait(folderCheck)
        XCTAssertEqual(folders(storage), [])
        UserDataService.instance.fsUpdatesDisabled = false
        try await wait(folderCheck)
        XCTAssertEqual(notes(storage), ["New/Note.md"])
    }

    /// The real watcher, for the flags the system sends.
    @MainActor
    func testTheSystemsOwnEventsBringAFolderAndTakeItAway() async throws {
        try write("here", to: "Here.md")
        let storage = makeStorage()
        let manager = FileSystemEventManager(storage: storage, delegate: DiskHostStub())
        manager.start()
        try await wait(0.5)
        try write("text", to: "New/Note.md")
        try await wait(2.5)
        XCTAssertEqual(notes(storage), ["Here.md", "New/Note.md"])
        try move("New", to: "Renamed")
        try await wait(2.5)
        XCTAssertEqual(notes(storage), ["Here.md", "Renamed/Note.md"])
        try FileManager.default.removeItem(at: library.appendingPathComponent("Renamed"))
        try await wait(2.5)
        XCTAssertEqual(notes(storage), ["Here.md"])
        XCTAssertEqual(folders(storage), [])
    }

    // MARK: - iCloud / External Sync Regressions

    /// iCloud / atomic replaces frequently coalesce Created + Modified on an
    /// existing note. Treating it as a duplicate import dropped the content update.
    @MainActor
    func testExistingNoteReloadsWhenFSEventCombinesCreatedAndModified() async throws {
        try write("before", to: "Draft.md")
        let storage = makeStorage()
        let host = DiskHostStub()
        let manager = FileSystemEventManager(storage: storage, delegate: host)
        let open = try note("Draft.md", in: storage)
        EditTextView.note = open
        defer { EditTextView.note = nil }

        try write("from phone", to: "Draft.md")
        let full = library.appendingPathComponent("Draft.md").path
        let diskPath = full.hasPrefix("/var/") ? "/private" + full : full
        let flags = UInt32(kFSEventStreamEventFlagItemIsFile | kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemModified)
        manager.handleFileSystemEvent(FileWatcherEvent(1, diskPath, flags))
        try await wait(0.3)

        XCTAssertEqual(open.content.string, "from phone")
        XCTAssertEqual(host.refills, 1)
        XCTAssertEqual(host.reloaded.count, 1)
    }

    /// An unloaded note modified on another device must refresh its
    /// modification date so modification-date sorting floats it up.
    @MainActor
    func testUnloadedNoteUpdatesModifiedDateOnExternalChange() async throws {
        try write("before", to: "Later.md")
        let url = library.appendingPathComponent("Later.md")
        let oldDate = Date(timeIntervalSinceNow: -3600)
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: url.path)
        let storage = makeStorage()
        let host = DiskHostStub()
        let manager = FileSystemEventManager(storage: storage, delegate: host)
        let closed = try XCTUnwrap(storage.getBy(url: url))
        XCTAssertFalse(closed.isContentLoaded)

        try write("from phone", to: "Later.md")
        let newDate = Date()
        try FileManager.default.setAttributes([.modificationDate: newDate], ofItemAtPath: url.path)
        let full = url.path
        let diskPath = full.hasPrefix("/var/") ? "/private" + full : full
        let flags = UInt32(kFSEventStreamEventFlagItemIsFile | kFSEventStreamEventFlagItemModified)
        manager.handleFileSystemEvent(FileWatcherEvent(1, diskPath, flags))
        try await wait(0.3)

        XCTAssertGreaterThan(closed.modifiedLocalAt.timeIntervalSince(oldDate), 60)
        XCTAssertEqual(host.reloaded.count, 1)
    }

    /// File Provider can report only a modified event on the parent directory
    /// when a remote folder materializes inside it.
    @MainActor
    func testDirectoryModifiedEventDiscoversNewSubfolderAndItsNotes() async throws {
        try write("here", to: "Here.md")
        let storage = makeStorage()
        let host = DiskHostStub()
        let manager = FileSystemEventManager(storage: storage, delegate: host)

        try write("from phone", to: "FromPhone/Note.md")
        let full = library.path
        let diskPath = full.hasPrefix("/var/") ? "/private" + full : full
        let flags = UInt32(kFSEventStreamEventFlagItemIsDir | kFSEventStreamEventFlagItemModified)
        manager.handleFileSystemEvent(FileWatcherEvent(1, diskPath, flags))
        try await wait(folderCheck)

        XCTAssertEqual(folders(storage), ["FromPhone"])
        XCTAssertEqual(notes(storage), ["FromPhone/Note.md", "Here.md"])
        XCTAssertGreaterThan(host.sidebarReloads, 0)
    }

    /// Direct-download builds have no iCloud ubiquity entitlement, so path
    /// detection must still recognize Mobile Documents as iCloud Drive.
    @MainActor
    func testProjectRecognizesMobileDocumentsPathAsCloudDriveWithoutEntitlement() {
        let home = "/Users/example"
        XCTAssertTrue(
            Project.isCloudDrivePath(
                home + "/Library/Mobile Documents/iCloud~com~tw93~miaoyan/Documents/Work",
                iCloudDocuments: nil,
                home: home
            )
        )
        XCTAssertTrue(
            Project.isCloudDrivePath(
                home + "/Library/Mobile Documents/com~apple~CloudDocs/Notes",
                iCloudDocuments: nil,
                home: home
            )
        )
        XCTAssertFalse(
            Project.isCloudDrivePath(
                home + "/Documents/MiaoYan",
                iCloudDocuments: nil,
                home: home
            )
        )
    }

    /// An `.icloud` placeholder event starts downloading the file and registers
    /// its folder instead of being dropped by the note extension filter.
    @MainActor
    func testUbiquitousPlaceholderEventTriggersDownloadAndFolderDiscovery() async throws {
        let storage = makeStorage()
        let host = DiskHostStub()
        let manager = FileSystemEventManager(storage: storage, delegate: host)
        let downloads = DownloadRecorder()
        manager.startDownload = { url in downloads.record(url) }

        let placeholder = library.appendingPathComponent("FromPhone/.Remote.md.icloud")
        try FileManager.default.createDirectory(at: placeholder.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: placeholder)

        let full = placeholder.path
        let diskPath = full.hasPrefix("/var/") ? "/private" + full : full
        let flags = UInt32(kFSEventStreamEventFlagItemIsFile | kFSEventStreamEventFlagItemCreated)
        manager.handleFileSystemEvent(FileWatcherEvent(1, diskPath, flags))
        try await wait(folderCheck)

        XCTAssertEqual(downloads.urls.map(\.lastPathComponent), [".Remote.md.icloud"])
        XCTAssertEqual(folders(storage), ["FromPhone"])
    }

    /// A cloud metadata delta downloads non-current items and reconciles new
    /// folders and edits even if FSEvents missed them.
    @MainActor
    func testCloudCatalogDeltaDownloadsAndReconcilesChanges() async throws {
        try write("old", to: "Shared.md")
        let storage = makeStorage()
        let host = DiskHostStub()
        let manager = FileSystemEventManager(storage: storage, delegate: host)
        let downloads = DownloadRecorder()
        manager.startDownload = { url in downloads.record(url) }
        let open = try note("Shared.md", in: storage)
        EditTextView.note = open
        defer { EditTextView.note = nil }

        try write("updated on phone", to: "Shared.md")
        try write("nested", to: "PhoneFolder/Nested.md")
        let sharedURL = library.appendingPathComponent("Shared.md")
        let nestedURL = library.appendingPathComponent("PhoneFolder/Nested.md")
        let folderURL = library.appendingPathComponent("PhoneFolder")

        manager.applyCloudCatalogDelta(
            FileSystemEventManager.CloudCatalogDelta(
                added: [folderURL, nestedURL],
                changed: [sharedURL],
                removed: [],
                needsDownload: [sharedURL]
            )
        )
        try await wait(folderCheck)

        XCTAssertEqual(downloads.urls, [sharedURL])
        XCTAssertEqual(open.content.string, "updated on phone")
        XCTAssertEqual(folders(storage), ["PhoneFolder"])
        XCTAssertEqual(notes(storage), ["PhoneFolder/Nested.md", "Shared.md"])
    }

    /// Foreground/cloud reconciliation catches new folders, new notes, edits,
    /// removals, and `.icloud` placeholders even when no FSEvent ever arrived.
    @MainActor
    func testReconcileFromDiskCatchesMissedFoldersEditsRemovalsAndPlaceholders() async throws {
        try write("before", to: "Open.md")
        try write("closed before", to: "Closed.md")
        try write("gone", to: "DeletedOnPhone.md")
        let closedURL = library.appendingPathComponent("Closed.md")
        let oldDate = Date(timeIntervalSinceNow: -3600)
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: closedURL.path)

        let storage = makeStorage()
        let host = DiskHostStub()
        let manager = FileSystemEventManager(storage: storage, delegate: host)
        let downloads = DownloadRecorder()
        manager.startDownload = { url in downloads.record(url) }
        let open = try note("Open.md", in: storage)
        let closed = try XCTUnwrap(storage.getBy(url: closedURL))

        try write("after on phone", to: "Open.md")
        try write("closed after", to: "Closed.md")
        try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: closedURL.path)
        try write("new note", to: "NewFolder/Fresh.md")
        try FileManager.default.removeItem(at: library.appendingPathComponent("DeletedOnPhone.md"))
        let placeholder = library.appendingPathComponent(".CloudOnly.md.icloud")
        try Data().write(to: placeholder)

        await manager.reconcileFromDiskNow(respectThrottle: false)
        try await wait(0.3)

        XCTAssertEqual(open.content.string, "after on phone")
        XCTAssertGreaterThan(closed.modifiedLocalAt.timeIntervalSince(oldDate), 60)
        XCTAssertEqual(folders(storage), ["NewFolder"])
        XCTAssertEqual(notes(storage), ["Closed.md", "NewFolder/Fresh.md", "Open.md"])
        XCTAssertEqual(downloads.urls.map(\.lastPathComponent), [".CloudOnly.md.icloud"])
    }

    @MainActor
    private func makeOnlineOnlyManager(_ storage: Storage) -> (FileSystemEventManager, DownloadRecorder) {
        let manager = FileSystemEventManager(storage: storage, delegate: DiskHostStub())
        let downloads = DownloadRecorder()
        manager.startDownload = { url in downloads.record(url) }
        manager.isOnlineOnly = { _ in true }
        return (manager, downloads)
    }

    /// Finder's Remove Download, or macOS making room, reaches the app as a
    /// change to an item with no local copy. Asked for again, the note came
    /// straight back.
    @MainActor
    func testAnEvictedNoteIsNotDownloadedAgain() async throws {
        for name in ["Closed.md", "Read.md", "Saved.md", "Open.md", "Work/Renamed.md"] { try write(name, to: name) }
        try write("in the Trash", to: "Trash/Deleted.md")
        let storage = makeStorage()
        let (manager, downloads) = makeOnlineOnlyManager(storage)
        let readBefore = try note("Read.md", in: storage)
        // A save writes a new file, which is no replacement from elsewhere.
        let saved = try note("Saved.md", in: storage)
        saved.save(attributed: NSAttributedString(string: "typed here"))
        XCTAssertTrue(saved.flushPendingSave())
        EditTextView.note = try note("Open.md", in: storage)
        defer { EditTextView.note = nil }

        let evicted = ["Closed.md", "Read.md", "Saved.md", "Open.md"].map { library.appendingPathComponent($0) }
        manager.applyCloudCatalogDelta(
            FileSystemEventManager.CloudCatalogDelta(added: [], changed: evicted, removed: [], needsDownload: [], onlineOnly: evicted))
        for path in ["Read.md", "Trash/Deleted.md"] { send(.created, path, to: manager) }
        try move("Work/Renamed.md", to: "Work/New name.md")
        await manager.reconcileFromDiskNow()
        try await wait(0.3)
        XCTAssertEqual(Set(downloads.urls.map(\.lastPathComponent)), ["Open.md"])

        // The same file changed elsewhere: read again when it is next opened.
        XCTAssertTrue(readBefore.isContentLoaded)
        let id = FileIdentity(at: readBefore.url)
        try "longer text from the phone".write(to: readBefore.url, atomically: false, encoding: .utf8)
        XCTAssertEqual(FileIdentity(at: readBefore.url), id)
        send(.created, "Read.md", to: manager)
        try await wait(0.3)
        XCTAssertFalse(readBefore.isContentLoaded)
        await readBefore.ensureContentLoadedAsync()
        XCTAssertEqual(readBefore.content.string, "longer text from the phone")
        XCTAssertEqual(Set(downloads.urls.map(\.lastPathComponent)), ["Open.md"])
    }

    /// Its next save reads the file, to keep a version written elsewhere.
    @MainActor
    func testAnEvictedNoteWithTextStillToSaveIsDownloaded() async throws {
        try write("before", to: "Work/Unsaved.md")
        let storage = makeStorage()
        let (manager, downloads) = makeOnlineOnlyManager(storage)
        let unsaved = try note("Work/Unsaved.md", in: storage)
        let previous = Note.showWriteFailure
        Note.showWriteFailure = { _ in }
        defer { Note.showWriteFailure = previous }
        let folder = library.appendingPathComponent("Work").path
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: unsaved.url.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder)
        unsaved.save(attributed: NSAttributedString(string: "typed here"))
        XCTAssertFalse(unsaved.flushPendingSave())
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder)
        XCTAssertTrue(unsaved.needsSave)

        send(.created, "Work/Unsaved.md", to: manager)
        try await wait(0.3)
        XCTAssertEqual(downloads.urls.map(\.lastPathComponent), ["Unsaved.md"])
        XCTAssertEqual(unsaved.content.string, "typed here")
        unsaved.discardPendingSave()
    }

    /// Deleted and made again on another device, or an edit that arrives as a
    /// new file: only the end is seen, a listed note with no local copy.
    @MainActor
    func testAReplacedNoteIsDownloadedOnce() async throws {
        let names = ["Event.md", "Loaded.md", "Open.md", "Delta.md", "Held.md", "Reconcile.md"]
        for name in names { try write("before", to: name) }
        let storage = makeStorage()
        let (manager, downloads) = makeOnlineOnlyManager(storage)
        _ = try note("Loaded.md", in: storage)
        let open = try note("Open.md", in: storage)
        defer { EditTextView.note = nil }
        for (index, name) in names.enumerated() {
            EditTextView.note = name == "Open.md" ? open : nil
            try write("from the phone", to: name)
            let url = library.appendingPathComponent(name)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 60)], ofItemAtPath: url.path)
            switch name {
            case "Delta.md":
                manager.applyCloudCatalogDelta(
                    FileSystemEventManager.CloudCatalogDelta(added: [url], changed: [], removed: [url], needsDownload: [], onlineOnly: [url]))
            case "Held.md":
                UserDataService.instance.fsUpdatesDisabled = true
                defer { UserDataService.instance.fsUpdatesDisabled = false }
                send(.created, name, to: manager)
            case "Reconcile.md":
                try await wait(0.5)
                await manager.reconcileFromDiskNow()
            default:
                send(.created, name, to: manager)
            }
            try await wait(0.5)
            XCTAssertEqual(downloads.urls.map(\.lastPathComponent), Array(names[...index]))
        }
    }

    @MainActor
    func testWhichCatalogItemsAreAskedFor() {
        let current = NSMetadataUbiquitousItemDownloadingStatusCurrent
        let stale = NSMetadataUbiquitousItemDownloadingStatusDownloaded
        let online = NSMetadataUbiquitousItemDownloadingStatusNotDownloaded
        typealias Request = FileSystemEventManager.CloudRequest
        // Before macOS 14 a note left online has no row, so all are asked for.
        struct Row {
            let status: String?
            let isFolder: Bool
            let before14: Request?
            let now: Request?
        }
        let table = [
            Row(status: nil, isFolder: false, before14: nil, now: nil),
            Row(status: nil, isFolder: true, before14: nil, now: nil),
            Row(status: current, isFolder: false, before14: nil, now: nil),
            Row(status: current, isFolder: true, before14: nil, now: nil),
            Row(status: stale, isFolder: false, before14: .always, now: .always),
            Row(status: stale, isFolder: true, before14: .always, now: nil),
            Row(status: online, isFolder: false, before14: .always, now: .ifOpen),
            Row(status: online, isFolder: true, before14: .always, now: nil),
        ]
        for row in table {
            let request = { (isDownloading: Bool, evictsInPlace: Bool) in
                FileSystemEventManager.cloudRequest(
                    status: row.status, isFolder: row.isFolder, isDownloading: isDownloading, evictsInPlace: evictsInPlace)
            }
            XCTAssertEqual(request(false, false), row.before14, "\(row)")
            XCTAssertEqual(request(false, true), row.now, "\(row)")
            XCTAssertNil(request(true, false), "\(row)")
            XCTAssertNil(request(true, true), "\(row)")
        }
    }

    /// A folder another device adds is listed by the folder check, which no
    /// download followed: its notes stayed online until opened.
    @MainActor
    func testANoteInANewFolderIsDownloadedOnce() async throws {
        let storage = makeStorage()
        let (manager, downloads) = makeOnlineOnlyManager(storage)
        try write("two", to: "New/Nested.md")
        let nested = library.appendingPathComponent("New/Nested.md")
        let delta = FileSystemEventManager.CloudCatalogDelta(
            added: [nested.deletingLastPathComponent(), nested], changed: [], removed: [], needsDownload: [], onlineOnly: [nested])
        send(.created, "New", isFolder: true, to: manager)
        manager.applyCloudCatalogDelta(delta)
        try await wait(folderCheck)
        manager.applyCloudCatalogDelta(delta)
        send(.created, "New/Nested.md", to: manager)
        await manager.reconcileFromDiskNow()
        try await wait(folderCheck)
        XCTAssertEqual(downloads.urls.map(\.lastPathComponent), ["Nested.md"])
    }

    /// Guards the folder check's request, which the old code did not make.
    @MainActor
    func testTheNotesOfAFolderJustLinkedStayOnline() async throws {
        let outside = library.deletingLastPathComponent().appendingPathComponent("Linked-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: outside) }
        try "there all along".write(to: outside.appendingPathComponent("Old.md"), atomically: true, encoding: .utf8)
        let storage = makeStorage()
        let (manager, downloads) = makeOnlineOnlyManager(storage)
        try FileManager.default.createSymbolicLink(at: library.appendingPathComponent("Link"), withDestinationURL: outside)
        send(.created, "Link", isFolder: true, to: manager)
        try await wait(folderCheck)
        XCTAssertEqual(storage.noteList.map(\.name), ["Old.md"])
        XCTAssertEqual(downloads.urls, [])
    }

    /// The query starts over when the watched folders change, and no delta
    /// names what came in between. A click on a folder can list a note before
    /// its event does.
    @MainActor
    func testANoteNoEventNamedIsDownloadedOnce() async throws {
        try write("here", to: "Work/Here.md")
        let storage = makeStorage()
        let (manager, downloads) = makeOnlineOnlyManager(storage)
        await manager.reconcileFromDiskNow()
        XCTAssertEqual(downloads.urls, [], "listed at launch")

        try write("one", to: "Between.md")
        await manager.reconcileFromDiskNow()
        XCTAssertEqual(downloads.urls.map(\.lastPathComponent), ["Between.md"])

        try write("two", to: "Work/Clicked.md")
        let work = try XCTUnwrap(storage.getProjects().first { $0.url.lastPathComponent == "Work" })
        storage.loadMissingNotes(for: work)
        send(.created, "Work/Clicked.md", to: manager)
        await manager.reconcileFromDiskNow()
        XCTAssertEqual(downloads.urls.map(\.lastPathComponent), ["Between.md", "Clicked.md"])
    }

    /// The two seen apart: the row went, so it comes back as a new note.
    @MainActor
    func testANoteDeletedAndMadeAgainElsewhereIsDownloaded() async throws {
        try write("before", to: "Plan.md")
        let storage = makeStorage()
        let (manager, downloads) = makeOnlineOnlyManager(storage)
        let url = library.appendingPathComponent("Plan.md")
        try FileManager.default.removeItem(at: url)
        manager.applyCloudCatalogDelta(
            FileSystemEventManager.CloudCatalogDelta(added: [], changed: [], removed: [url], needsDownload: []))
        try await wait(0.3)
        XCTAssertNil(storage.getBy(url: url))

        try write("made again on the phone", to: "Plan.md")
        manager.applyCloudCatalogDelta(
            FileSystemEventManager.CloudCatalogDelta(added: [url], changed: [], removed: [], needsDownload: [], onlineOnly: [url]))
        try await wait(0.3)
        XCTAssertEqual(downloads.urls.map(\.lastPathComponent), ["Plan.md"])
    }

    /// When sorted by modification date, an external edit to an older note
    /// moves its row to the top of the table view.
    @MainActor
    func testExternalChangeRepositionsRowWhenSortedByModificationDate() throws {
        let originalSort = UserDefaultsManagement.sort
        let originalDirection = UserDefaultsManagement.sortDirection
        UserDefaultsManagement.sort = .modificationDate
        UserDefaultsManagement.sortDirection = true
        defer {
            UserDefaultsManagement.sort = originalSort
            UserDefaultsManagement.sortDirection = originalDirection
        }

        try write("older", to: "Older.md")
        try write("newer", to: "Newer.md")
        let olderURL = library.appendingPathComponent("Older.md")
        let newerURL = library.appendingPathComponent("Newer.md")
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3600)], ofItemAtPath: olderURL.path)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -600)], ofItemAtPath: newerURL.path)

        let storage = makeStorage()
        let older = try XCTUnwrap(storage.getBy(url: olderURL))
        let newer = try XCTUnwrap(storage.getBy(url: newerURL))

        let tableView = NotesTableView(frame: NSRect(x: 0, y: 0, width: 200, height: 200))
        tableView.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("NoteColumn")))
        tableView.noteList = storage.sortNotes(noteList: [older, newer], filter: "")
        tableView.reloadData()
        XCTAssertTrue(tableView.noteList.first === newer)

        older.modifiedLocalAt = Date()
        tableView.refreshRowAfterExternalChange(note: older, storage: storage)
        XCTAssertTrue(tableView.noteList.first === older)
    }
}

private final class DownloadRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [URL] = []

    func record(_ url: URL) {
        lock.lock()
        recorded.append(url)
        lock.unlock()
    }

    var urls: [URL] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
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
    var refills = 0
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
    func fsRefillEditor() { refills += 1 }
    var fsEditorBuffer: (owner: Note?, text: String)? { buffer }
    func fsToast(_ message: String, style: ToastStyle) { toasts.append(message) }
}
