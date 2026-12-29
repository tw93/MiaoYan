import AppKit
import Foundation
import MiaoYanCore

/// Holds the active iCloud metadata query and periodic fallback poll task so
/// `FileSystemEventManager.deinit` can tear them down without touching
/// `@MainActor`-isolated state under Swift 6 concurrency checks.
private final class CloudSyncBox: @unchecked Sendable {
    var query: NSMetadataQuery?
    var observers: [NSObjectProtocol] = []
    var pollTask: Task<Void, Never>?

    var isQueryRunning: Bool { query != nil }

    func stop() {
        pollTask?.cancel()
        pollTask = nil
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers.removeAll()
        query?.stop()
        query = nil
    }
}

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
    private let cloudSyncBox = CloudSyncBox()
    /// Hook for triggering iCloud downloads so unit tests can observe download
    /// requests without touching a real ubiquity container.
    var startDownload: @Sendable (URL) -> Void = { url in
        Task.detached(priority: .utility) {
            try? FileManager.default.startDownloadingUbiquitousItem(at: url)
        }
    }
    /// Whether a note's bytes are only online; tests stand in for iCloud.
    var isOnlineOnly: (URL) -> Bool = { NoteText.isOnlineOnly($0) }
    private var isReconciling = false
    private var lastReconcileAt: TimeInterval = 0
    private var lastKnownTrashHasNotes: Bool?
    private static let reconcileMinInterval: TimeInterval = 2.0
    private static let cloudPollInterval: TimeInterval = 8.0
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
        storage.foldersFollowedDisk = { [weak self] added, moved in self?.foldersFollowed(added: added, moved: moved) }
        storage.missingNotesListed = { [weak self] notes in self?.downloadArrivedNotes(notes) }
    }

    deinit {
        cloudSyncBox.stop()
    }

    public func start() {
        watcher = FileWatcher(observedFolders)
        watcher?.callback = { [weak self] event in
            Task { @MainActor in
                self?.handleFileSystemEvent(event)
            }
        }
        watcher?.start()
        startCloudSyncMonitorsIfNeeded()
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
            let isNoteName = storage.allowedExtensions.contains(url.pathExtension.lowercased())
            if event.mustScanFolder || (event.folderChange && !isNoteName) {
                folderChanged(url, isWhole: event.mustScanFolder)
                return
            }
            if event.folderChildrenModified && !isNoteName {
                folderChildrenChanged(url)
                return
            }
            if let target = Self.ubiquitousPlaceholderTarget(for: url, allowedExtensions: storage.allowedExtensions) {
                handleUbiquitousPlaceholder(url, target: target)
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
        if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true || storage.getProjects().contains(where: { $0.url.path == url.path }) {
            folderChanged(url)
            return
        }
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
            if folderOfNewNoteIsUnlisted(url) { return }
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
            } else if !folderOfNewNoteIsUnlisted(url) {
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
        if Self.evictsInPlace {
            downloadArrivedNotes([note])
        } else if isOnlineOnly(processedURL) {
            startDownload(processedURL)
        }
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

    /// Asks iCloud for notes that have just joined the list, or whose file
    /// was replaced. Every folder but the Trash is listed at launch, so they
    /// come from another device, unless the file is a listed note's under
    /// another name. A note evicted from this Mac (Remove Download, or macOS
    /// making room) keeps its file and stays online until opened.
    private func downloadArrivedNotes(_ notes: [Note]) {
        guard Self.evictsInPlace else { return }
        let online = notes.filter { !$0.isTrash() && isOnlineOnly($0.url) }
        guard !online.isEmpty else { return }
        if online.count == 1, let note = online.first {
            let isListed = note.fileID.map { id in storage.noteList.contains { $0 !== note && $0.fileID == id } } ?? false
            if !isListed { startDownload(note.url) }
            return
        }
        let arrived = Set(online.map(ObjectIdentifier.init))
        let listed = Set(storage.noteList.lazy.filter { !arrived.contains(ObjectIdentifier($0)) }.compactMap(\.fileID))
        for note in online where note.fileID.map(listed.contains) != true { startDownload(note.url) }
    }

    @MainActor
    private func handleExistingNote(_ note: Note) {
        // iCloud / atomic replaces frequently coalesce Created + Modified on an
        // existing note; reload its content before handling optional focus.
        reloadNote(note: note)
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

    // MARK: - Folders added, renamed, moved or removed outside MiaoYan

    /// Folders to list again. A copy or a checkout brings many events, so
    /// they are gathered and looked at together.
    private var changedFolders: Set<String> = []
    /// Folders FSEvents gave up describing, read again with all below them.
    private var unreadFolders: Set<String> = []
    private var isFolderCheckScheduled = false
    static let folderCheckDelay: TimeInterval = 0.5

    private var followedFolders: FollowedFolders?
    private struct FollowedFolders {
        var added: [Project] = []
        var moved: [Project] = []
        var linksChanged = false
    }

    private func folderChanged(_ url: URL, isWhole: Bool = false) {
        guard !Self.isConflictBackup(url) else { return }
        let folder = Storage.resolvingFolder(of: url)
        if folder.path == storage.getDefaultTrash()?.url.path, !isWhole {
            delegate?.fsReloadSidebar()
            return
        }
        guard isWhole || !Storage.isNeverListed(url.lastPathComponent) else { return }
        // It is found in its parent's listing.
        changedFolders.insert(isWhole ? folder.path : folder.deletingLastPathComponent().path)
        if isWhole { unreadFolders.insert(folder.path) }
        scheduleFolderCheck()
    }

    /// A directory reported a modification to its own entries (as File Provider
    /// can emit when a remote folder materializes inside it): scan its children
    /// on the normal folder-check debounce.
    private func folderChildrenChanged(_ url: URL) {
        guard !Self.isConflictBackup(url) else { return }
        let folder = Storage.resolvingFolder(of: url)
        if folder.path == storage.getDefaultTrash()?.url.path {
            delegate?.fsReloadSidebar()
            return
        }
        let isRoot = storage.getDefault()?.url.path == folder.path
        guard isRoot || !Storage.isNeverListed(url.lastPathComponent) else { return }
        changedFolders.insert(folder.path)
        scheduleFolderCheck()
    }

    /// A note file in a folder the sidebar does not list: a new folder whose
    /// own event is still to come, or one that held only attachments so far.
    private func folderOfNewNoteIsUnlisted(_ url: URL) -> Bool {
        let folder = url.deletingLastPathComponent().resolvingSymlinksInPath()
        guard FileManager.default.fileExists(atPath: url.path), !observedFolders.contains(folder.path) else { return false }
        folderChanged(folder)
        return true
    }

    private func scheduleFolderCheck() {
        guard !isFolderCheckScheduled else { return }
        isFolderCheckScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.folderCheckDelay) { [weak self] in
            Task { @MainActor [weak self] in self?.checkFolders() }
        }
    }

    private func checkFolders() {
        isFolderCheckScheduled = false
        guard !UserDataService.instance.fsUpdatesDisabled else {
            scheduleFolderCheck()
            return
        }
        // MiaoYan's own move is done on disk before the folders here follow.
        if storage.deferUntilFolderMoveFinishes({ [weak self] in self?.scheduleFolderCheck() }) { return }
        // Git writes many folders of its own, none of them listed.
        var paths = changedFolders.filter { storage.nearestFolder(to: $0) != nil }
        var whole = unreadFolders
        changedFolders.removeAll()
        unreadFolders.removeAll()
        guard !paths.isEmpty || !whole.isEmpty else { return }
        whole.formUnion(storage.replacedFolders().map(\.url.path))
        let isBelowWhole = { (path: String) in whole.contains { path == $0 || path.hasPrefix($0 + "/") } }
        let foldersToRead = { [storage] in storage.getProjects().filter { !$0.isTrash && isBelowWhole($0.url.path) } }
        if !whole.isEmpty { paths.formUnion(foldersToRead().map(\.url.path)) }
        // One that went is looked for by number, its new place first.
        for folder in storage.missingFolders() {
            guard let id = folder.fileID, let url = Storage.currentURL(of: id, movedFrom: folder.listedURL) else { continue }
            paths.insert(url.deletingLastPathComponent().path)
        }
        storage.registerFolders(near: paths)
        storage.rememberFolderIDs()
        if !whole.isEmpty {
            for folder in foldersToRead() { storage.loadedProjectInfo[folder.url.path] = nil }
        }
        let removed = storage.missingFolders()
        if followedFolders != nil || !whole.isEmpty { listArrivedNotes(storage.loadUnreadFolders()) }
        for folder in removed { removeFolder(folder) }
        if !whole.isEmpty {
            for note in storage.noteList
            where isBelowWhole(note.url.path) && (note.isContentLoaded || Storage.isGone(note.url)) && !storage.isUnreachable(note.project) {
                recheckPath(note.url)
            }
        }
        showFollowedFolders()
    }

    /// The folder is gone from disk, or from the library. Its notes go on
    /// where their files went, or are let go like single ones.
    private func removeFolder(_ folder: Project) {
        var isSaid = false
        for note in storage.notes(inside: folder) where Storage.isGone(note.url) {
            heldNotes[ObjectIdentifier(note)] = nil
            if note.followMovedFile() || followArrivedFile(note) { continue }
            isSaid = isSaid || note.announcedMissingFile
            if let notice = note.keepTextOfMissingFile(buffer: unsavedBuffer(of: note), isLast: true), !isSaid {
                isSaid = true
                delegate?.fsToast(notice, style: .failure)
            }
            note.discardPendingSave()
            noteDeparted(note)
        }
        let notes = storage.notes(inside: folder)
        storage.removeBy(project: folder)
        delegate?.fsRemove(notes)
        var change = followedFolders ?? FollowedFolders()
        if folder.linkURL != nil { change.linksChanged = true }
        followedFolders = change
    }

    private func foldersFollowed(added: [Project], moved: [Project]) {
        let isFirst = followedFolders == nil
        var change = followedFolders ?? FollowedFolders()
        change.added += added
        change.moved += moved
        // What a link opens can be outside the folders watched so far.
        if added.contains(where: { $0.linkURL != nil }) { change.linksChanged = true }
        followedFolders = change
        guard isFirst else { return }
        // A save that looked for its file found them, not a folder check.
        Task { @MainActor [weak self] in
            guard let self, self.followedFolders != nil else { return }
            self.listArrivedNotes(self.storage.loadUnreadFolders())
            self.showFollowedFolders()
        }
    }

    private func listArrivedNotes(_ notes: [Note]) {
        // A folder just linked brings notes that were there all along.
        let links = followedFolders?.added.filter { $0.linkURL != nil } ?? []
        var arrived: [Note] = []
        defer { downloadArrivedNotes(arrived) }
        for note in notes {
            guard !takesUpDepartedNote(note.url) else { continue }
            if !links.contains(where: { note.project.isDescendant(of: $0) }) { arrived.append(note) }
            AppEnvironment.current.wikilinkIndex.noteArrived(title: note.title, url: note.url)
            arrivedNotes.append(note)
        }
    }

    private func showFollowedFolders() {
        guard let change = followedFolders else {
            if !arrivedNotes.isEmpty { showArrivedNotes() }
            return
        }
        followedFolders = nil
        if change.linksChanged { restart() }
        let show: @MainActor @Sendable () -> Void = { [weak self] in
            guard let self else { return }
            if self.arrivedNotes.isEmpty { self.delegate?.fsReloadSidebar() } else { self.showArrivedNotes() }
        }
        if let open = EditTextView.note, change.moved.contains(where: { open.project.isDescendant(of: $0) }) {
            // Selected at its new path before the sidebar lists again.
            delegate?.fsReloadList(selecting: open, completion: show)
        } else {
            show()
        }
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
        for note in listed {
            // Edited in the same moment, its text is older than its file's.
            recheckNote(note)
            delegate?.fsReload(note)
        }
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
        // The name belongs to another note's file now: read here, that text
        // would become this note's.
        if note.followMovedFile() { return }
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

        // Deleted and made again on another device, or an edit iCloud brought
        // as a new file: online only, but no eviction, which keeps the file's
        // number.
        var isReplacedOnline = false
        if Self.evictsInPlace, isOnlineOnly(note.url), let known = note.fileID, let there = FileIdentity(at: note.url), there.inode != known.inode {
            isReplacedOnline = true
            note.fileID = there
            if isOpen(note.url) { startDownload(note.url) } else { downloadArrivedNotes([note]) }
        }

        // A note whose body was never read has nothing in memory to go stale:
        // opening it reads the disk. Comparing its empty buffer with the file
        // called every such note changed, so each iCloud touch loaded bodies
        // and reloaded the list, which dropped the selection.
        guard note.isContentLoaded else {
            // Saved by another app, it is usually a new file.
            note.fileID = FileIdentity(at: note.url) ?? note.fileID
            // Refresh disk mtime so modification-date sorting floats notes
            // edited on another device to the top without loading their body.
            note.loadModifiedLocalAt()
            // The index reads it, off the main thread: a note indexed by its
            // title while only online gets its links once downloaded.
            if !note.isTrash(), !note.project.isExternal {
                AppEnvironment.current.wikilinkIndex.noteArrived(title: note.title, url: note.url)
            }
            delegate?.fsReload(note)
            return
        }

        if isOnlineOnly(note.url) {
            // Avoid synchronously blocking the main thread while iCloud
            // materializes a dataless file; request download off-main so the
            // follow-up event reloads the local bytes without stalling UI.
            // A note not open was evicted and stays online: opening it reads
            // the file, again if it changed meanwhile. One with text still to
            // save is fetched, so that save can keep what the file held.
            if !Self.evictsInPlace || isOpen(note.url) || note.needsSave {
                if !isReplacedOnline { startDownload(note.url) }
            } else if note.invalidateIfChangedOnDisk() {
                reloadNote(note: note)
            }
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

    nonisolated static let conflictsFolderName = ".miaoyan-conflicts"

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
        // library, so its backups go to the app's own support folder. So do
        // those written while the library is gone: an empty one made again at
        // the old path would pass for the real one, its folders look deleted,
        // and the next launch opens it.
        let conflictsRoot: URL
        let storageRoot = storage.getDefault()?.url ?? UserDefaultsManagement.storageUrl
        if UserDefaultsManagement.isSingleMode || note.project.isExternal || storageRoot.map(Storage.isGone) == true {
            conflictsRoot = NoteVersionManager.shared.supportFolder.appendingPathComponent(Self.conflictsFolderName, isDirectory: true)
        } else if let storageRoot {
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
        // One in the library cannot be written over while that is gone.
        let reused = earlier.flatMap { $0.deletingLastPathComponent().path == conflictsRoot.path ? $0 : nil }
        let backupURL = reused ?? conflictsRoot.appendingPathComponent(prefix + suffix)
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

    /// The new watcher starts before the old one stops, so nothing that
    /// happens in between is missed.
    public func restart() {
        let old = watcher
        cloudSyncBox.stop()
        start()
        old?.stop()
    }

    // MARK: - iCloud Active Sync & Foreground Reconciliation

    /// A metadata delta from `NSMetadataQuery` over the app's ubiquity container.
    struct CloudCatalogDelta: Sendable {
        let added: [URL]
        let changed: [URL]
        let removed: [URL]
        /// Items asked for at once: a local copy older than the one in iCloud.
        let needsDownload: [URL]
        /// Added or changed items with no local copy. Being evicted is such a
        /// change, so only the open note is fetched; one another device added
        /// is when it joins the list (`downloadArrivedNotes`).
        var onlineOnly: [URL] = []
    }

    enum CloudRequest { case always, ifOpen }

    /// Whether macOS evicts a file in place, leaving it listed. Before macOS
    /// 14 it leaves only a placeholder, and the note would be gone from the
    /// list.
    nonisolated private static var evictsInPlace: Bool {
        if #available(macOS 14, *) { return true }
        return false
    }

    /// When an added or changed catalog item is asked for, nil for never.
    /// Asked for whole, a folder may bring down its evicted notes.
    nonisolated static func cloudRequest(
        status: String?, isFolder: Bool, isDownloading: Bool, evictsInPlace: Bool = evictsInPlace
    ) -> CloudRequest? {
        guard !isDownloading, let status, status != NSMetadataUbiquitousItemDownloadingStatusCurrent else { return nil }
        guard evictsInPlace else { return .always }
        guard !isFolder else { return nil }
        return status == NSMetadataUbiquitousItemDownloadingStatusDownloaded ? .always : .ifOpen
    }

    nonisolated private static func cloudRequest(for item: NSMetadataItem) -> CloudRequest? {
        cloudRequest(
            status: item.value(forAttribute: NSMetadataUbiquitousItemDownloadingStatusKey) as? String,
            isFolder: item.value(forAttribute: NSMetadataItemContentTypeKey) as? String == "public.folder",
            isDownloading: item.value(forAttribute: NSMetadataUbiquitousItemIsDownloadingKey) as? Bool ?? false)
    }

    private func isOpen(_ url: URL) -> Bool {
        EditTextView.note?.url.resolvingSymlinksInPath().path == url.resolvingSymlinksInPath().path
    }

    /// Unwraps an iCloud placeholder `.Name.md.icloud` to `Name.md` when the
    /// unwrapped file has an allowed note extension and is outside Trash and
    /// conflict backups.
    nonisolated static func ubiquitousPlaceholderTarget(for url: URL, allowedExtensions: [String]) -> URL? {
        let name = url.lastPathComponent
        guard name.hasPrefix("."), name.lowercased().hasSuffix(".icloud"), name.count > ".icloud".count + 1 else {
            return nil
        }
        guard !url.pathComponents.contains(conflictsFolderName),
            !url.pathComponents.contains(where: { $0.caseInsensitiveCompare("Trash") == .orderedSame })
        else { return nil }
        let unwrapped = String(name.dropFirst().dropLast(".icloud".count))
        let ext = (unwrapped as NSString).pathExtension.lowercased()
        guard allowedExtensions.contains(ext) else { return nil }
        return url.deletingLastPathComponent().appendingPathComponent(unwrapped)
    }

    private func handleUbiquitousPlaceholder(_ url: URL, target: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        startDownload(url)
        let folder = target.deletingLastPathComponent().resolvingSymlinksInPath()
        if !observedFolders.contains(folder.path) {
            folderChanged(folder)
        }
    }

    private func startCloudSyncMonitorsIfNeeded() {
        cloudSyncBox.stop()
        // Never attach live iCloud queries or background polling under XCTest.
        guard UserDefaultsManagement.testLibrary == nil else { return }
        guard let root = storage.getDefault() else { return }

        if let containerRoot = UserDefaultsManagement.iCloudDocumentsContainer,
            root.url.path == containerRoot.path || root.url.path.hasPrefix(containerRoot.path + "/")
        {
            startUbiquitousMetadataQuery(libraryRoot: root.url.path)
            return
        }

        // Direct-download builds lack the ubiquity container entitlement, so
        // `NSMetadataQueryUbiquitousDocumentsScope` returns nothing even when
        // the library sits in iCloud Drive. Poll metadata gently only while the
        // app is active so remote edits and folders surface without needing
        // Finder or a relaunch.
        if root.isCloudDrive {
            cloudSyncBox.pollTask = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: UInt64(Self.cloudPollInterval * 1_000_000_000))
                    guard !Task.isCancelled, let self else { return }
                    guard NSApp.isActive else { continue }
                    await self.reconcileFromDiskNow(respectThrottle: true)
                }
            }
        }
    }

    private func startUbiquitousMetadataQuery(libraryRoot: String) {
        let query = NSMetadataQuery()
        query.predicate = NSPredicate(
            format: "%K == 'public.folder' OR %K ENDSWITH[c] '.md' OR %K ENDSWITH[c] '.markdown' OR %K ENDSWITH[c] '.txt'",
            NSMetadataItemContentTypeKey,
            NSMetadataItemFSNameKey,
            NSMetadataItemFSNameKey,
            NSMetadataItemFSNameKey
        )
        query.searchScopes = [NSMetadataQueryUbiquitousDocumentsScope]

        let updateObserver = NotificationCenter.default.addObserver(
            forName: .NSMetadataQueryDidUpdate,
            object: query,
            queue: .main
        ) { [weak self] notification in
            let delta = Self.extractCloudDelta(from: notification, libraryRoot: libraryRoot)
            MainActor.assumeIsolated {
                self?.applyCloudCatalogDelta(delta)
            }
        }

        let finishObserver = NotificationCenter.default.addObserver(
            forName: .NSMetadataQueryDidFinishGathering,
            object: query,
            queue: .main
        ) { [weak self] notification in
            let staleURLs: [URL]
            if let finishedQuery = notification.object as? NSMetadataQuery {
                staleURLs = Self.extractStaleDownloadedURLs(from: finishedQuery, libraryRoot: libraryRoot)
            } else {
                staleURLs = []
            }
            MainActor.assumeIsolated {
                guard let self else { return }
                for url in staleURLs { self.startDownload(url) }
                Task { @MainActor [weak self] in
                    await self?.reconcileFromDiskNow(respectThrottle: false)
                }
            }
        }

        cloudSyncBox.observers = [updateObserver, finishObserver]
        cloudSyncBox.query = query
        query.start()
    }

    nonisolated private static func extractCloudDelta(from notification: Notification, libraryRoot: String) -> CloudCatalogDelta {
        struct CloudEntry {
            let url: URL
            let request: CloudRequest?
        }
        func entries(for key: String) -> [CloudEntry] {
            guard let items = notification.userInfo?[key] as? [NSMetadataItem] else { return [] }
            return items.compactMap { item in
                guard let url = item.value(forAttribute: NSMetadataItemURLKey) as? URL else { return nil }
                let path = url.path
                guard path == libraryRoot || path.hasPrefix(libraryRoot + "/") else { return nil }
                guard !url.pathComponents.contains(conflictsFolderName) else { return nil }
                return CloudEntry(url: url, request: cloudRequest(for: item))
            }
        }

        let added = entries(for: NSMetadataQueryUpdateAddedItemsKey)
        let changed = entries(for: NSMetadataQueryUpdateChangedItemsKey)
        let removed = entries(for: NSMetadataQueryUpdateRemovedItemsKey)

        var needsDownload: [URL] = []
        var onlineOnly: [URL] = []
        for entry in added + changed {
            if entry.url.pathComponents.contains(where: { $0.caseInsensitiveCompare("Trash") == .orderedSame }) {
                continue
            }
            switch entry.request {
            case .always: needsDownload.append(entry.url)
            case .ifOpen: onlineOnly.append(entry.url)
            case nil: break
            }
        }

        return CloudCatalogDelta(
            added: added.map(\.url),
            changed: changed.map(\.url),
            removed: removed.map(\.url),
            needsDownload: needsDownload,
            onlineOnly: onlineOnly
        )
    }

    nonisolated private static func extractStaleDownloadedURLs(from query: NSMetadataQuery, libraryRoot: String) -> [URL] {
        query.disableUpdates()
        defer { query.enableUpdates() }
        var stale: [URL] = []
        for index in 0..<query.resultCount {
            guard let item = query.result(at: index) as? NSMetadataItem,
                let url = item.value(forAttribute: NSMetadataItemURLKey) as? URL
            else { continue }
            let path = url.path
            guard path == libraryRoot || path.hasPrefix(libraryRoot + "/") else { continue }
            if url.pathComponents.contains(where: { $0 == conflictsFolderName || $0.caseInsensitiveCompare("Trash") == .orderedSame }) {
                continue
            }
            let status = item.value(forAttribute: NSMetadataUbiquitousItemDownloadingStatusKey) as? String
            // Only pull stale local copies (.downloaded -> newer version exists
            // in cloud); leave untouched .notDownloaded items online.
            if status == NSMetadataUbiquitousItemDownloadingStatusDownloaded, cloudRequest(for: item) == .always {
                stale.append(url)
            }
        }
        return stale
    }

    /// Processes a cloud catalog update from `NSMetadataQuery` (or tests):
    /// starts downloading stale items and the open note, and reconciles paths
    /// so updates never depend on `FSEventStream` alone.
    func applyCloudCatalogDelta(_ delta: CloudCatalogDelta) {
        for url in delta.needsDownload + delta.onlineOnly.filter(isOpen) {
            startDownload(url)
        }
        for url in delta.removed + delta.added + delta.changed {
            if storage.deferDuringFolderMove(at: url, handler: { [weak self] url in self?.recheckPath(url) }) {
                continue
            }
            if let target = Self.ubiquitousPlaceholderTarget(for: url, allowedExtensions: storage.allowedExtensions) {
                handleUbiquitousPlaceholder(url, target: target)
                continue
            }
            let isNoteName = storage.allowedExtensions.contains(url.pathExtension.lowercased())
            if !isNoteName {
                let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                let isRegistered = storage.getProjects().contains { $0.url.path == url.path }
                if isDir || isRegistered {
                    folderChanged(url)
                }
                continue
            }
            guard !UserDataService.instance.fsUpdatesDisabled else {
                holdWhileTyping(url)
                continue
            }
            if FileManager.default.fileExists(atPath: url.path), folderOfNewNoteIsUnlisted(url) {
                continue
            }
            recheckPath(url)
        }
    }

    /// Called when the app or window activates or wakes from sleep. Throttled
    /// and skipped while typing or moving folders.
    func reconcileOnActivation() {
        guard UserDefaultsManagement.testLibrary == nil else { return }
        Task { @MainActor [weak self] in
            await self?.reconcileFromDiskNow(respectThrottle: true)
        }
    }

    private struct DiskNoteSnapshot: Sendable {
        let url: URL
        let mtime: Date
    }

    private struct DiskLibrarySnapshot: Sendable {
        let rootPath: String
        let directories: Set<String>
        let notes: [String: DiskNoteSnapshot]
        let downloadURLs: [URL]
        let trashHasNotes: Bool
    }

    /// Reconciles folders, notes, and stale iCloud items against disk without
    /// blocking the main thread or downloading untouched online-only notes.
    func reconcileFromDiskNow(respectThrottle: Bool = false) async {
        guard !isReconciling else { return }
        guard !UserDataService.instance.fsUpdatesDisabled, !storage.isMovingFolder else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if respectThrottle, now - lastReconcileAt < Self.reconcileMinInterval { return }

        if UserDefaultsManagement.isSingleMode {
            lastReconcileAt = now
            if let open = EditTextView.note, !open.hasPendingSave, !open.needsSave {
                recheckNote(open)
            }
            return
        }

        guard let root = storage.getDefault(), !Storage.isGone(root.url) else { return }
        isReconciling = true
        lastReconcileAt = now
        defer { isReconciling = false }

        let rootURL = root.url
        let extensions = storage.allowedExtensions
        let linkedRoots = storage.getProjects().compactMap { $0.linkURL != nil && !$0.isTrash ? $0.url : nil }
        let trashURL = storage.getDefaultTrash()?.url
        let openNotePath = EditTextView.note?.url.resolvingSymlinksInPath().path

        let snapshot = await Task.detached(priority: .utility) {
            Self.snapshotLibraryOnDisk(
                rootURL: rootURL,
                linkedRoots: linkedRoots,
                trashURL: trashURL,
                openNotePath: openNotePath,
                allowedExtensions: extensions
            )
        }.value

        guard !UserDataService.instance.fsUpdatesDisabled, !storage.isMovingFolder else { return }
        guard storage.getDefault()?.url.path == snapshot.rootPath else { return }
        applyDiskSnapshot(snapshot)
    }

    nonisolated private static func snapshotLibraryOnDisk(
        rootURL: URL,
        linkedRoots: [URL],
        trashURL: URL?,
        openNotePath: String?,
        allowedExtensions: [String]
    ) -> DiskLibrarySnapshot {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [
            .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey,
            .contentModificationDateKey, .ubiquitousItemDownloadingStatusKey,
        ]
        var directories: Set<String> = []
        var notes: [String: DiskNoteSnapshot] = [:]
        var downloadURLs: [URL] = []
        var visited: Set<String> = []
        var queue: [(url: URL, depth: Int)] = [(rootURL, 0)] + linkedRoots.map { ($0, 1) }

        while !queue.isEmpty {
            let (dir, depth) = queue.removeFirst()
            let resolvedDir = dir.resolvingSymlinksInPath().path
            guard visited.insert(resolvedDir).inserted else { continue }
            guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else { continue }

            for name in names {
                let item = dir.appendingPathComponent(name)
                if name.hasPrefix(".") {
                    if ubiquitousPlaceholderTarget(for: item, allowedExtensions: allowedExtensions) != nil {
                        downloadURLs.append(item)
                    }
                    continue
                }
                guard let values = try? item.resourceValues(forKeys: Set(keys)) else { continue }
                let isLink = values.isSymbolicLink == true
                let isDir: Bool
                let isPackage: Bool
                if isLink {
                    let target = item.resolvingSymlinksInPath()
                    var flag = ObjCBool(false)
                    isDir = fm.fileExists(atPath: target.path, isDirectory: &flag) && flag.boolValue
                    isPackage = (try? target.resourceValues(forKeys: [.isPackageKey]).isPackage) ?? true
                } else {
                    isDir = values.isDirectory == true
                    isPackage = values.isPackage == true
                }

                if isDir, !isPackage {
                    guard !Storage.isNeverListed(name), name != ".cache" else { continue }
                    let resolvedChild = item.resolvingSymlinksInPath()
                    if Storage.isHiddenAssetsFolder(resolvedChild, allowedExtensions: allowedExtensions) { continue }
                    if isAttachmentOnlyDirectory(resolvedChild, allowedExtensions: allowedExtensions) { continue }
                    directories.insert(resolvedChild.path)
                    if depth < 15 {
                        queue.append((resolvedChild, depth + 1))
                    }
                } else if !isDir, allowedExtensions.contains(item.pathExtension.lowercased()) {
                    let noteURL = Storage.resolvingFolder(of: item)
                    let mtime = values.contentModificationDate ?? Date.distantPast
                    notes[noteURL.path] = DiskNoteSnapshot(url: noteURL, mtime: mtime)
                    if let status = values.ubiquitousItemDownloadingStatus {
                        let isOpen = openNotePath == noteURL.resolvingSymlinksInPath().path
                        if status == .downloaded || (isOpen && status != .current) {
                            downloadURLs.append(noteURL)
                        }
                    }
                }
            }
        }

        let trashHasNotes: Bool
        if let trashURL, let items = try? fm.contentsOfDirectory(at: trashURL, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) {
            trashHasNotes = items.contains { allowedExtensions.contains($0.pathExtension.lowercased()) }
        } else {
            trashHasNotes = false
        }

        return DiskLibrarySnapshot(
            rootPath: rootURL.path,
            directories: directories,
            notes: notes,
            downloadURLs: downloadURLs,
            trashHasNotes: trashHasNotes
        )
    }

    nonisolated private static func isAttachmentOnlyDirectory(_ url: URL, allowedExtensions: [String]) -> Bool {
        guard
            let entries = try? FileManager.default.contentsOfDirectory(
                at: url,
                includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
                options: [.skipsHiddenFiles]
            ),
            !entries.isEmpty
        else { return false }
        for entry in entries {
            let values = try? entry.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
            if values?.isDirectory == true && values?.isPackage != true { return false }
            if allowedExtensions.contains(entry.pathExtension.lowercased()) { return false }
        }
        return true
    }

    private func applyDiskSnapshot(_ snapshot: DiskLibrarySnapshot) {
        for url in snapshot.downloadURLs {
            startDownload(url)
        }

        let knownFolders = Set(
            storage.getProjects()
                .filter { !$0.isRoot && !$0.isTrash && !$0.isExternal }
                .map(\.url.path)
        )
        let addedFolders = snapshot.directories.subtracting(knownFolders)
        let removedFolders = knownFolders.subtracting(snapshot.directories)
        if !addedFolders.isEmpty || !removedFolders.isEmpty {
            for path in addedFolders.union(removedFolders) {
                changedFolders.insert(URL(fileURLWithPath: path).deletingLastPathComponent().path)
            }
            checkFolders()
        }

        // Notes that appeared or changed while FSEvents was silent.
        for (_, item) in snapshot.notes {
            if let existing = storage.getBy(url: item.url) {
                guard !existing.hasPendingSave, !existing.needsSave else { continue }
                let changed: Bool
                if existing.isContentLoaded {
                    if let knownStamp = existing.diskState?.stamp, let currentStamp = Note.stamp(at: item.url) {
                        changed = currentStamp != knownStamp
                    } else {
                        changed = abs(item.mtime.timeIntervalSince(existing.modifiedLocalAt)) > 0.5
                    }
                } else {
                    changed = abs(item.mtime.timeIntervalSince(existing.modifiedLocalAt)) > 0.5
                }
                if changed {
                    reloadNote(note: existing)
                }
            } else if storage.getProjectBy(url: item.url) != nil {
                importNote(item.url)
            }
        }

        // Notes removed elsewhere while FSEvents was silent.
        let missing = storage.noteList.filter { note in
            !note.isTrash() && !note.project.isExternal
                && !storage.isUnreachable(note.project)
                && snapshot.notes[note.url.path] == nil
                && Storage.isGone(note.url)
        }
        for note in missing {
            noteFileGone(note)
        }

        if let previousTrash = lastKnownTrashHasNotes, previousTrash != snapshot.trashHasNotes {
            delegate?.fsReloadSidebar()
        }
        lastKnownTrashHasNotes = snapshot.trashHasNotes
    }
}
