import Foundation
import MiaoYanCore

/// What the main window does when notes change on disk behind its back:
/// external edits, imports, removals and conflict backups. Tests stand in
/// for it.
@MainActor
protocol FileSystemEventHost: AnyObject {
    /// Re-runs the list query, then selects `note` if given.
    func fsReloadList(selecting note: Note?, completion: (@MainActor @Sendable () -> Void)?)
    func fsInsert(_ notes: [Note])
    func fsReloadSidebar()
    func fsSelectFirstNote()
    func fsRemove(_ notes: [Note])
    func fsReload(_ note: Note)
    func fsRefillEditor()
    /// The note that owns the editor buffer, and the buffer's text.
    var fsEditorBuffer: (owner: Note?, text: String)? { get }
    func fsToast(_ message: String, style: ToastStyle)
}

@MainActor
class FileSystemEventManager {
    private let storage: Storage
    private weak var delegate: FileSystemEventHost?
    private var watcher: FileWatcher?
    /// The one deferred re-check each note may have waiting; scheduling
    /// another replaces it.
    private var recheckTokens: [ObjectIdentifier: Int] = [:]
    private var lastRecheckToken = 0
    /// Notes imported since the windows were last told, shown together: a
    /// folder copied in or a pull brings thousands, one event each.
    private var arrivedNotes: [Note] = []
    /// Deferred re-checks that ran, for tests.
    private(set) var deferredRecheckRuns = 0
    private var observedFolders: [String] {
        storage.getProjectPaths()
    }

    /// Notes that went on under a new name or place since the windows were
    /// last told, shown together as arrivals are.
    private var followedNotes: [Note] = []
    /// Notes whose file is gone while text waits to be saved, held briefly in
    /// case the file turns up under another name.
    private var heldNotes: [ObjectIdentifier: Note] = [:]
    /// How long: a rename reaches the events as two, moments apart.
    static let renameGrace: TimeInterval = 1
    /// Files that went and files that came in the last few seconds. Git and
    /// some sync clients rename by writing a new file and deleting the old
    /// one, so the two are matched by their bytes, in either order.
    private var departedFiles: [FileIdentity: URL] = [:]
    private var departedTexts: [DepartedText] = []
    private struct DepartedText {
        let url: URL
        let size: Int64
        let digest: Int
    }
    private var arrivedFiles: [URL] = []
    private var matchEpoch = 0
    private static let matchWindow: TimeInterval = 5

    init(storage: Storage, delegate: FileSystemEventHost) {
        self.storage = storage
        self.delegate = delegate
        storage.noteFollowedItsFile = { [weak self] note in self?.noteFollowed(note) }
    }

    public func start() {
        watcher = FileWatcher(observedFolders)
        watcher?.callback = { [weak self] event in
            Task { @MainActor in
                self?.handleFileSystemEvent(event)
            }
        }
        watcher?.start()
    }

    func handleFileSystemEvent(_ event: FileWatcherEvent) {
        do {
            guard let url = createURL(from: event.path) else {
                throw FileSystemError.invalidPath(event.path)
            }
            if storage.deferDuringFolderMove(
                at: url,
                handler: { [weak self] url in
                    self?.recheckPath(url)
                })
            {
                return
            }
            guard !UserDataService.instance.fsUpdatesDisabled else {
                holdWhileTyping(url)
                return
            }

            guard !Self.isConflictBackup(url), isValidFileType(url) else { return }

            let processedURL = url

            switch (
                event.fileRemoved || event.dirRemoved,
                event.fileRenamed || event.dirRenamed,
                event.fileCreated,
                event.fileChange
            ) {
            case (true, _, _, _):
                try handleFileRemoval(url: url)
            case (_, true, _, _):
                try handleFileMove(url: url)
            case (_, _, true, _):
                try handleFileCreation(url: processedURL)
            case (_, _, _, true):
                try handleFileChange(url: processedURL)
            default:
                break
            }
        } catch {
            AppDelegate.trackError(error, context: "FileSystemEventManager.handleEvent")
        }
    }

    private func recheckPath(_ url: URL) {
        guard !Self.isConflictBackup(url), isValidFileType(url) else { return }
        let isThere = FileManager.default.fileExists(atPath: url.path)
        if let note = isThere ? storage.getBy(url: url) : listedNote(at: url) {
            if isThere {
                note.adoptCaseOnDisk()
                recheckNote(note)
            } else {
                noteFileGone(note)
            }
        } else if isThere {
            importNote(url)
        } else {
            refreshTrashRow(afterLosing: url)
        }
    }

    /// Paths whose events came while typing paused them. Dropped, a note
    /// another device added or removed meanwhile was not noticed until the
    /// next launch.
    private var pathsHeldWhileTyping: Set<String> = []
    private static let typingRecheckDelay: TimeInterval = 0.3

    private func holdWhileTyping(_ url: URL) {
        guard !Self.isConflictBackup(url), storage.allowedExtensions.contains(url.pathExtension.lowercased()) else { return }
        pathsHeldWhileTyping.insert(url.path)
        if pathsHeldWhileTyping.count == 1 { scheduleHeldPaths() }
    }

    private func scheduleHeldPaths() {
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.typingRecheckDelay) { [weak self] in
            Task { @MainActor [weak self] in self?.recheckHeldPaths() }
        }
    }

    private func recheckHeldPaths() {
        guard !UserDataService.instance.fsUpdatesDisabled else {
            scheduleHeldPaths()
            return
        }
        let urls = pathsHeldWhileTyping.sorted().map { URL(fileURLWithPath: $0, isDirectory: false) }
        pathsHeldWhileTyping.removeAll()
        // What went first, so a rename finds its new name not yet listed.
        for url in urls.filter({ Storage.isGone($0) }) + urls.filter({ !Storage.isGone($0) }) {
            if storage.deferDuringFolderMove(at: url, handler: { [weak self] url in self?.recheckPath(url) }) { continue }
            // The open note's own saves land here too, and the window checks
            // that note itself when the pause ends.
            if let open = EditTextView.note, !Storage.isGone(url), storage.getBy(url: url) === open { continue }
            recheckPath(url)
        }
    }

    enum FileSystemError: Error, LocalizedError {
        case invalidPath(String)
        case noteNotFound(URL)
        case importFailed(URL)
        case updateFailed(URL)

        var errorDescription: String? {
            switch self {
            case .invalidPath(let path):
                return "Invalid file path: \(path)"
            case .noteNotFound(let url):
                return "Note not found: \(url.lastPathComponent)"
            case .importFailed(let url):
                return "Failed to import note: \(url.lastPathComponent)"
            case .updateFailed(let url):
                return "Failed to update note: \(url.lastPathComponent)"
            }
        }
    }

    private func createURL(from path: String) -> URL? {
        guard let encodedPath = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            return nil
        }
        return URL(string: "file://" + encodedPath)
    }

    private func isValidFileType(_ url: URL) -> Bool {
        if let project = storage.getProjectBy(url: url),
            Storage.shouldHideRemovedTrashItem(at: url, in: project)
        {
            return false
        }

        guard storage.allowedExtensions.contains(url.pathExtension.lowercased()) else { return false }
        // A path that is gone has no type to read, so the UTI check refused
        // every removal and rename: notes deleted or renamed outside MiaoYan
        // stayed listed. The extension is all a missing file can be judged by.
        guard FileManager.default.fileExists(atPath: url.path) else { return true }
        return storage.isValidUTI(url: url)
    }

    /// The note at a path an event names. Events report the path as the disk
    /// names it (/private/tmp) while notes may be registered by the resolved
    /// one, and a file that is gone no longer resolves, so its folder is.
    private func listedNote(at url: URL) -> Note? {
        if let note = storage.getBy(url: url) { return note }
        let resolved = Storage.resolvingFolder(of: url)
        guard resolved.path != url.path else { return nil }
        return storage.getBy(url: resolved)
    }

    private func handleFileRemoval(url: URL) throws {
        // FSEvents folds removal, creation and rename into one event when a
        // file is replaced (git checkout, sync clients, editors that unlink and
        // rewrite). A file that is still there was replaced, not deleted:
        // removing it retired the note and dropped its last debounced edits.
        if FileManager.default.fileExists(atPath: url.path) {
            if storage.getBy(url: url) != nil {
                try handleFileChange(url: url)
            } else {
                try handleFileCreation(url: url)
            }
            return
        }
        // MiaoYan's own deletes retire the note before the event arrives, so
        // a missing note here is expected, not an error worth logging.
        guard let note = listedNote(at: url) else {
            refreshTrashRow(afterLosing: url)
            return
        }
        noteFileGone(note)
    }

    /// The Trash row shows only while the Trash holds a note, and the Trash
    /// is not loaded until opened, so a Trash file another device removed
    /// (emptied, restored) has no note here to retire; the sidebar still has
    /// to look again or the row stays with nothing in it.
    private func refreshTrashRow(afterLosing url: URL) {
        guard storage.getProjectBy(url: url)?.isTrash == true else { return }
        Task { @MainActor [weak self] in
            self?.delegate?.fsReloadSidebar()
        }
    }

    private func handleFileMove(url: URL) throws {
        moveHandler(url: url, pathList: observedFolders)
    }

    private func handleFileCreation(url: URL) throws {
        guard checkFile(url: url, pathList: observedFolders) else {
            throw FileSystemError.importFailed(url)
        }
        importNote(url)
    }

    private func handleFileChange(url: URL) throws {
        guard let note = storage.getBy(url: url) else {
            throw FileSystemError.noteNotFound(url)
        }

        Task { @MainActor [weak self] in
            self?.reloadNote(note: note)
        }
    }

    private func moveHandler(url: URL, pathList: [String]) {
        let fileExistsInFS = checkFile(url: url, pathList: pathList)

        guard let note = fileExistsInFS ? storage.getBy(url: url) : listedNote(at: url) else {
            if fileExistsInFS {
                importNote(url)
            } else {
                refreshTrashRow(afterLosing: url)
            }
            return
        }

        if fileExistsInFS {
            Task { @MainActor [weak self] in
                note.adoptCaseOnDisk()
                self?.renameNote(note: note)
            }
        } else {
            noteFileGone(note)
        }
    }

    private func checkFile(url: URL, pathList: [String]) -> Bool {
        let parentPath = url.deletingLastPathComponent().resolvingSymlinksInPath().path
        return FileManager.default.fileExists(atPath: url.path)
            && storage.allowedExtensions.contains(url.pathExtension.lowercased())
            && storage.isValidUTI(url: url)
            // Folders are registered resolved, so resolving each again is
            // only for one that is not.
            && (pathList.contains(parentPath)
                || pathList.contains { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path == parentPath })
    }

    private func importNote(_ url: URL) {
        // Imported under the path its folder is registered by, so the note
        // and its project agree.
        let processedURL = storage.projectContainingPathAsGiven(url) ? url : Storage.resolvingFolder(of: url)

        if let existingNote = storage.getBy(url: processedURL) {
            Task { @MainActor [weak self] in
                self?.handleExistingNote(existingNote)
            }
            return
        }

        guard storage.getProjectBy(url: processedURL) != nil else { return }

        if takesUpDepartedNote(processedURL) { return }
        PinSync.followRename(to: processedURL)
        guard let note = storage.initNote(url: processedURL) else { return }
        note.loadMetadataFromDisk()
        if note.isPinned { storage.pinned += 1 }
        storage.add(note)
        if !note.isTrash() {
            AppEnvironment.current.wikilinkIndex.noteArrived(title: note.title, url: note.url)
        }

        arrivedNotes.append(note)
        if arrivedNotes.count == 1 {
            Task { @MainActor [weak self] in
                self?.showArrivedNotes()
            }
        }

        if note.name == "MiaoYan - Readme.md" {
            Task { @MainActor [weak self] in
                self?.handleReadmeFile(note)
            }
        }
    }

    @MainActor
    private func handleExistingNote(_ note: Note) {
        guard note.url == UserDataService.instance.focusOnImport else { return }

        delegate?.fsReloadList(selecting: note) {
            UserDataService.instance.focusOnImport = nil
        }
    }

    @MainActor
    private func showArrivedNotes() {
        let notes = arrivedNotes
        arrivedNotes.removeAll()
        if let focusURL = UserDataService.instance.focusOnImport,
            let focusNote = storage.getBy(url: focusURL)
        {
            delegate?.fsReloadList(selecting: focusNote) {
                UserDataService.instance.focusOnImport = nil
                self.delegate?.fsReloadSidebar()
            }
        } else {
            // One removed again before its turn is not listed.
            let listed = Set(storage.noteList.map(ObjectIdentifier.init))
            let shown = notes.filter { !$0.isTrash() && listed.contains(ObjectIdentifier($0)) }
            if !shown.isEmpty { delegate?.fsInsert(shown) }
            delegate?.fsReloadSidebar()
        }
    }

    @MainActor
    private func handleReadmeFile(_ note: Note) {
        delegate?.fsReloadList(selecting: nil) {
            self.delegate?.fsSelectFirstNote()
            note.addPin()
            self.delegate?.fsReloadSidebar()
        }
    }

    @MainActor
    private func renameNote(note: Note) {
        if storage.deferDuringFolderMove(at: note.url, handler: { [weak self] url in self?.recheckPath(url) }) { return }
        if note.url == UserDataService.instance.focusOnImport {
            delegate?.fsReloadList(selecting: note) {
                UserDataService.instance.focusOnImport = nil
            }
        } else {
            reloadNote(note: note)
        }
    }

    // MARK: - Files renamed, moved or removed outside MiaoYan

    /// The note goes on at the file's new path when the file is still in the
    /// library. Otherwise the row goes, and the text not saved yet is kept.
    private func noteFileGone(_ note: Note) {
        if note.followMovedFile() || followArrivedFile(note) { return }
        guard note.needsSave || unsavedBuffer(of: note) != nil else {
            removeNote(note: note)
            return
        }
        guard heldNotes.updateValue(note, forKey: ObjectIdentifier(note)) == nil else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.renameGrace) { [weak self] in
            Task { @MainActor [weak self] in self?.settleHeldNote(note) }
        }
    }

    private func settleHeldNote(_ note: Note) {
        guard heldNotes.removeValue(forKey: ObjectIdentifier(note)) != nil, storage.noteList.contains(where: { $0 === note }) else { return }
        guard Storage.isGone(note.url) else {
            recheckNote(note)
            return
        }
        if note.followMovedFile() || followArrivedFile(note) { return }
        // A save refused meanwhile has said it already.
        let isSaid = note.announcedMissingFile
        if let notice = note.keepTextOfMissingFile(buffer: unsavedBuffer(of: note), isLast: true), !isSaid {
            delegate?.fsToast(notice, style: .failure)
        }
        removeNote(note: note)
    }

    /// The note goes on at a file that arrived just before its own went, with
    /// the same bytes.
    private func followArrivedFile(_ note: Note) -> Bool {
        guard let known = note.diskState, let size = known.stamp?.size, size > 0 else { return false }
        return arrivedFiles.contains { Self.holds($0, size: size, digest: known.digest) && note.follow(to: $0) }
    }

    /// A note file appeared at `url`. When it is a file that just went under
    /// another name, the note still held for it goes on there and nothing is
    /// left to import (true); one already let go hands over its history.
    private func takesUpDepartedNote(_ url: URL) -> Bool {
        arrivedFiles.append(url)
        expireMatches()
        guard !heldNotes.isEmpty || !departedFiles.isEmpty else { return false }
        let id = FileIdentity(at: url)
        for note in heldNotes.values {
            let isSame = (id != nil && note.fileID == id) || note.diskState.map { Self.holds(url, size: $0.stamp?.size ?? 0, digest: $0.digest) } == true
            if isSame, note.follow(to: url) { return true }
        }
        var old = id.flatMap { departedFiles.removeValue(forKey: $0) }
        if old == nil, let index = departedTexts.firstIndex(where: { Self.holds(url, size: $0.size, digest: $0.digest) }) {
            old = departedTexts.remove(at: index).url
        }
        if let old, Storage.isGone(old) {
            AppEnvironment.current.versionManager.moveVersions(from: old, to: url)
            PinSync.cloud.moved(from: old, to: url)
        }
        return false
    }

    private func noteDeparted(_ note: Note) {
        guard !note.isTrash(), let id = note.fileID else { return }
        departedFiles[id] = note.url
        if let known = note.diskState, let size = known.stamp?.size, size > 0 {
            departedTexts.append(DepartedText(url: note.url, size: size, digest: known.digest))
        }
        expireMatches()
    }

    /// Forgets both sides once nothing has come or gone for a while.
    private func expireMatches() {
        matchEpoch += 1
        let epoch = matchEpoch
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.matchWindow) { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.matchEpoch == epoch else { return }
                self.departedFiles.removeAll()
                self.departedTexts.removeAll()
                self.arrivedFiles.removeAll()
            }
        }
    }

    /// Whether the file at `url` has these bytes. Empty files match nothing,
    /// the size spares most reads, and one kept only in iCloud is not
    /// downloaded for it.
    private static func holds(_ url: URL, size: Int64, digest: Int) -> Bool {
        guard size > 0, Note.stamp(at: url)?.size == size, !NoteText.isOnlineOnly(url), let data = try? Data(contentsOf: url) else { return false }
        return Note.digest(data) == digest
    }

    /// The editor's text when it holds `note` and the note has not taken it.
    /// The buffer's owner decides, not the note selected: in preview the
    /// buffer may still be another note's (#543).
    private func unsavedBuffer(of note: Note) -> String? {
        guard let buffer = delegate?.fsEditorBuffer, buffer.owner === note, buffer.text != note.content.string else { return nil }
        return buffer.text
    }

    private func noteFollowed(_ note: Note) {
        heldNotes[ObjectIdentifier(note)] = nil
        followedNotes.append(note)
        guard followedNotes.count == 1 else { return }
        Task { @MainActor [weak self] in self?.showFollowedNotes() }
    }

    private func showFollowedNotes() {
        let notes = followedNotes
        followedNotes.removeAll()
        // One whose save was refused while its file was away.
        for note in notes where note.needsSave && !note.hasPendingSave { _ = note.flushPendingSave(globalStorage: false) }
        let trashed = notes.filter { $0.isTrash() }
        if !trashed.isEmpty {
            // Moved to the library's Trash, as a delete on the iPhone does:
            // what was typed goes into that copy.
            for note in trashed where note.needsSave { _ = note.flushPendingSave(globalStorage: false) }
            delegate?.fsRemove(trashed)
            delegate?.fsReloadSidebar()
        }
        let listed = notes.filter { !$0.isTrash() }
        guard !listed.isEmpty else { return }
        for note in listed { delegate?.fsReload(note) }
        // The open note stays the one selected under its new name.
        delegate?.fsReloadList(selecting: listed.first { $0 === EditTextView.note }, completion: nil)
    }

    private func removeNote(note: Note) {
        let leavesTrash = note.isTrash()
        noteDeparted(note)
        storage.removeNotes(notes: [note], fsRemove: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.delegate?.fsRemove([note])
                if leavesTrash { self?.delegate?.fsReloadSidebar() }
            }
        }
    }

    @MainActor
    private func reloadNote(note: Note) {
        if storage.deferDuringFolderMove(at: note.url, handler: { [weak self] url in self?.recheckPath(url) }) { return }
        // Skip reload while a debounced save is pending: the disk content
        // we'd read might be from before our save lands. Re-check shortly
        // after the save fires so a real external change is not lost; a
        // change made elsewhere meanwhile is backed up by that save
        // (`Note.keepVersionWrittenElsewhere`), not written over.
        if note.hasPendingSave {
            scheduleRecheck(of: note)
            return
        }
        // Checked now, so a re-check still waiting has nothing left to do.
        recheckTokens[ObjectIdentifier(note)] = nil

        // A note whose body was never read has nothing in memory to go stale:
        // opening it reads the disk. Comparing its empty buffer with the file
        // called every such note changed, so each iCloud touch loaded bodies
        // and reloaded the list, which dropped the selection.
        guard note.isContentLoaded else {
            // Saved by another app, it is usually a new file.
            note.fileID = FileIdentity(at: note.url) ?? note.fileID
            // The index reads it, off the main thread: a note indexed by its
            // title while only online gets its links once downloaded.
            if !note.isTrash(), !note.project.isExternal {
                AppEnvironment.current.wikilinkIndex.noteArrived(title: note.title, url: note.url)
            }
            delegate?.fsReload(note)
            return
        }

        let wasLoadFailed = note.loadFailed
        guard let read = note.readFile() else { return }
        let fsContent = read.text

        let memoryContent = note.content.attributedSubstring(from: NSRange(0..<note.content.length))
        let contentChanged = fsContent.string != memoryContent.string

        // The same text in other bytes (a byte-order mark added elsewhere)
        // is what the note now knows of its file, or its next save would
        // keep it as a version written elsewhere.
        guard contentChanged else {
            note.diskState = Note.DiskState(stamp: read.stamp, digest: read.digest)
            return
        }

        // A rename's link pass may have written this file under a note
        // opened since it began: when the difference is exactly its link
        // edit, adoptRewrittenNotes brings it in, so it is no conflict to
        // back up; checked again once the pass is done. Any other change is
        // an outside edit and takes the conflict path at once.
        if storage.pendingWikilinkRewrite != nil, storage.isPendingRenameWrite(of: memoryContent.string, disk: fsContent.string) {
            scheduleRecheck(of: note)
            return
        }

        // Conflict-aware path for the active editor or a note with unsaved
        // changes whose prior write failed (`note.needsSave`):
        // If local unsaved text diverges from disk before we overwrite
        // `note.content`, write a conflict backup so the user's text is never
        // silently destroyed by an external sync / editor. Skip when the
        // previous load had failed (`loadFailed`), so U+FFFD replacement text
        // is never archived over a repaired file.
        if !wasLoadFailed {
            let localCopy: String?
            if EditTextView.note == note,
                let buffer = delegate?.fsEditorBuffer,
                // In preview-family modes the buffer may still hold another
                // note's text (#543); only treat it as this note's local copy
                // when the storage owner matches, or the backup would contain
                // the wrong note's content.
                buffer.owner === note
            {
                localCopy = buffer.text
            } else if note.needsSave {
                localCopy = memoryContent.string
            } else {
                localCopy = nil
            }
            if let localCopy, localCopy != fsContent.string {
                AppEnvironment.current.versionManager.saveConflictSnapshot(for: note.url, text: localCopy)
                let backedUp = Self.writeConflictBackup(for: note, editorContent: localCopy, storage: storage)
                delegate?.fsToast(
                    I18n.str(backedUp ? "Changed on disk. Your version was backed up" : "Changed on disk. Your version is in version history"),
                    style: .failure)
            }
        }

        note.content = NSMutableAttributedString(attributedString: fsContent)
        note.discardPendingSave()
        note.diskState = Note.DiskState(stamp: read.stamp, digest: read.digest)
        // Backlinks follow the text another device wrote, as a read does
        // (`Note.adoptReadContent`); they kept the links from before.
        if !note.isTrash(), !note.project.isExternal {
            AppEnvironment.current.wikilinkIndex.updateNote(title: note.title, content: fsContent.string, url: note.url)
        }
        // The text just read is the file's: without the date, the refill
        // below took the note for stale, read it again after an await and
        // applied it after the editor's place had been put back.
        note.loadModifiedLocalAt()
        // The per-note UndoManager (Views/EditTextView.swift undo policy) is
        // tied to textStorage edits made within MiaoYan. After we replace
        // note.content with the disk version, any action still on that
        // manager points at pre-external-change state. Cmd-Z would happily
        // pop that state back into the editor, and the next debounced save
        // would write it to disk, silently undoing the external change. Wipe
        // the manager so undo can only target edits made *after* the merge.
        note.undoManager.removeAllActions()
        delegate?.fsReload(note)

        if EditTextView.note == note {
            delegate?.fsRefillEditor()
        }
    }

    static let conflictsFolderName = ".miaoyan-conflicts"

    /// A backup written by writeConflictBackup. Reporting it as a missing
    /// note filled the diagnostics log, which keeps only 50 entries.
    static func isConflictBackup(_ url: URL) -> Bool {
        url.pathComponents.contains(conflictsFolderName)
    }

    /// Whether the backup was written.
    @discardableResult
    static func writeConflictBackup(for note: Note, editorContent: String, storage: Storage) -> Bool {
        conflictBackup(for: note, text: editorContent, storage: storage) != nil
    }

    /// The backup written, or nil. `replacing` is an earlier one of the same
    /// text to write over, for text that grows while its file is gone.
    static func conflictBackup(for note: Note, text: String, storage: Storage, replacing earlier: URL? = nil) -> URL? {
        // Conflicts must NOT live in a note's folder, or they would be listed
        // as notes. They go to one hidden folder inside the storage root:
        // storage scanning skips hidden folders, and the watcher, which does
        // see writes there, ignores them through isConflictBackup. The root's
        // parent is not used because a sandboxed app may not write there.
        // The root loaded at launch, not the folder Settings may already
        // point at for the next start.
        // A file opened on its own sits in the user's folder, not a
        // library, so its backups go to the app's own support folder.
        let conflictsRoot: URL
        if UserDefaultsManagement.isSingleMode || note.project.isExternal {
            conflictsRoot = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("com.tw93.miaoyan", isDirectory: true)
                .appendingPathComponent(Self.conflictsFolderName, isDirectory: true)
        } else if let storageRoot = storage.getDefault()?.url ?? UserDefaultsManagement.storageUrl {
            conflictsRoot = storageRoot.appendingPathComponent(Self.conflictsFolderName, isDirectory: true)
        } else {
            let err = NSError(
                domain: "com.tw93.miaoyan.conflict",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "storageUrl unavailable, conflict backup skipped"])
            AppDelegate.trackError(err, context: "FileSystemEventManager.writeConflictBackup")
            return nil
        }
        do {
            try FileManager.default.createDirectory(at: conflictsRoot, withIntermediateDirectories: true)
        } catch {
            AppDelegate.trackError(error, context: "FileSystemEventManager.writeConflictBackup.createDir")
            return nil
        }

        // To the millisecond: two backups in one second wrote over each other.
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let timestamp = formatter.string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        let projectName = note.project.url.lastPathComponent
        let safeProject = projectName.replacingOccurrences(of: "/", with: "_")
        let base = note.url.deletingPathExtension().lastPathComponent
        let safeBase = base.replacingOccurrences(of: "/", with: "_")
        let ext = note.url.pathExtension
        let suffix = ext.isEmpty ? "-\(timestamp)" : "-\(timestamp).\(ext)"
        let maxPrefixBytes = max(1, Note.maxFileNameBytes - suffix.utf8.count)
        let rawPrefix = "\(safeProject)-\(safeBase)"
        let prefix = Self.truncateUTF8(rawPrefix, maxBytes: maxPrefixBytes)
        let backupURL = earlier ?? conflictsRoot.appendingPathComponent(prefix + suffix)
        do {
            try text.write(to: backupURL, atomically: true, encoding: .utf8)
            pruneOldConflictBackups(in: conflictsRoot)
            return backupURL
        } catch {
            AppDelegate.trackError(error, context: "FileSystemEventManager.writeConflictBackup")
            return nil
        }
    }

    private static func truncateUTF8(_ string: String, maxBytes: Int) -> String {
        guard string.utf8.count > maxBytes else { return string }
        var result = ""
        var used = 0
        for scalar in string.unicodeScalars {
            let scalarBytes = String(scalar).utf8.count
            if used + scalarBytes > maxBytes { break }
            result.unicodeScalars.append(scalar)
            used += scalarBytes
        }
        return result.isEmpty ? "note" : result
    }

    /// Cap the conflict-backup directory so heavy sync setups (many small
    /// conflicts a day) don't grow the folder unboundedly. Retain the most
    /// recent N entries unconditionally, plus anything younger than `maxAge`.
    /// All other entries are removed best-effort.
    private static func pruneOldConflictBackups(in directory: URL) {
        let keepCount = 100
        let maxAge: TimeInterval = 30 * 24 * 60 * 60  // 30 days

        let resourceKeys: [URLResourceKey] = [.contentModificationDateKey]
        guard
            let files = try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: resourceKeys,
                options: [.skipsHiddenFiles])
        else { return }

        struct Entry {
            let url: URL
            let mtime: Date
        }
        let entries: [Entry] = files.compactMap { url in
            guard
                let values = try? url.resourceValues(forKeys: Set(resourceKeys)),
                let mtime = values.contentModificationDate
            else { return nil }
            return Entry(url: url, mtime: mtime)
        }
        let sorted = entries.sorted { $0.mtime > $1.mtime }
        let cutoff = Date().addingTimeInterval(-maxAge)

        for (idx, entry) in sorted.enumerated() {
            // Always keep the newest `keepCount` entries.
            if idx < keepCount { continue }
            // For older entries beyond the cap, only delete those past
            // maxAge so a one-time burst of conflicts isn't immediately
            // pruned in the same session.
            if entry.mtime < cutoff {
                try? FileManager.default.removeItem(at: entry.url)
            }
        }
    }

    @MainActor
    public func recheckNote(_ note: Note) {
        reloadNote(note: note)
    }

    /// Every typing pause asks for a re-check, and while the save is pending
    /// each one used to start its own 1.6s chain, every chain ending in a
    /// main-thread read of the note. Only the latest request per note runs.
    private func scheduleRecheck(of note: Note) {
        let key = ObjectIdentifier(note)
        lastRecheckToken += 1
        let token = lastRecheckToken
        recheckTokens[key] = token
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.recheckTokens[key] == token else { return }
                self.recheckTokens[key] = nil
                self.deferredRecheckRuns += 1
                self.recheckNote(note)
            }
        }
    }

    public func restart() {
        watcher?.stop()
        start()
    }
}
