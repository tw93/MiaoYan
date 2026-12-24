import MiaoYanCore
import XCTest

@testable import MiaoYan

/// Regression coverage for V3.5.1+ fix `cb46c987` "durable saves": the 1.5s
/// debounce window between `save(content:)` and the actual disk write is a
/// real data-loss surface. `flushPendingSave` must drain the queued work item
/// synchronously so app-lifecycle hooks (`applicationWillTerminate`,
/// window-will-close, resign-key) cannot exit with unsaved keystrokes.
final class NoteSaveDebounceTests: XCTestCase {

    private var tempDir: URL!

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MiaoYanNoteSaveTests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
        super.tearDown()
    }

    @MainActor
    func testHasPendingSaveIsFalseOnFreshNote() {
        let url = tempDir.appendingPathComponent("fresh.md")
        let project = Project(url: tempDir, label: "test", isRoot: true)
        let note = Note(url: url, with: project)

        XCTAssertFalse(note.hasPendingSave, "a brand-new Note has no debounced work item")
    }

    @MainActor
    func testSaveContentSchedulesDebouncedWorkItem() {
        let url = tempDir.appendingPathComponent("scheduled.md")
        let project = Project(url: tempDir, label: "test", isRoot: true)
        let note = Note(url: url, with: project)

        note.save(attributed: NSAttributedString(string: "draft body"))

        XCTAssertTrue(
            note.hasPendingSave,
            "save(attributed:) routes through debounceSave and must mark the note as pending")
        XCTAssertTrue(note.needsSave)
    }

    @MainActor
    func testFlushPendingSaveClearsTheWorkItem() {
        let url = tempDir.appendingPathComponent("flushed.md")
        let project = Project(url: tempDir, label: "test", isRoot: true)
        let note = Note(url: url, with: project)

        note.save(attributed: NSAttributedString(string: "first content"))
        XCTAssertTrue(note.hasPendingSave)

        XCTAssertTrue(note.flushPendingSave(globalStorage: false))

        XCTAssertFalse(
            note.hasPendingSave,
            "flushPendingSave must drain (or clear) the debounced work item synchronously")
        XCTAssertFalse(note.needsSave)
    }

    /// A write that keeps failing (a folder that turned read-only, a full
    /// disk) is reported once, not on every debounced retry while typing,
    /// and a write that succeeds again re-arms the report.
    @MainActor
    func testFailedWriteIsReportedOnceUntilASaveSucceeds() throws {
        let folder = tempDir.appendingPathComponent("locked")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("locked.md")
        try "first".write(to: url, atomically: true, encoding: .utf8)
        let note = Note(url: url, with: Project(url: folder, label: "locked", isRoot: true))
        note.load()

        let previous = Note.showWriteFailure
        defer { Note.showWriteFailure = previous }
        var reports = 0
        Note.showWriteFailure = { _ in reports += 1 }

        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
        for text in ["second", "third", "fourth"] {
            note.save(attributed: NSAttributedString(string: text))
            XCTAssertFalse(note.flushPendingSave(globalStorage: false), "the folder refuses the write")
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(reports, 1, "three failed writes, one report")

        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        note.save(attributed: NSAttributedString(string: "fifth"))
        XCTAssertTrue(note.flushPendingSave(globalStorage: false))
        XCTAssertFalse(note.announcedWriteFailure, "a successful write re-arms the report")
    }

    /// A note whose file exists but cannot be read opens as an empty buffer.
    /// Switching away used to save that empty buffer over the real file.
    @MainActor
    func testUnreadableNoteIsNeverOverwrittenByItsEmptyBuffer() throws {
        let url = tempDir.appendingPathComponent("unreadable.md")
        try "the real body".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: url.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path) }

        let project = Project(url: tempDir, label: "test", isRoot: true)
        let note = Note(url: url, with: project)
        note.load()
        XCTAssertTrue(note.loadFailed, "an existing file that cannot be read is a failed load")

        // The file becomes reachable again (back online), so only the guard
        // stands between the empty buffer and the real text.
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
        note.save(content: NSMutableAttributedString(string: ""))
        _ = note.flushPendingSave(globalStorage: false)

        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "the real body")
    }

    /// A UTF-8 note with one bad byte was shown through a Windows-1252 guess,
    /// and the next save wrote the mojibake back over it. It opens read-only,
    /// with its own toast, and the file keeps its bytes until it reads cleanly.
    @MainActor
    func testDamagedUTF8NoteOpensReadOnlyAndKeepsItsBytes() async throws {
        let url = tempDir.appendingPathComponent("damaged.md")
        var bytes = Data("# 你好世界".utf8)
        bytes.append(0xFF)
        bytes.append(Data("\n".utf8))
        try bytes.write(to: url)
        let project = Project(url: tempDir, label: "test", isRoot: true)

        let synchronous = Note(url: url, with: project)
        synchronous.load()
        let asynchronous = Note(url: url, with: project)
        await asynchronous.loadAsync()
        for note in [synchronous, asynchronous] {
            XCTAssertTrue(note.isContentLoaded)
            XCTAssertEqual(note.content.string, "# 你好世界\u{FFFD}\n", "shown as UTF-8, the bad byte as a replacement mark")
            XCTAssertTrue(note.loadFailed, "a damaged note is read-only")
            XCTAssertEqual(note.readOnlyNotice, I18n.str("This note's text encoding could not be determined, so it opened read-only"))
            XCTAssertFalse(EditTextView(frame: .zero).isEditable(note: note))

            note.save(content: NSMutableAttributedString(string: "# 你好世界\u{FFFD}\nedited"))
            XCTAssertFalse(note.needsSave, "the save is refused before the note is marked unsaved")
            XCTAssertEqual(note.content.string, "# 你好世界\u{FFFD}\n", "and before its buffer changes")
            XCTAssertEqual(try Data(contentsOf: url), bytes, "the file keeps its original bytes")
        }

        try Data("# 你好\n".utf8).write(to: url)
        synchronous.forceReload()
        XCTAssertFalse(synchronous.loadFailed, "a clean read makes the note writable again")
        XCTAssertNil(synchronous.readOnlyNotice)

        // The file watcher reads through readFile() and adopts the text
        // itself, so a sync that damages an open note makes it read-only too.
        try bytes.write(to: url)
        XCTAssertEqual(synchronous.readFile()?.text.string, "# 你好世界\u{FFFD}\n")
        XCTAssertTrue(synchronous.loadFailed, "a damaged file read by the watcher is read-only")
        try Data("# 你好\n".utf8).write(to: url)
        _ = synchronous.readFile()
        XCTAssertFalse(synchronous.loadFailed)
    }

    /// A short damaged note (`# 你好` and one bad byte) has too few UTF-8
    /// sequences to tell from a legacy title, so it shows the legacy reading;
    /// opened editable, saving wrote that mojibake over it. It stays read-only,
    /// and Move, whose renamed image links it could not save, refuses it aloud.
    @MainActor
    func testShortDamagedNoteStaysReadOnlyAndIsNotMoved() throws {
        let folder = tempDir.appendingPathComponent("Elsewhere", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = tempDir.appendingPathComponent("short.md")
        var bytes = Data("# 你好".utf8)
        bytes.append(0xFF)
        bytes.append(Data("\n".utf8))
        try bytes.write(to: url)
        let note = Note(url: url, with: Project(url: tempDir, label: "test", isRoot: true))
        note.load()
        XCTAssertTrue(note.loadFailed, "a short damaged note is read-only")
        note.save(content: NSMutableAttributedString(string: "edited"))
        note.save()
        XCTAssertFalse(note.needsSave, "both save entry points refuse a read-only note")
        XCTAssertTrue(note.flushPendingSave(globalStorage: false), "nothing is left waiting")
        XCTAssertEqual(try Data(contentsOf: url), bytes, "the file keeps its bytes")

        let previous = Note.showFailure
        defer { Note.showFailure = previous }
        let notices = NoticeBox()
        notices.windowUp = true
        Note.showFailure = { message in
            notices.shown.append(message)
            return true
        }
        note.move(toProject: Project(url: folder, label: "Elsewhere"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "the note stays")
        XCTAssertEqual(notices.shown, [I18n.str("This note is read-only, so it was not moved")])
    }

    /// A damaged note whose text Clean Typography would change. Its save is
    /// refused, so the cleanup used to change only the screen (or nothing)
    /// and still toast "Typography cleaned up".
    @MainActor
    private func makeDamagedNoteNeedingCleanup() throws -> (note: Note, bytes: Data) {
        let url = tempDir.appendingPathComponent("damaged-typography.md")
        var bytes = Data("# 你好世界\n中文English混排\n".utf8)
        bytes.append(0xFF)
        bytes.append(Data("\n".utf8))
        try bytes.write(to: url)
        let note = Note(url: url, with: Project(url: tempDir, label: "test", isRoot: true))
        note.load()
        XCTAssertTrue(note.loadFailed, "the fixture is read-only")
        XCTAssertNotEqual(TypographyCleaner.clean(note.content.string), note.content.string, "and its text is not clean")
        return (note, bytes)
    }

    @MainActor
    func testStoryboardCleanTypographyRefusesAReadOnlyNoteAloud() throws {
        let previousNote = EditTextView.note
        let previousPreview = UserDefaultsManagement.preview
        let previousSplit = UserDefaultsManagement.splitViewMode
        defer {
            EditTextView.note = previousNote
            UserDefaultsManagement.preview = previousPreview
            UserDefaultsManagement.splitViewMode = previousSplit
        }
        UserDefaultsManagement.preview = false
        UserDefaultsManagement.splitViewMode = false
        let (note, bytes) = try makeDamagedNoteNeedingCleanup()
        let previous = Note.showFailure
        defer { Note.showFailure = previous }
        let notices = NoticeBox()
        Note.showFailure = { message in
            notices.shown.append(message)
            return true
        }
        let controller = ViewController()
        controller.view = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        controller.editArea = EditTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        controller.editAreaScroll = EditorScrollView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        controller.notesTableView = NotesTableView(frame: .zero)
        controller.titleLabel = TitleTextField(frame: .zero)
        controller.editArea.publishStorage(note.content, owner: note)
        EditTextView.note = note
        let shown = controller.editArea.string

        controller.cleanTypography(nil)

        XCTAssertEqual(notices.shown, [try XCTUnwrap(note.readOnlyNotice)], "the read-only notice, not a success toast")
        XCTAssertEqual(controller.editArea.string, shown, "the text is left alone")
        XCTAssertEqual(try Data(contentsOf: note.url), bytes)
    }

    /// Move refuses a read-only note, but the storyboard window cleared the
    /// editor after every move, so the open note went blank while its row
    /// stayed selected. Only a note that really moved clears it.
    @MainActor
    func testStoryboardMoveClearsTheEditorOnlyWhenANoteMoved() throws {
        let previousNote = EditTextView.note
        defer { EditTextView.note = previousNote }
        let previous = Note.showFailure
        defer { Note.showFailure = previous }
        Note.showFailure = { _ in true }
        let folder = tempDir.appendingPathComponent("Elsewhere", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = Project(url: folder, label: "Elsewhere")
        let home = Project(url: tempDir, label: "test", isRoot: true)
        let controller = ViewController()
        controller.editArea = EditTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        controller.notesTableView = NotesTableView(frame: .zero)
        controller.storageOutlineView = SidebarProjectView(frame: .zero)
        controller.search = SearchTextField(frame: .zero)

        let damagedURL = tempDir.appendingPathComponent("stays.md")
        var bytes = Data("# 你好".utf8)
        bytes.append(0xFF)
        try bytes.write(to: damagedURL)
        let damaged = Note(url: damagedURL, with: home)
        damaged.load()
        XCTAssertTrue(damaged.loadFailed)
        controller.editArea.publishStorage(damaged.content, owner: damaged)
        EditTextView.note = damaged

        controller.move(notes: [damaged], project: destination)
        XCTAssertTrue(FileManager.default.fileExists(atPath: damagedURL.path), "the read-only note is not moved")
        XCTAssertTrue(EditTextView.note === damaged, "so the editor keeps it")
        XCTAssertTrue(controller.editArea.storageNote === damaged)

        controller.move(notes: [damaged], project: home)
        XCTAssertTrue(EditTextView.note === damaged, "a note already in the folder moves nowhere either")

        let plainURL = tempDir.appendingPathComponent("goes.md")
        try "plain".write(to: plainURL, atomically: true, encoding: .utf8)
        let plain = Note(url: plainURL, with: home)
        plain.load()
        controller.editArea.publishStorage(plain.content, owner: plain)
        EditTextView.note = plain
        controller.move(notes: [plain], project: destination)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("goes.md").path), "a writable note moves")
        XCTAssertNil(EditTextView.note, "and the editor lets it go, as before")
    }

    /// File events are paused while typing, so a sync that lands then never
    /// reaches a resident note. Opening it must pick the new text up.
    @MainActor
    func testResidentNoteRereadsAFileChangedElsewhere() async throws {
        let url = tempDir.appendingPathComponent("synced.md")
        try "old".write(to: url, atomically: true, encoding: .utf8)
        let project = Project(url: tempDir, label: "test", isRoot: true)
        let note = Note(url: url, with: project)
        note.load()
        note.loadModifiedLocalAt()

        try "from the other Mac".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: url.path)

        XCTAssertTrue(note.invalidateIfChangedOnDisk())
        await note.ensureContentLoadedAsync()
        XCTAssertEqual(note.content.string, "from the other Mac")
        XCTAssertFalse(note.invalidateIfChangedOnDisk(), "the reread records the new modification date")
    }

    @MainActor
    func testResidentNoteInvalidatesWhenReplacedWithBackdatedTimestamp() async throws {
        let url = tempDir.appendingPathComponent("backdated.md")
        try "initial".write(to: url, atomically: true, encoding: .utf8)
        let project = Project(url: tempDir, label: "test", isRoot: true)
        let note = Note(url: url, with: project)
        note.load()
        note.loadModifiedLocalAt()

        // Atomic replacement with an older mtime (e.g. git checkout / iCloud restore)
        // still changes inode and size in FileStamp.
        try "restored older content".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-120)], ofItemAtPath: url.path)

        XCTAssertTrue(note.invalidateIfChangedOnDisk())
        await note.ensureContentLoadedAsync()
        XCTAssertEqual(note.content.string, "restored older content")
        XCTAssertFalse(note.invalidateIfChangedOnDisk())
    }

    @MainActor
    func testExternalReloadBacksUpFailedSaveEditsAndClearsDirtyFlagWhenNoteIsNotActive() throws {
        let storageDir = tempDir.appendingPathComponent("lib-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: storageDir, withIntermediateDirectories: true)
        let noteURL = storageDir.appendingPathComponent("offline-conflict.md")
        try "initial".write(to: noteURL, atomically: true, encoding: .utf8)

        let project = Project(url: storageDir, label: "lib", isRoot: true, isDefault: true)
        let storage = Storage(loadsLibrary: false)
        _ = storage.add(project: project)
        defer { storage.removeBy(project: project) }
        let note = Note(url: noteURL, with: project)
        note.sharedStorage = storage
        note.load()
        note.loadModifiedLocalAt()
        storage.add(note)

        let reported = expectation(description: "failed write reported")
        let previousWriteFailure = Note.showWriteFailure
        Note.showWriteFailure = { _ in reported.fulfill() }
        defer { Note.showWriteFailure = previousWriteFailure }

        // Queue a local edit, then make the directory read-only so flush fails:
        // hasPendingSave becomes false while needsSave remains true.
        note.save(content: NSMutableAttributedString(string: "unsaved local draft"))
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: storageDir.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: storageDir.path) }
        XCTAssertFalse(note.flushPendingSave(globalStorage: false))
        wait(for: [reported], timeout: 1.0)
        XCTAssertFalse(note.hasPendingSave)
        XCTAssertTrue(note.needsSave)

        // Restore write permissions and simulate another device writing to disk while
        // this note is NOT the active editor buffer owner.
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: storageDir.path)
        try "synced from iPhone".write(to: noteURL, atomically: true, encoding: .utf8)

        let previousActive = EditTextView.note
        EditTextView.note = nil
        defer { EditTextView.note = previousActive }

        let host = FileEventHostStub()
        let manager = FileSystemEventManager(storage: storage, delegate: host)
        manager.recheckNote(note)

        XCTAssertEqual(note.content.string, "synced from iPhone")
        XCTAssertFalse(note.needsSave, "adopting disk content must clear stale dirty flag")

        let conflictsDir = storageDir.appendingPathComponent(FileSystemEventManager.conflictsFolderName, isDirectory: true)
        let backups = (try? FileManager.default.contentsOfDirectory(at: conflictsDir, includingPropertiesForKeys: nil)) ?? []
        let backedUpTexts = backups.compactMap { try? String(contentsOf: $0, encoding: .utf8) }
        XCTAssertTrue(backedUpTexts.contains("unsaved local draft"), "unsaved failed-save text must be backed up before reload")
    }

    @MainActor
    func testLocalEditsWinOverAReloadUntilSaved() throws {
        let url = tempDir.appendingPathComponent("editing.md")
        try "old".write(to: url, atomically: true, encoding: .utf8)
        let project = Project(url: tempDir, label: "test", isRoot: true)
        let note = Note(url: url, with: project)
        note.load()
        note.loadModifiedLocalAt()
        note.save(content: NSMutableAttributedString(string: "typed here"))

        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: url.path)

        XCTAssertFalse(note.invalidateIfChangedOnDisk(), "a pending local edit is never replaced by a silent reload")
        XCTAssertEqual(note.content.string, "typed here")
    }

    /// Reload from Disk must not be undone by the save that was still
    /// waiting when it ran.
    @MainActor
    func testReloadDropsTheSaveThatWasStillWaiting() async throws {
        let url = tempDir.appendingPathComponent("reload.md")
        try "on disk".write(to: url, atomically: true, encoding: .utf8)
        let project = Project(url: tempDir, label: "test", isRoot: true)
        let note = Note(url: url, with: project)
        note.load()
        note.save(content: NSMutableAttributedString(string: "stale buffer"))
        XCTAssertTrue(note.needsSave)

        note.discardPendingSave()
        note.forceReload()
        // Let the debounce timer fire on its own: it holds the text from when
        // it was queued, so a flush (which writes current content) hides it.
        try await Task.sleep(nanoseconds: 2_000_000_000)

        XCTAssertFalse(note.needsSave)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "on disk")
        XCTAssertEqual(note.content.string, "on disk")
    }

    /// History is filed by path; a rename or move must take it along.
    @MainActor
    func testVersionHistoryFollowsTheNoteToItsNewPath() async throws {
        let oldURL = tempDir.appendingPathComponent("before-\(UUID().uuidString).md")
        let newURL = tempDir.appendingPathComponent("after-\(UUID().uuidString).md")
        try "first draft".write(to: oldURL, atomically: true, encoding: .utf8)
        let project = Project(url: tempDir, label: "test", isRoot: true)
        let note = Note(url: oldURL, with: project)
        note.load()
        let manager = NoteVersionManager.shared
        manager.saveVersionIfNeeded(for: note, force: true)
        manager.waitForPendingWork()
        XCTAssertTrue(manager.hasVersions(for: note))

        try FileManager.default.moveItem(at: oldURL, to: newURL)
        note.overwrite(url: newURL)
        manager.waitForPendingWork()

        XCTAssertTrue(manager.hasVersions(for: note), "the history moved with the note")
        let stale = Note(url: oldURL, with: project)
        XCTAssertFalse(manager.hasVersions(for: stale), "nothing is left under the old path")
        manager.removeVersions(for: note)
        manager.waitForPendingWork()
    }

    /// Deleting files the history under the Trash path; undoing the delete
    /// must bring it back, or the restored note shows none.
    @MainActor
    func testUndoingADeleteBringsTheHistoryBack() throws {
        let original = tempDir.appendingPathComponent("kept-\(UUID().uuidString).md")
        let trashed = tempDir.appendingPathComponent("trashed-\(UUID().uuidString).md")
        try "draft".write(to: trashed, atomically: true, encoding: .utf8)
        let project = Project(url: tempDir, label: "test", isRoot: true)
        let inTrash = Note(url: trashed, with: project)
        inTrash.load()
        let manager = NoteVersionManager.shared
        manager.saveVersionIfNeeded(for: inTrash, force: true)
        manager.waitForPendingWork()
        XCTAssertTrue(manager.hasVersions(for: inTrash))

        let table = NotesTableView(frame: .zero)
        table.storage = Storage(loadsLibrary: false)
        table.unDelete(TrashReturn([trashed: original]))
        manager.waitForPendingWork()

        let restored = Note(url: original, with: project)
        XCTAssertTrue(manager.hasVersions(for: restored), "the history came back with the note")
        XCTAssertFalse(manager.hasVersions(for: inTrash), "nothing is left under the Trash path")
        manager.removeVersions(for: restored)
        manager.waitForPendingWork()
    }

    /// Two notes' histories, one at each path, with one version each whose
    /// file names are made to clash, as two saves in the same second do.
    private struct ClashingHistories {
        let oldURL: URL
        let newURL: URL
        let moving: Note
        let staying: Note
    }

    @MainActor
    private func clashingHistories(moving: String, staying: String) throws -> ClashingHistories {
        let project = Project(url: tempDir, label: "test", isRoot: true)
        let oldURL = tempDir.appendingPathComponent("old-\(UUID().uuidString).md")
        let newURL = tempDir.appendingPathComponent("new-\(UUID().uuidString).md")
        try moving.write(to: oldURL, atomically: true, encoding: .utf8)
        try staying.write(to: newURL, atomically: true, encoding: .utf8)
        let movingNote = Note(url: oldURL, with: project)
        let stayingNote = Note(url: newURL, with: project)
        movingNote.load()
        stayingNote.load()
        let manager = NoteVersionManager.shared
        manager.saveVersionIfNeeded(for: movingNote, force: true)
        manager.saveVersionIfNeeded(for: stayingNote, force: true)
        manager.waitForPendingWork()
        let movingFile = try XCTUnwrap(manager.versions(for: movingNote).first?.url)
        let stayingFile = try XCTUnwrap(manager.versions(for: stayingNote).first?.url)
        let clash = stayingFile.deletingLastPathComponent().appendingPathComponent(movingFile.lastPathComponent)
        if clash != stayingFile { try FileManager.default.moveItem(at: stayingFile, to: clash) }
        return ClashingHistories(oldURL: oldURL, newURL: newURL, moving: movingNote, staying: stayingNote)
    }

    @MainActor
    private func versionTexts(of note: Note) -> [String] {
        NoteVersionManager.shared.versions(for: note).compactMap { try? String(contentsOf: $0.url, encoding: .utf8) }
    }

    /// Moving a history onto a path that has one merges the two. A version
    /// whose file name was taken there was deleted with the source folder,
    /// then (audit 2026-11-24) left under the old path, where the next note
    /// made there would inherit it. It joins the new history under the
    /// next free name instead.
    @MainActor
    func testAVersionWhoseNameIsTakenJoinsTheNewHistory() throws {
        let fixture = try clashingHistories(moving: "the moving note", staying: "the note already there")
        let manager = NoteVersionManager.shared
        defer {
            manager.removeVersions(for: fixture.moving)
            manager.removeVersions(for: fixture.staying)
            manager.waitForPendingWork()
        }

        manager.moveVersions(from: fixture.oldURL, to: fixture.newURL)
        manager.waitForPendingWork()

        let texts = versionTexts(of: fixture.staying)
        XCTAssertEqual(Set(texts), ["the moving note", "the note already there"], "both versions are in the new history")
        XCTAssertTrue(manager.versions(for: fixture.staying).allSatisfy { NoteVersionFiles.isVersionFileName($0.url.lastPathComponent) })
        XCTAssertFalse(manager.hasVersions(for: fixture.moving), "nothing is left for a new note at the old path")
    }

    /// A version already in the new history byte for byte is a duplicate,
    /// so the source copy goes and the old folder with it.
    @MainActor
    func testAnIdenticalVersionIsNotKeptTwice() throws {
        let fixture = try clashingHistories(moving: "the same text", staying: "the same text")
        let manager = NoteVersionManager.shared
        defer {
            manager.removeVersions(for: fixture.moving)
            manager.removeVersions(for: fixture.staying)
            manager.waitForPendingWork()
        }

        manager.moveVersions(from: fixture.oldURL, to: fixture.newURL)
        manager.waitForPendingWork()

        XCTAssertEqual(versionTexts(of: fixture.staying), ["the same text"])
        XCTAssertFalse(manager.hasVersions(for: fixture.moving), "the old folder is gone")
    }

    /// A file that is no version (Finder's `.DS_Store`) in both folders
    /// could not move, and kept the old folder forever.
    @MainActor
    func testAFileThatIsNoVersionDoesNotHoldTheOldHistoryBack() throws {
        let fixture = try clashingHistories(moving: "the moving note", staying: "the note already there")
        let manager = NoteVersionManager.shared
        defer {
            manager.removeVersions(for: fixture.moving)
            manager.removeVersions(for: fixture.staying)
            manager.waitForPendingWork()
        }
        let oldFolder = try XCTUnwrap(manager.versions(for: fixture.moving).first?.url.deletingLastPathComponent())
        let newFolder = try XCTUnwrap(manager.versions(for: fixture.staying).first?.url.deletingLastPathComponent())
        try Data([1]).write(to: oldFolder.appendingPathComponent(".DS_Store"))
        try Data([2]).write(to: newFolder.appendingPathComponent(".DS_Store"))

        manager.moveVersions(from: fixture.oldURL, to: fixture.newURL)
        manager.waitForPendingWork()

        XCTAssertEqual(Set(versionTexts(of: fixture.staying)), ["the moving note", "the note already there"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: oldFolder.path), "the old folder is gone")
        XCTAssertEqual(try Data(contentsOf: newFolder.appendingPathComponent(".DS_Store")), Data([2]), "the new folder's own file is left")
    }

    /// The old folder used to go recursively once its versions left, taking
    /// a file someone put there with it; only Finder's `.DS_Store` goes now.
    @MainActor
    func testTheOldHistoryFolderKeepsAFileThatIsNoVersion() throws {
        let fixture = try clashingHistories(moving: "the moving note", staying: "the note already there")
        let manager = NoteVersionManager.shared
        let oldFolder = try XCTUnwrap(manager.versions(for: fixture.moving).first?.url.deletingLastPathComponent())
        defer {
            manager.removeVersions(for: fixture.moving)
            manager.removeVersions(for: fixture.staying)
            manager.waitForPendingWork()
            try? FileManager.default.removeItem(at: oldFolder)
        }
        try "mine".write(to: oldFolder.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)

        manager.moveVersions(from: fixture.oldURL, to: fixture.newURL)
        manager.waitForPendingWork()

        XCTAssertEqual(Set(versionTexts(of: fixture.staying)), ["the moving note", "the note already there"])
        XCTAssertEqual(try? String(contentsOf: oldFolder.appendingPathComponent("notes.txt"), encoding: .utf8), "mine")
    }

    /// A version merged in from a rename can sit on the coming seconds; a
    /// save in one of them wrote over it, and pruning counted and removed
    /// `.DS_Store` as if it were a version.
    @MainActor
    func testASaveTakesTheNextFreeSecondAndPruningKeepsOtherFiles() throws {
        let url = tempDir.appendingPathComponent("busy-\(UUID().uuidString).md")
        try "first".write(to: url, atomically: true, encoding: .utf8)
        let note = Note(url: url, with: Project(url: tempDir, label: "test", isRoot: true))
        note.load()
        let manager = NoteVersionManager.shared
        defer {
            manager.removeVersions(for: note)
            manager.waitForPendingWork()
        }
        manager.saveVersionIfNeeded(for: note, force: true)
        manager.waitForPendingWork()
        let folder = try XCTUnwrap(manager.versions(for: note).first?.url.deletingLastPathComponent())
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd'T'HH-mm-ss'Z'"
        fmt.timeZone = TimeZone(secondsFromGMT: 0)
        fmt.locale = Locale(identifier: "en_US_POSIX")
        let now = Date()
        var merged: [URL: String] = [:]
        for second in 0..<5 {
            let file = folder.appendingPathComponent(fmt.string(from: now.addingTimeInterval(Double(second))) + ".md")
            try? FileManager.default.removeItem(at: file)
            try "merged \(second)".write(to: file, atomically: true, encoding: .utf8)
            merged[file] = "merged \(second)"
        }
        for older in 1...16 {
            try "older \(older)".write(
                to: folder.appendingPathComponent(fmt.string(from: now.addingTimeInterval(Double(-3600 * older))) + ".md"),
                atomically: true, encoding: .utf8)
        }
        try Data([1]).write(to: folder.appendingPathComponent(".DS_Store"))

        note.content = NSMutableAttributedString(string: "second")
        manager.saveVersionIfNeeded(for: note, force: true)
        manager.waitForPendingWork()

        for (file, text) in merged {
            XCTAssertEqual(try? String(contentsOf: file, encoding: .utf8), text, "\(file.lastPathComponent) was written over")
        }
        XCTAssertTrue(versionTexts(of: note).contains("second"))
        XCTAssertEqual(manager.versions(for: note).count, 20)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent(".DS_Store").path), "pruning removed .DS_Store")
    }

    /// Undoing a delete dropped the note from storage before moving it back,
    /// so a move that failed hid it from the Trash list until a reload.
    @MainActor
    func testFailedUndeleteKeepsTheNoteInTheTrash() throws {
        let trashed = tempDir.appendingPathComponent("in-trash.md")
        let occupied = tempDir.appendingPathComponent("occupied.md")
        try "trashed".write(to: trashed, atomically: true, encoding: .utf8)
        try "someone else".write(to: occupied, atomically: true, encoding: .utf8)
        let project = Project(url: tempDir, label: "Trash", isTrash: true)
        let storage = Storage(loadsLibrary: false)
        let note = Note(url: trashed, with: project)
        note.sharedStorage = storage
        storage.add(note)

        let table = NotesTableView(frame: .zero)
        table.storage = storage
        XCTAssertEqual(table.unDelete(TrashReturn([trashed: occupied])), 1, "the failure is counted for the toast")

        XCTAssertTrue(storage.noteList.contains { $0 === note }, "a restore that failed leaves the note listed")
        XCTAssertEqual(try String(contentsOf: occupied, encoding: .utf8), "someone else")
        XCTAssertTrue(FileManager.default.fileExists(atPath: trashed.path))
    }

    /// The Trash is shared with the iPhone: after it was emptied there and
    /// another note of the same name was deleted into it, Undo on the Mac
    /// moved that other note into the first note's folder.
    @MainActor
    func testUndoLeavesAFileThatReplacedTheTrashedNote() throws {
        let trashed = tempDir.appendingPathComponent("same-name.md")
        let original = tempDir.appendingPathComponent("restored-\(UUID().uuidString).md")
        try "deleted on the Mac".write(to: trashed, atomically: false, encoding: .utf8)
        let way = TrashReturn([trashed: original])
        try FileManager.default.removeItem(at: trashed)
        try "deleted on the iPhone".write(to: trashed, atomically: false, encoding: .utf8)

        let table = NotesTableView(frame: .zero)
        table.storage = Storage(loadsLibrary: false)
        XCTAssertEqual(table.unDelete(way), 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: original.path), "a different note is not moved back")
        XCTAssertEqual(try String(contentsOf: trashed, encoding: .utf8), "deleted on the iPhone")
    }

    @MainActor
    func testMissingFileIsNotAFailedLoad() {
        let url = tempDir.appendingPathComponent("not-yet-written.md")
        let project = Project(url: tempDir, label: "test", isRoot: true)
        let note = Note(url: url, with: project)
        note.load()
        XCTAssertFalse(note.loadFailed, "a note whose file does not exist yet must stay writable")
    }

    /// A note removed outside MiaoYan but still listed refused every save
    /// with only a diagnostics entry, so typing into it vanished silently.
    /// The first refusal tells the user; a later successful write re-arms it.
    @MainActor
    func testRefusedSaveOfAMissingFileIsAnnounced() throws {
        let url = tempDir.appendingPathComponent("removed-outside.md")
        try "original".write(to: url, atomically: true, encoding: .utf8)
        let project = Project(url: tempDir, label: "test", isRoot: true)
        let note = Note(url: url, with: project)
        note.load()
        try FileManager.default.removeItem(at: url)
        let previous = Note.showFailure
        defer { Note.showFailure = previous }
        let notices = NoticeBox()
        Note.showFailure = { message in
            guard notices.windowUp else { return false }
            notices.shown.append(message)
            return true
        }

        note.save(content: NSMutableAttributedString(string: "typed"))
        XCTAssertFalse(note.flushPendingSave(globalStorage: false))
        XCTAssertFalse(note.announcedMissingFile, "with no window to show it, the next refusal still tries")
        notices.windowUp = true
        note.save(content: NSMutableAttributedString(string: "typed more"))
        XCTAssertFalse(note.flushPendingSave(globalStorage: false))
        XCTAssertEqual(notices.shown, [I18n.str("This note no longer exists on disk, so edits are not saved")], "the refused save is shown, not only logged")
        XCTAssertTrue(note.announcedMissingFile)
        note.save(content: NSMutableAttributedString(string: "and more"))
        XCTAssertFalse(note.flushPendingSave(globalStorage: false))
        XCTAssertEqual(notices.shown.count, 1, "said once, not on every keystroke")
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "the note is not recreated")

        try "back".write(to: url, atomically: true, encoding: .utf8)
        note.save(content: NSMutableAttributedString(string: "typed again"))
        XCTAssertTrue(note.flushPendingSave(globalStorage: false))
        XCTAssertFalse(note.announcedMissingFile, "a successful write re-arms the notice")
    }

    @MainActor
    func testExternallyRemovedNoteCannotBeRecreatedByPendingSave() async throws {
        let url = tempDir.appendingPathComponent("externally-removed.md")
        try "original".write(to: url, atomically: true, encoding: .utf8)

        let project = Project(url: tempDir, label: "test", isRoot: true)
        let storage = Storage()
        let note = Note(url: url, with: project)
        note.sharedStorage = storage
        storage.add(note)

        note.save(attributed: NSAttributedString(string: "pending edit"))
        try FileManager.default.removeItem(at: url)
        storage.removeNotes(notes: [note], fsRemove: false) { _ in }

        let debounceFinished = expectation(description: "debounced save window elapsed")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.7) {
            debounceFinished.fulfill()
        }
        await fulfillment(of: [debounceFinished], timeout: 2.5)

        XCTAssertFalse(
            FileManager.default.fileExists(atPath: url.path),
            "a pending save must not recreate a note after the watcher removed it")
        XCTAssertFalse(
            storage.noteList.contains(where: { $0 === note }),
            "a retired note must not add itself back to Storage")
    }

    @MainActor
    func testAtomicSwapRefusesMissingDestination() throws {
        let noteURL = tempDir.appendingPathComponent("missing-during-save.md")
        let replacementURL = tempDir.appendingPathComponent("replacement.md")
        try "original".write(to: noteURL, atomically: true, encoding: .utf8)
        try "replacement".write(to: replacementURL, atomically: true, encoding: .utf8)
        try FileManager.default.removeItem(at: noteURL)

        XCTAssertThrowsError(
            try Note.swapExistingFile(at: noteURL, with: replacementURL)
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: noteURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: replacementURL.path))
    }

    @MainActor
    func testMissingLoadedNoteCannotBeRecreatedBeforeWatcherRetiresIt() async throws {
        let url = tempDir.appendingPathComponent("missing-before-watcher.md")
        let quarantineURL = tempDir.appendingPathComponent("quarantined.md")
        try "original".write(to: url, atomically: true, encoding: .utf8)

        let project = Project(url: tempDir, label: "test", isRoot: true)
        let note = Note(url: url, with: project)
        note.save(attributed: NSAttributedString(string: "pending edit"))
        try FileManager.default.moveItem(at: url, to: quarantineURL)

        let debounceFinished = expectation(description: "debounced save window elapsed")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.7) {
            debounceFinished.fulfill()
        }
        await fulfillment(of: [debounceFinished], timeout: 2.5)

        XCTAssertFalse(
            FileManager.default.fileExists(atPath: url.path),
            "a save sink must fail closed while the watcher is still processing a missing file")
        XCTAssertTrue(note.needsSave, "the unsaved edit remains retryable if the file returns")
        XCTAssertFalse(note.flushPendingSave(globalStorage: false))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    /// A note deleted or renamed in Finder, git or a sync client stayed
    /// listed: the watcher read the type of a path that was gone, got nothing
    /// and dropped every removal and rename before handling it.
    @MainActor
    func testNoteDeletedOrRenamedOutsideMiaoYanLeavesTheList() async throws {
        let deletedURL = tempDir.appendingPathComponent("deleted-in-finder.md")
        let renamedURL = tempDir.appendingPathComponent("renamed-in-finder.md")
        let newNameURL = tempDir.appendingPathComponent("new-name.md")
        try "deleted".write(to: deletedURL, atomically: true, encoding: .utf8)
        try "renamed".write(to: renamedURL, atomically: true, encoding: .utf8)

        let storage = Storage(loadsLibrary: false)
        let project = Project(url: tempDir, label: "test", isRoot: true, isDefault: true)
        _ = storage.add(project: project)
        defer { storage.removeBy(project: project) }
        let deleted = Note(url: deletedURL, with: project)
        let renamed = Note(url: renamedURL, with: project)
        for note in [deleted, renamed] {
            note.sharedStorage = storage
            note.load()
            storage.add(note)
        }

        let host = FileEventHostStub()
        let removed = expectation(description: "the window drops both rows")
        removed.expectedFulfillmentCount = 2
        host.onRemove = { _ in removed.fulfill() }
        let manager = FileSystemEventManager(storage: storage, delegate: host)

        try FileManager.default.removeItem(at: deletedURL)
        try FileManager.default.moveItem(at: renamedURL, to: newNameURL)
        // FSEvents names the disk path, /private/var for the temporary folder.
        func diskPath(_ url: URL) -> String { url.path.hasPrefix("/var/") ? "/private" + url.path : url.path }
        let file = UInt32(kFSEventStreamEventFlagItemIsFile)
        manager.handleFileSystemEvent(FileWatcherEvent(1, diskPath(deletedURL), file | UInt32(kFSEventStreamEventFlagItemRemoved)))
        manager.handleFileSystemEvent(FileWatcherEvent(2, diskPath(renamedURL), file | UInt32(kFSEventStreamEventFlagItemRenamed)))
        manager.handleFileSystemEvent(FileWatcherEvent(3, diskPath(newNameURL), file | UInt32(kFSEventStreamEventFlagItemRenamed)))

        XCTAssertFalse(storage.noteList.contains { $0 === deleted }, "a note deleted outside MiaoYan leaves storage")
        XCTAssertFalse(storage.noteList.contains { $0 === renamed }, "the old name of a renamed note leaves storage")
        XCTAssertNotNil(storage.getBy(url: newNameURL), "the new name is listed")
        await fulfillment(of: [removed], timeout: 2)

        deleted.save(attributed: NSAttributedString(string: "typed into the stale row"))
        XCTAssertFalse(deleted.flushPendingSave(globalStorage: false), "the removed note is retired")
        XCTAssertFalse(FileManager.default.fileExists(atPath: deletedURL.path))
    }

    /// A pull brings many files, one event each: the list and the sidebar
    /// are told once, and no note is read on the main thread for it.
    @MainActor
    func testManyNewFilesAreShownTogetherWithoutBeingRead() async throws {
        let folder = tempDir.resolvingSymlinksInPath()
        let storage = Storage(loadsLibrary: false)
        let project = Project(url: folder, label: "test", isRoot: true, isDefault: true)
        _ = storage.add(project: project)
        defer { storage.removeBy(project: project) }
        let host = FileEventHostStub()
        var sidebarReloads = 0
        let shown = expectation(description: "the sidebar reloads")
        shown.assertForOverFulfill = false
        host.onReloadSidebar = {
            sidebarReloads += 1
            shown.fulfill()
        }
        let manager = FileSystemEventManager(storage: storage, delegate: host)
        let created = UInt32(kFSEventStreamEventFlagItemIsFile) | UInt32(kFSEventStreamEventFlagItemCreated)
        let index = AppEnvironment.current.wikilinkIndex
        _ = index.indexedTitleKeys
        let before = index.derivedRebuilds
        for number in 1...25 {
            let url = folder.appendingPathComponent("Pulled \(number).md")
            try "See [[Pulled \(number + 1)]].".write(to: url, atomically: true, encoding: .utf8)
            manager.handleFileSystemEvent(FileWatcherEvent(1, url.path, created))
        }
        XCTAssertEqual(storage.noteList.count, 25, "listed at once, for the next event to find")
        await fulfillment(of: [shown], timeout: 2)
        await index.waitForArrivals()

        XCTAssertEqual(host.inserts.map(\.count), [25])
        XCTAssertEqual(sidebarReloads, 1)
        XCTAssertFalse(storage.noteList.contains(where: \.isContentLoaded))
        XCTAssertEqual(index.getBacklinks(for: "Pulled 2"), ["Pulled 1"])
        XCTAssertEqual(index.derivedRebuilds - before, 1)

        // Changed on disk while closed, its links are read again.
        let first = try XCTUnwrap(storage.getBy(url: folder.appendingPathComponent("Pulled 1.md")))
        try "See [[Elsewhere]].".write(to: first.url, atomically: true, encoding: .utf8)
        manager.recheckNote(first)
        await index.waitForArrivals()
        XCTAssertEqual(index.getBacklinks(for: "Elsewhere"), ["Pulled 1"])
        XCTAssertFalse(first.isContentLoaded)
    }

    /// iCloud keeps one version when two devices wrote at once; the Mac
    /// showed no trace of the other. Each is copied into history once.
    @MainActor
    func testConflictVersionsAreCopiedIntoHistoryOnce() async throws {
        let (note, _) = try loadedNote("conflicted-\(UUID().uuidString).md", "this Mac")
        let manager = NoteVersionManager.shared
        defer {
            manager.removeVersions(for: note)
            manager.waitForPendingWork()
        }
        let unreadable = Set(["iPad|2"])
        func list(_ ids: [String], offline: Set<String> = []) -> @Sendable (URL) -> [NoteVersionManager.ConflictVersion] {
            { _ in ids.map { id in .init(id: id, text: { offline.contains(id) ? nil : "from \(id)" }) } }
        }

        let first = await manager.keepConflictVersions(of: note.url, list: list(["iPhone|1", "iPad|2"], offline: unreadable))
        XCTAssertEqual(first, 1)
        XCTAssertEqual(versionTexts(of: note), ["from iPhone|1"])
        let second = await manager.keepConflictVersions(of: note.url, list: list(["iPhone|1", "iPad|2"]))
        XCTAssertEqual(second, 1, "one that could not be read is tried on the next open")
        let again = await manager.keepConflictVersions(of: note.url, list: list(["iPhone|1", "iPad|2"]))
        XCTAssertEqual(again, 0)

        // A rename takes the history along, and what was copied with it.
        let renamed = note.url.deletingLastPathComponent().appendingPathComponent("renamed-\(UUID().uuidString).md")
        XCTAssertTrue(note.move(to: renamed))
        let afterRename = await manager.keepConflictVersions(of: renamed, list: list(["iPhone|1", "iPad|2", "Mac|3"]))
        XCTAssertEqual(afterRename, 1)
        XCTAssertEqual(Set(versionTexts(of: note)), ["from iPhone|1", "from iPad|2", "from Mac|3"])
        XCTAssertTrue(NoteVersionManager.unresolvedVersions(of: renamed).isEmpty, "a file with no conflict has none")
    }

    /// Each typing pause asks the watcher to re-check the open note; while
    /// its save was pending every request started its own delayed re-check,
    /// each ending in a main-thread read of the file.
    @MainActor
    func testTypingPausesShareOneDeferredDiskRecheck() async throws {
        let url = tempDir.appendingPathComponent("typing.md")
        try "start".write(to: url, atomically: true, encoding: .utf8)
        let storage = Storage(loadsLibrary: false)
        let project = Project(url: tempDir, label: "test", isRoot: true, isDefault: true)
        _ = storage.add(project: project)
        defer { storage.removeBy(project: project) }
        let note = Note(url: url, with: project)
        note.sharedStorage = storage
        note.load()
        storage.add(note)
        let host = FileEventHostStub()
        let manager = FileSystemEventManager(storage: storage, delegate: host)

        note.save(attributed: NSAttributedString(string: "typed"))
        XCTAssertTrue(note.hasPendingSave)
        for _ in 0..<5 { manager.recheckNote(note) }
        XCTAssertTrue(note.flushPendingSave(globalStorage: false))

        let elapsed = expectation(description: "the deferred re-check window elapsed")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.9) { elapsed.fulfill() }
        await fulfillment(of: [elapsed], timeout: 3)
        XCTAssertEqual(manager.deferredRecheckRuns, 1, "five requests while saving run one re-check")
    }

    /// A note opened while a rename's link pass ran differed from the file
    /// the pass had just written, and the watcher backed it up as a conflict
    /// with "Changed on disk"; the pass's own edit is no conflict.
    @MainActor
    func testARenamesLinkPassIsNotTakenForAConflict() async throws {
        let url = tempDir.appendingPathComponent("linking.md")
        try "Read [[Old]].".write(to: url, atomically: true, encoding: .utf8)
        let storage = Storage(loadsLibrary: false)
        let project = Project(url: tempDir, label: "test", isRoot: true, isDefault: true)
        _ = storage.add(project: project)
        defer { storage.removeBy(project: project) }
        let note = Note(url: url, with: project)
        note.sharedStorage = storage
        note.load()
        storage.add(note)
        let previous = EditTextView.note
        EditTextView.note = note
        defer { EditTextView.note = previous }
        let host = FileEventHostStub()
        host.buffer = (note, "Read [[Old]].")
        let manager = FileSystemEventManager(storage: storage, delegate: host)

        let gate = AsyncStream<Void>.makeStream()
        storage.pendingWikilinkRewrite = Task { for await _ in gate.stream {} }
        storage.pendingWikilinkRenames = [.init(from: "Old", to: "New", titleKeys: [])]
        defer {
            gate.continuation.finish()
            storage.pendingWikilinkRewrite = nil
            storage.pendingWikilinkRenames = []
        }
        try "Read [[New]].".write(to: url, atomically: true, encoding: .utf8)
        manager.recheckNote(note)
        XCTAssertEqual(host.toasts, [], "the pass's edit is no conflict")
        XCTAssertEqual(note.content.string, "Read [[Old]].", "adoptRewrittenNotes brings the edit in")

        // Another device's edit during the pass is not the pass's write: it
        // is taken at once, with the open text backed up, not left for a
        // save to write over.
        try "Rewritten elsewhere.".write(to: url, atomically: true, encoding: .utf8)
        manager.recheckNote(note)
        XCTAssertEqual(note.content.string, "Rewritten elsewhere.")
        XCTAssertEqual(host.toasts.count, 1, "the open text was backed up")
    }

    /// The versions kept in the conflicts folder.
    @MainActor
    private func conflictBackups() -> [String] {
        let folder = tempDir.appendingPathComponent(FileSystemEventManager.conflictsFolderName)
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { try? String(contentsOf: $0, encoding: .utf8) }
    }

    /// A loaded note in its own storage, with the failure toasts captured.
    @MainActor
    private func loadedNote(_ name: String, _ text: String) throws -> (note: Note, shown: () -> [String]) {
        let url = tempDir.appendingPathComponent(name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        let storage = Storage(loadsLibrary: false)
        let project = Project(url: tempDir, label: "test", isRoot: true, isDefault: true)
        _ = storage.add(project: project)
        let note = Note(url: url, with: project)
        note.sharedStorage = storage
        note.load()
        storage.add(note)
        var shown: [String] = []
        let previous = Note.showFailure
        Note.showFailure = {
            shown.append($0)
            return true
        }
        addTeardownBlock { @MainActor in
            Note.showFailure = previous
            storage.removeBy(project: project)
        }
        return (note, { shown })
    }

    /// Another device's edit landing while a save waits was written over by
    /// that save with nothing kept. The save keeps it as a backup first.
    @MainActor
    func testAnOutsideEditIsNotWrittenOverByAWaitingSave() throws {
        let (note, shown) = try loadedNote("waiting.md", "start")
        note.save(attributed: NSAttributedString(string: "typed here"))
        try "written on the phone".write(to: note.url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: note.url.path)
        XCTAssertTrue(note.flushPendingSave(globalStorage: false))
        XCTAssertEqual(try String(contentsOf: note.url, encoding: .utf8), "typed here")
        XCTAssertEqual(conflictBackups(), ["written on the phone"])
        XCTAssertEqual(shown().count, 1)
    }

    /// A rename on another Mac rewrites a note's links and puts its old date
    /// back, so the date alone would miss it; this app's own earlier save is
    /// no change made elsewhere.
    @MainActor
    func testAnOutsideEditKeepingItsDateIsNotWrittenOverByAWaitingSave() throws {
        let (note, shown) = try loadedNote("dated.md", "See [[Old]].")
        note.save(attributed: NSAttributedString(string: "See [[Old]]. More"))
        XCTAssertTrue(note.flushPendingSave(globalStorage: false))
        note.save(attributed: NSAttributedString(string: "See [[Old]]. More typing"))
        XCTAssertTrue(note.flushPendingSave(globalStorage: false))
        XCTAssertEqual(conflictBackups(), [], "this app's own writes are no conflict")
        // The date this app's last save left, put back by the other Mac,
        // on a file of the same size.
        let saved = try XCTUnwrap(try FileManager.default.attributesOfItem(atPath: note.url.path)[.modificationDate] as? Date)

        try "See [[New]]. More typing".write(to: note.url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: saved], ofItemAtPath: note.url.path)
        note.save(attributed: NSAttributedString(string: "See [[Old]]. More typing, then more"))
        XCTAssertTrue(note.flushPendingSave(globalStorage: false))
        XCTAssertEqual(conflictBackups(), ["See [[New]]. More typing"])
        XCTAssertEqual(shown().count, 1)
    }

    /// A save that keeps failing kept the same outside version again on
    /// every retry, a backup and a toast each time.
    @MainActor
    func testASaveThatKeepsFailingKeepsTheOutsideVersionOnce() throws {
        let (note, _) = try loadedNote("locked.md", "start")
        let conflicts = tempDir.appendingPathComponent(FileSystemEventManager.conflictsFolderName)
        try FileManager.default.createDirectory(at: conflicts, withIntermediateDirectories: true)
        try "written on the phone".write(to: note.url, atomically: true, encoding: .utf8)
        // The failure is reported from a task after the save; waited for
        // here, or the real alert opens once the test has put it back.
        let reported = expectation(description: "the failed save is reported")
        reported.assertForOverFulfill = false
        let previous = Note.showWriteFailure
        Note.showWriteFailure = { _ in reported.fulfill() }
        defer { Note.showWriteFailure = previous }
        // The folder refuses the save's new file, as a full disk would.
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: tempDir.path)
        for text in ["typed", "typed more", "typed even more"] {
            note.save(attributed: NSAttributedString(string: text))
            _ = note.flushPendingSave(globalStorage: false)
        }
        wait(for: [reported], timeout: 2)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tempDir.path)
        XCTAssertEqual(try String(contentsOf: note.url, encoding: .utf8), "written on the phone", "the saves did fail")
        XCTAssertEqual(conflictBackups(), ["written on the phone"])
        // Writable again, the next save lands with nothing kept twice, and no
        // unsaved text is left for the test host to hold on to at exit.
        note.save(attributed: NSAttributedString(string: "typed at last"))
        XCTAssertTrue(note.flushPendingSave(globalStorage: false))
        XCTAssertEqual(try String(contentsOf: note.url, encoding: .utf8), "typed at last")
        XCTAssertEqual(conflictBackups().count, 1)
    }

    /// With no backup folder the typing is still saved, being the one copy
    /// of its text, and the toast says where the other version went instead
    /// of saying it was backed up.
    @MainActor
    func testAnOutsideEditThatCannotBeBackedUpIsSaidToBeInVersionHistory() throws {
        let (note, shown) = try loadedNote("unkept.md", "start")
        // A file where the backups folder goes, so it cannot be made.
        let blocker = tempDir.appendingPathComponent(FileSystemEventManager.conflictsFolderName)
        try Data().write(to: blocker)
        defer { try? FileManager.default.removeItem(at: blocker) }
        try "written on the phone".write(to: note.url, atomically: true, encoding: .utf8)
        note.save(attributed: NSAttributedString(string: "typed"))
        XCTAssertTrue(note.flushPendingSave(globalStorage: false))
        XCTAssertEqual(try String(contentsOf: note.url, encoding: .utf8), "typed")
        XCTAssertEqual(shown(), [I18n.str("This note changed elsewhere. That version is in version history")])
    }

    /// The same version coming back after a save landed is kept again.
    @MainActor
    func testTheSameOutsideVersionComingBackIsKeptAgain() throws {
        let (note, shown) = try loadedNote("again.md", "start")
        for typed in ["typed", "typed again"] {
            try "written on the phone".write(to: note.url, atomically: true, encoding: .utf8)
            note.save(attributed: NSAttributedString(string: typed))
            XCTAssertTrue(note.flushPendingSave(globalStorage: false))
        }
        XCTAssertEqual(conflictBackups(), ["written on the phone", "written on the phone"])
        XCTAssertEqual(shown().count, 2)
    }

    /// The caret kept in an extended attribute leaves the file as the note
    /// knows it, or every save while typing read the whole note again.
    @MainActor
    func testKeepingTheCaretLeavesTheFileKnown() throws {
        let (note, _) = try loadedNote("caret.md", "start")
        XCTAssertEqual(note.diskState?.stamp, Note.stamp(at: note.url))
        var location = 3
        try note.url.setExtendedAttribute(data: Data(bytes: &location, count: MemoryLayout.size(ofValue: location)), forName: AppIdentifier.cursorKey)
        XCTAssertEqual(note.diskState?.stamp, Note.stamp(at: note.url))
    }

    /// A rename's link pass writing a note opened meanwhile is no change made
    /// elsewhere once its edit is brought in.
    @MainActor
    func testARenamesOwnWriteIsNotKeptAsAnotherVersion() throws {
        let (note, shown) = try loadedNote("linker.md", "Read [[Old]].")
        let storage = note.sharedStorage
        try "Read [[New]].".write(to: note.url, atomically: true, encoding: .utf8)
        storage.adoptRewrittenNotes([(note.url, "Read [[New]].")], from: "Old", to: "New", titleKeys: [], editors: [])
        XCTAssertEqual(note.content.string, "Read [[New]].")
        note.save(attributed: NSAttributedString(string: "Read [[New]]. More"))
        XCTAssertTrue(note.flushPendingSave(globalStorage: false))
        XCTAssertEqual(conflictBackups(), [])
        XCTAssertEqual(shown(), [])
    }

    /// A change from another device moves the note's backlinks with it; the
    /// watcher replaced the text and left the index on the old links.
    @MainActor
    func testAnOutsideEditMovesTheBacklinks() throws {
        let url = tempDir.appendingPathComponent("Linker.md")
        try "See [[Before]].".write(to: url, atomically: true, encoding: .utf8)
        let storage = Storage(loadsLibrary: false)
        let project = Project(url: tempDir, label: "test", isRoot: true, isDefault: true)
        _ = storage.add(project: project)
        defer { storage.removeBy(project: project) }
        let note = Note(url: url, with: project)
        note.sharedStorage = storage
        note.load()
        storage.add(note)
        let index = WikilinkIndex.shared
        defer { index.removeNote(title: note.title) }
        XCTAssertEqual(index.getBacklinks(for: "Before"), ["Linker"])
        let manager = FileSystemEventManager(storage: storage, delegate: FileEventHostStub())

        try "See [[After]].".write(to: url, atomically: true, encoding: .utf8)
        manager.recheckNote(note)
        XCTAssertEqual(note.content.string, "See [[After]].")
        XCTAssertEqual(index.getBacklinks(for: "After"), ["Linker"])
        XCTAssertEqual(index.getBacklinks(for: "Before"), [])
    }

    @MainActor
    func testTrashReconciliationRetiresAFileMissingFromDisk() throws {
        let url = tempDir.appendingPathComponent("missing-trash-note.md")
        let quarantineURL = tempDir.appendingPathComponent("quarantined-trash-note.md")
        try "trash content".write(to: url, atomically: true, encoding: .utf8)

        let project = Project(url: tempDir, label: "Trash", isTrash: true)
        let storage = Storage()
        let note = Note(url: url, with: project)
        note.sharedStorage = storage
        storage.add(note)
        try FileManager.default.moveItem(at: url, to: quarantineURL)

        storage.retireMissingNotes(in: project)

        XCTAssertFalse(storage.noteList.contains(where: { $0 === note }))
        note.save(attributed: NSAttributedString(string: "late editor callback"))
        XCTAssertFalse(note.flushPendingSave(globalStorage: false))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    @MainActor
    func testRemovedTrashMarkerIsHiddenOnlyWhileInsideTrash() throws {
        let url = tempDir.appendingPathComponent("recoverable-system-trash-note.md")
        try "recoverable content".write(to: url, atomically: true, encoding: .utf8)

        let trashProject = Project(url: tempDir, label: "Trash", isTrash: true)
        let regularProject = Project(url: tempDir, label: "Restored")

        XCTAssertFalse(Storage.shouldHideRemovedTrashItem(at: url, in: trashProject))
        try url.setExtendedAttribute(
            data: Data([1]),
            forName: AppIdentifier.removedFromTrashKey)

        XCTAssertTrue(Storage.shouldHideRemovedTrashItem(at: url, in: trashProject))
        XCTAssertFalse(
            Storage.shouldHideRemovedTrashItem(at: url, in: regularProject),
            "Finder recovery into a normal project must make the note visible again")

        let storage = Storage()
        _ = storage.add(project: trashProject)
        XCTAssertNil(
            storage.initNote(url: url),
            "the file watcher must not re-import a marked system Trash item")
        let note = Note(url: url, with: trashProject)
        note.sharedStorage = storage
        storage.add(note)
        storage.retireMissingNotes(in: trashProject)

        XCTAssertFalse(storage.noteList.contains(where: { $0 === note }))
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: url.path),
            "hiding from MiaoYan Trash must preserve Finder recoverability")
        note.save(attributed: NSAttributedString(string: "late callback"))
        XCTAssertFalse(note.flushPendingSave(globalStorage: false))
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "recoverable content")
    }

    @MainActor
    func testExplicitRemovalFlushesLatestContentAndRejectsLateSave() throws {
        let sourceURL = tempDir.appendingPathComponent("to-delete.md")
        let trashURL = tempDir.appendingPathComponent("Trash", isDirectory: true)
        try FileManager.default.createDirectory(at: trashURL, withIntermediateDirectories: true)
        try "original".write(to: sourceURL, atomically: true, encoding: .utf8)

        let storage = Storage()
        if let existingTrash = storage.getDefaultTrash() {
            storage.removeBy(project: existingTrash)
        }
        _ = storage.add(project: Project(url: trashURL, isTrash: true))

        let previousStorage = Storage.instance
        Storage.instance = storage
        defer { Storage.instance = previousStorage }

        let project = Project(url: tempDir, label: "test", isRoot: true)
        let note = Note(url: sourceURL, with: project)
        note.sharedStorage = storage
        storage.add(note)
        note.save(attributed: NSAttributedString(string: "latest edit"))

        var removedURLs: [URL: URL]?
        var removedNotes = [Note]()
        storage.removeNotes(
            notes: [note],
            didRemove: { removedNotes = $0 }
        ) { removedURLs = $0 }

        let movedURL = try XCTUnwrap(removedURLs?.keys.first)
        XCTAssertEqual(removedNotes.count, 1)
        XCTAssertTrue(removedNotes.first === note)
        XCTAssertEqual(try String(contentsOf: movedURL, encoding: .utf8), "latest edit")
        XCTAssertFalse(note.hasPendingSave)
        XCTAssertFalse(storage.noteList.contains(where: { $0 === note }))

        note.save(attributed: NSAttributedString(string: "late callback"))
        note.flushPendingSave(globalStorage: false)

        XCTAssertEqual(
            try String(contentsOf: movedURL, encoding: .utf8),
            "latest edit",
            "callbacks holding the removed Note must not mutate its Trash copy")
    }

    /// A deleted note goes to the library's own Trash folder, the one the
    /// iPhone and iPad app uses, not to the volume's system Trash (iCloud's
    /// `.Trash` for an iCloud library), where the other devices never saw it.
    @MainActor
    func testDeletedNoteGoesToTheLibraryTrashFolder() throws {
        let sourceURL = tempDir.appendingPathComponent("shared-trash.md")
        try "keep me".write(to: sourceURL, atomically: true, encoding: .utf8)

        let storage = Storage(loadsLibrary: false)
        let root = Project(url: tempDir, label: "library", isRoot: true, isDefault: true)
        _ = storage.add(project: root)
        storage.checkLibraryTrash()

        let libraryTrash = tempDir.appendingPathComponent("Trash", isDirectory: true)
        XCTAssertEqual(
            storage.getDefaultTrash()?.url.resolvingSymlinksInPath().standardizedFileURL,
            libraryTrash.resolvingSymlinksInPath().standardizedFileURL)
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: libraryTrash.path),
            "the Trash folder is made by the first delete, not at launch")

        let previousStorage = Storage.instance
        Storage.instance = storage
        defer { Storage.instance = previousStorage }

        let note = Note(url: sourceURL, with: root)
        note.sharedStorage = storage
        storage.add(note)

        var removedURLs: [URL: URL]?
        storage.removeNotes(notes: [note]) { removedURLs = $0 }

        let movedURL = try XCTUnwrap(removedURLs?.keys.first)
        XCTAssertEqual(
            movedURL.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL,
            libraryTrash.resolvingSymlinksInPath().standardizedFileURL)
        XCTAssertEqual(try String(contentsOf: movedURL, encoding: .utf8), "keep me")
        XCTAssertFalse(FileManager.default.fileExists(atPath: sourceURL.path))
    }

    @MainActor
    func testTrashRowCountsNotesOnlyOnDisk() throws {
        let storage = Storage(loadsLibrary: false)
        let root = Project(url: tempDir, label: "library", isRoot: true, isDefault: true)
        _ = storage.add(project: root)
        storage.checkLibraryTrash()
        XCTAssertFalse(storage.trashHasNotes())

        // A note the iPhone deleted: on disk in the library Trash, never loaded here.
        let libraryTrash = tempDir.appendingPathComponent("Trash", isDirectory: true)
        try FileManager.default.createDirectory(at: libraryTrash, withIntermediateDirectories: true)
        try "deleted on the phone".write(
            to: libraryTrash.appendingPathComponent("phone.md"), atomically: true, encoding: .utf8)

        XCTAssertTrue(storage.getAllTrash().isEmpty)
        XCTAssertTrue(storage.trashHasNotes())

        // A file the Trash list hides does not show the row on its own.
        try FileManager.default.removeItem(at: libraryTrash.appendingPathComponent("phone.md"))
        let hidden = libraryTrash.appendingPathComponent("hidden.md")
        try "already removed".write(to: hidden, atomically: true, encoding: .utf8)
        try hidden.setExtendedAttribute(data: Data([1]), forName: AppIdentifier.removedFromTrashKey)
        XCTAssertFalse(storage.trashHasNotes())
    }

    @MainActor
    func testATrashFolderThatCannotBeMadeHandsTheNoteToTheSystemTrash() throws {
        let storage = Storage(loadsLibrary: false)
        let root = Project(url: tempDir, label: "library", isRoot: true, isDefault: true)
        _ = storage.add(project: root)
        storage.checkLibraryTrash()
        try "not a folder".write(
            to: tempDir.appendingPathComponent("Trash"), atomically: true, encoding: .utf8)

        let previousStorage = Storage.instance
        Storage.instance = storage
        defer { Storage.instance = previousStorage }

        // Nil sends `Note.removeFile` to `FileManager.trashItem`; nothing is moved here.
        XCTAssertNil(storage.trashItem(url: tempDir.appendingPathComponent("note.md")))
    }

    @MainActor
    func testFoldersAndImagesStillGoToTheSystemTrash() throws {
        guard
            let systemTrash = try? FileManager.default.url(
                for: .trashDirectory, in: .allDomainsMask, appropriateFor: tempDir, create: false),
            FileManager.default.fileExists(atPath: systemTrash.path)
        else {
            throw XCTSkip("this volume has no system Trash")
        }

        let storage = Storage(loadsLibrary: false)
        let root = Project(url: tempDir, label: "library", isRoot: true, isDefault: true)
        _ = storage.add(project: root)
        storage.checkLibraryTrash()

        let previousStorage = Storage.instance
        Storage.instance = storage
        defer { Storage.instance = previousStorage }

        let folder = tempDir.appendingPathComponent("Drafts", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let libraryTrash = tempDir.appendingPathComponent("Trash", isDirectory: true)

        // Only the destination is checked; nothing is moved into the real Trash.
        let destination = try XCTUnwrap(storage.systemTrashDestination(for: folder))
        let parent = destination.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
        XCTAssertNotEqual(parent, libraryTrash.resolvingSymlinksInPath().standardizedFileURL)
        XCTAssertEqual(parent.lastPathComponent, ".Trash")
        XCTAssertFalse(FileManager.default.fileExists(atPath: libraryTrash.path))
    }

    /// Another device emptied the Trash: the Mac had loaded one of its notes
    /// and never loaded the other, and the sidebar looks again for both, or
    /// the Trash row stays with nothing in it.
    @MainActor
    func testTrashFilesRemovedElsewhereRefreshTheSidebar() async throws {
        let storage = Storage(loadsLibrary: false)
        let root = Project(url: tempDir, label: "library", isRoot: true, isDefault: true)
        _ = storage.add(project: root)
        storage.checkLibraryTrash()
        let trash = try XCTUnwrap(storage.getDefaultTrash())
        try FileManager.default.createDirectory(at: trash.url, withIntermediateDirectories: true)
        let loadedURL = trash.url.appendingPathComponent("loaded.md")
        let unloadedURL = trash.url.appendingPathComponent("unloaded.md")
        try "loaded".write(to: loadedURL, atomically: true, encoding: .utf8)
        try "unloaded".write(to: unloadedURL, atomically: true, encoding: .utf8)
        let loaded = Note(url: loadedURL, with: trash)
        loaded.sharedStorage = storage
        storage.add(loaded)

        let host = FileEventHostStub()
        let reloaded = expectation(description: "the sidebar looks again for each Trash file")
        reloaded.expectedFulfillmentCount = 2
        host.onReloadSidebar = { reloaded.fulfill() }
        let manager = FileSystemEventManager(storage: storage, delegate: host)

        try FileManager.default.removeItem(at: loadedURL)
        try FileManager.default.removeItem(at: unloadedURL)
        func diskPath(_ url: URL) -> String { url.path.hasPrefix("/var/") ? "/private" + url.path : url.path }
        let removedFile = UInt32(kFSEventStreamEventFlagItemIsFile) | UInt32(kFSEventStreamEventFlagItemRemoved)
        manager.handleFileSystemEvent(FileWatcherEvent(1, diskPath(loadedURL), removedFile))
        manager.handleFileSystemEvent(FileWatcherEvent(2, diskPath(unloadedURL), removedFile))

        await fulfillment(of: [reloaded], timeout: 2)
        XCTAssertFalse(storage.trashHasNotes())
    }

    @MainActor
    func testFailedRemovalKeepsTheNoteWritable() throws {
        let sourceURL = tempDir.appendingPathComponent("failed-delete.md")
        try "original".write(to: sourceURL, atomically: true, encoding: .utf8)

        let storage = Storage()
        if let existingTrash = storage.getDefaultTrash() {
            storage.removeBy(project: existingTrash)
        }
        // A Trash folder the move cannot write into. (A Trash folder that
        // cannot be made is not a failure: the note goes to the system Trash.)
        let lockedTrashURL = tempDir.appendingPathComponent("Trash", isDirectory: true)
        try FileManager.default.createDirectory(at: lockedTrashURL, withIntermediateDirectories: false)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: lockedTrashURL.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: lockedTrashURL.path) }
        _ = storage.add(project: Project(url: lockedTrashURL, isTrash: true))

        let previousStorage = Storage.instance
        Storage.instance = storage
        defer { Storage.instance = previousStorage }

        let project = Project(url: tempDir, label: "test", isRoot: true)
        let note = Note(url: sourceURL, with: project)
        note.sharedStorage = storage
        storage.add(note)
        note.save(attributed: NSAttributedString(string: "latest before failure"))

        var failedCount = 0
        var removedNotes = [Note]()
        storage.removeNotes(
            notes: [note],
            partialFailure: { failedCount = $0 },
            didRemove: { removedNotes = $0 }
        ) { _ in }

        XCTAssertEqual(failedCount, 1)
        XCTAssertTrue(removedNotes.isEmpty)
        XCTAssertTrue(storage.noteList.contains(where: { $0 === note }))
        XCTAssertEqual(try String(contentsOf: sourceURL, encoding: .utf8), "latest before failure")

        note.save(attributed: NSAttributedString(string: "edit after failure"))
        note.flushPendingSave(globalStorage: false)
        XCTAssertEqual(try String(contentsOf: sourceURL, encoding: .utf8), "edit after failure")
    }

    @MainActor
    func testCaseOnlyRenameKeepsTheNewNameAndOtherNotesBlockRenames() throws {
        let project = Project(url: tempDir, label: "test", isRoot: true)
        let url = tempDir.appendingPathComponent("weekly.md")
        try "body".write(to: url, atomically: true, encoding: .utf8)
        try "other".write(to: tempDir.appendingPathComponent("Other.md"), atomically: true, encoding: .utf8)
        let note = Note(url: url, with: project)

        XCTAssertTrue(note.renameFile(to: "Weekly"))
        let names = try FileManager.default.contentsOfDirectory(atPath: tempDir.path).sorted()
        XCTAssertEqual(names, ["Other.md", "Weekly.md"], "a case-only rename must not fall back to a unique name")
        XCTAssertEqual(note.url.lastPathComponent, "Weekly.md")

        XCTAssertFalse(note.renameFile(to: "Other"), "an existing note is never renamed over")
        XCTAssertEqual(try String(contentsOf: tempDir.appendingPathComponent("Other.md"), encoding: .utf8), "other")
    }

    /// The save's temporary file carried the note's own name, so a name near
    /// the 255-byte limit was accepted by a rename and then failed every save.
    @MainActor
    func testANoteWithTheLongestNameStillSaves() throws {
        let project = Project(url: tempDir, label: "test", isRoot: true)
        let url = tempDir.appendingPathComponent("short.md")
        try "body".write(to: url, atomically: true, encoding: .utf8)
        let note = Note(url: url, with: project)
        note.load()

        XCTAssertTrue(note.renameFile(to: String(repeating: "a", count: Note.maxFileNameBytes - 3)))
        XCTAssertEqual(note.url.lastPathComponent.utf8.count, Note.maxFileNameBytes)
        // A failed save would hold the test in its alert.
        let previous = Note.showWriteFailure
        defer { Note.showWriteFailure = previous }
        Note.showWriteFailure = { _ in }
        note.save(content: NSMutableAttributedString(string: "typed after the rename"))
        XCTAssertTrue(note.flushPendingSave(globalStorage: false))
        XCTAssertEqual(try String(contentsOf: note.url, encoding: .utf8), "typed after the rename")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: tempDir.path), [note.url.lastPathComponent], "no temporary file is left")
    }

    /// A note file that is a symlink kept the link only until its first
    /// write: the swap replaced the link with a plain file and the file it
    /// pointed at stayed on the old text.
    @MainActor
    func testWritingASymlinkedNoteWritesThroughTheLink() throws {
        let real = tempDir.appendingPathComponent("real.md")
        let link = tempDir.appendingPathComponent("link.md")
        try "old".write(to: real, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)

        try Note.writeReplacingExistingFile(
            FileWrapper(regularFileWithContents: Data("new".utf8)), at: link, originalContentsURL: link)
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link.path), real.path)
        XCTAssertEqual(try String(contentsOf: real, encoding: .utf8), "new")

        // A save reads the attributes it restores from the real file: read
        // from the link, they made the note executable (the link's 0755).
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: real.path)
        let note = Note(url: link, with: Project(url: tempDir, label: "test", isRoot: true))
        note.load()
        note.content = NSMutableAttributedString(string: "saved")
        note.save()
        XCTAssertTrue(note.flushPendingSave())
        XCTAssertEqual(try String(contentsOf: real, encoding: .utf8), "saved")
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link.path), real.path)
        let mode = try FileManager.default.attributesOfItem(atPath: real.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o644)
    }

    /// A title of spaces trimmed to an empty file name, which resolved to the
    /// folder's own path plus `.md` and moved the note out of its folder.
    @MainActor
    func testATitleOfSpacesLeavesTheNoteWhereItIs() throws {
        let folder = tempDir.appendingPathComponent("Work")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("Plan.md")
        try "body".write(to: url, atomically: true, encoding: .utf8)
        let note = Note(url: url, with: Project(url: folder, label: "Work"))

        XCTAssertFalse(note.renameFile(to: "   "))
        XCTAssertEqual(note.url.lastPathComponent, "Plan.md")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: tempDir.appendingPathComponent("Work.md").path))
    }

    /// Backlinks were rebuilt only at launch: a renamed note kept listing its
    /// links under the old title, a removed one kept appearing as a backlink,
    /// and a body changed by another device never reached the index.
    @MainActor
    func testBacklinksFollowRenameRemovalAndDiskReloads() throws {
        let index = WikilinkIndex.shared
        let project = Project(url: tempDir, label: "test", isRoot: true)
        let url = tempDir.appendingPathComponent("Source.md")
        try "see [[Target]]".write(to: url, atomically: true, encoding: .utf8)
        let note = Note(url: url, with: project)
        note.load()
        XCTAssertEqual(index.getBacklinks(for: "Target"), ["Source"])

        XCTAssertTrue(note.renameFile(to: "Renamed"))
        XCTAssertEqual(index.getBacklinks(for: "Target"), ["Renamed"])

        try "now [[Elsewhere]]".write(to: note.url, atomically: true, encoding: .utf8)
        note.forceReload()
        XCTAssertTrue(index.getBacklinks(for: "Target").isEmpty)
        XCTAssertEqual(index.getBacklinks(for: "Elsewhere"), ["Renamed"])

        note.retireAfterRemoval()
        XCTAssertTrue(index.getBacklinks(for: "Elsewhere").isEmpty)
    }

    /// A note in a folder whose group the user cannot set (wheel, as under
    /// /private/tmp) saved its text and then reported "Save Failed" while
    /// putting the old owner and group back.
    @MainActor
    func testSaveInAWheelGroupFolderSucceedsAndKeepsTheCreationDate() throws {
        let dir = URL(fileURLWithPath: "/private/tmp/MiaoYanWheel-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("wheel.md")
        try "old".write(to: url, atomically: false, encoding: .utf8)
        let group = try FileManager.default.attributesOfItem(atPath: url.path)[.groupOwnerAccountName] as? String
        try XCTSkipUnless(group == "wheel", "needs a file whose group is wheel")
        let created = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.creationDate: created], ofItemAtPath: url.path)

        let project = Project(url: dir, label: "wheel", isRoot: true)
        let note = Note(url: url, with: project)
        note.load()
        note.save(content: NSMutableAttributedString(string: "new"))
        XCTAssertTrue(note.flushPendingSave(globalStorage: false))

        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "new")
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        XCTAssertEqual(attributes[.creationDate] as? Date, created)
    }

    @MainActor
    func testForceReloadClearsUndoAndAttachmentFolderCheckStaysBelowRoot() async throws {
        let (note, _) = try loadedNote("undo-reload.md", "short")
        let editor = EditTextView(frame: NSRect(x: 0, y: 0, width: 320, height: 200))
        editor.publishStorage(NSAttributedString(string: note.content.string), owner: note)
        if editor.shouldChangeText(in: NSRange(location: 5, length: 0), replacementString: String(repeating: "x", count: 80)) {
            editor.textStorage?.replaceCharacters(in: NSRange(location: 5, length: 0), with: String(repeating: "x", count: 80))
            editor.didChangeText()
        }
        // The window-less editor records its typing elsewhere, so put a stale
        // action on the note's own manager to see forceReload drop it.
        note.undoManager.registerUndo(withTarget: note) { _ in }
        XCTAssertTrue(note.undoManager.canUndo)
        note.forceReload()
        XCTAssertFalse(note.undoManager.canUndo, "forceReload must clear stale undo ranges so Cmd+Z cannot crash")

        // Ancestor directory named `files` above the library root must not mark library notes as inside `files/`.
        let outerFiles = tempDir.appendingPathComponent("files/Library", isDirectory: true)
        let regularNote = outerFiles.appendingPathComponent("Work/note.md")
        let attachedNote = outerFiles.appendingPathComponent("Work/files/inside.md")
        XCTAssertFalse(Storage.isInAttachmentFolder(regularNote, below: outerFiles))
        XCTAssertTrue(Storage.isInAttachmentFolder(attachedNote, below: outerFiles))

        // IME marked text defers async upload link swap until composition commits.
        let imeEditor = EditTextView(frame: NSRect(x: 0, y: 0, width: 320, height: 200))
        let placeholder = "![](/i/local-shot.png)"
        note.content = NSMutableAttributedString(string: placeholder + " ")
        imeEditor.publishStorage(NSAttributedString(string: note.content.string), owner: note)
        imeEditor.setMarkedText("nihao", selectedRange: NSRange(location: 5, length: 0), replacementRange: NSRange(location: placeholder.utf16.count + 1, length: 0))
        XCTAssertTrue(imeEditor.hasMarkedText())
        let manager = ClipboardManager(textView: imeEditor)
        XCTAssertFalse(manager.replacePlaceholderWithURL(placeholder: placeholder, cloudURL: "https://cdn.example.com/shot.png", textView: imeEditor, note: note))
        imeEditor.unmarkText()
        await manager.finishUploadSwap(placeholder: placeholder, cloudURL: "https://cdn.example.com/shot.png", tempPath: nil, textView: imeEditor, note: note)
        XCTAssertTrue(imeEditor.string.contains("![](https://cdn.example.com/shot.png)"))
    }

    @MainActor
    func testAdoptRewrittenNotesPreservesRemoteSyncConflictDetection() throws {
        let (note, shown) = try loadedNote("remote-sync.md", "Hello [[Old]].")
        let storage = note.sharedStorage
        storage.add(note)
        let remotePreRewrite = "Remote paragraph\nHello [[Old]]."
        let remotePostRewrite = "Remote paragraph\nHello [[New]]."
        try remotePostRewrite.write(to: note.url, atomically: true, encoding: .utf8)
        storage.adoptRewrittenNotes(
            [(note.url, remotePostRewrite)],
            beforeDigests: [note.url: Note.digest(Data(remotePreRewrite.utf8))],
            from: "Old",
            to: "New",
            titleKeys: [],
            editors: [])
        note.save(attributed: NSAttributedString(string: "Local typing\nHello [[New]]."))
        XCTAssertTrue(note.flushPendingSave(globalStorage: false))
        XCTAssertEqual(conflictBackups().count, 1, "remote paragraph synced before rename rewrite must still be backed up")
        XCTAssertEqual(shown().count, 1)
    }
}

/// Records what the watcher asks a window to do.
@MainActor
private final class FileEventHostStub: FileSystemEventHost {
    var onRemove: (([Note]) -> Void)?
    var onReloadSidebar: (() -> Void)?

    func fsReloadList(selecting note: Note?, completion: (@MainActor @Sendable () -> Void)?) { completion?() }
    var inserts: [[Note]] = []
    func fsInsert(_ notes: [Note]) { inserts.append(notes) }
    func fsReloadSidebar() { onReloadSidebar?() }
    func fsSelectFirstNote() {}
    func fsRemove(_ notes: [Note]) { onRemove?(notes) }
    func fsReload(_ note: Note) {}
    func fsRefillEditor() {}
    var buffer: (owner: Note?, text: String)?
    var toasts: [String] = []
    var fsEditorBuffer: (owner: Note?, text: String)? { buffer }
    func fsToast(_ message: String, style: ToastStyle) { toasts.append(message) }
}

/// Holds what a replaced `Note.showFailure` saw; a class, so the main-actor
/// closure changes it without capturing a mutable local.
@MainActor
private final class NoticeBox {
    var windowUp = false
    var shown: [String] = []
}
