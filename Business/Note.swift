import Cocoa
import Darwin
import Foundation
import LocalAuthentication
import MiaoYanCore

@MainActor
public class Note: NSObject {
    @objc var title: String = ""
    var project: Project
    var container: NoteContainer = .none
    var type: NoteType = .markdown
    var url: URL

    var content: NSMutableAttributedString = .init()
    var creationDate: Date? = Date()
    var sharedStorage = Storage.sharedInstance()
    private static let dateFormatter = DateFormatter()
    let undoManager = UndoManager()

    public var name: String = ""
    public var preview: String = ""

    public var isPinned: Bool = false
    public var modifiedLocalAt = Date()
    /// The file as this app last read or wrote it. A save checks the file
    /// against it before writing: an edit made elsewhere since then is
    /// kept as a backup, not written over (`keepVersionWrittenElsewhere`).
    var diskState: DiskState? {
        didSet { fileID = FileIdentity(at: url) ?? fileID }
    }
    /// Which file this note is, to find it again after a rename or a move
    /// made outside MiaoYan (`followMovedFile`).
    var fileID: FileIdentity?
    struct DiskState {
        let stamp: FileStamp?
        /// Every byte hashed; the stamp only spares the read.
        let digest: Int
    }
    /// The file's inode, size and modification time. Another writer can put
    /// the date back but not the inode a replace makes: a rename on another
    /// Mac kept the size and the date, and iCloud brought it in as a new
    /// file. The status change time is left out, since the caret kept in
    /// an extended attribute moves it on every pause in typing.
    struct FileStamp: Equatable, Sendable {
        let inode: UInt64
        let size: Int64
        let modified: [Int]
    }
    /// The digest of the version last kept from elsewhere, so a save that
    /// keeps failing does not back the same one up again on every retry.
    private var keptElsewhereDigest: Int?

    public var imageUrl: [URL]?
    public var isParsed = false
    private(set) var isContentLoaded = false {
        didSet {
            guard isContentLoaded != oldValue else { return }
            let resolved = url.resolvingSymlinksInPath().path
            if isContentLoaded {
                sharedStorage.residentNotePaths.insert(resolved)
            } else {
                sharedStorage.residentNotePaths.remove(resolved)
            }
        }
    }
    /// True when the file exists but could not be read (an iCloud placeholder
    /// opened offline, a permission or provider error). The buffer then holds
    /// nothing of the real text, so every write is refused until a read
    /// succeeds; saving it would replace the file with an empty note.
    private(set) var readFailed = false
    /// True when the file may be UTF-8 with invalid bytes
    /// (`NoteText.mayBeDamagedUTF8`). The buffer shows them as U+FFFD, or for a
    /// short note that may as well be a legacy encoding the legacy reading;
    /// saving either would drop the original bytes, so the note stays
    /// read-only until it reads cleanly.
    private(set) var hasDamagedText = false
    /// The buffer is not the file's text, so the note is read-only and every
    /// write is refused; the editor, move and version restore check this.
    /// Duplicate checks only `readFailed`: a damaged note's text is there to
    /// copy into a new file, and the original is not written.
    var loadFailed: Bool { readFailed || hasDamagedText }
    /// Why the editor opened the note read-only, for its toast.
    var readOnlyNotice: String? {
        if readFailed { return I18n.str("This note could not be read, so it was left as it is") }
        if hasDamagedText { return I18n.str("This note's text encoding could not be determined, so it opened read-only") }
        return nil
    }

    // Debounce for save operations
    private var saveWorkItem: DispatchWorkItem?
    private var hasUnpersistedChanges = false
    private var isRetired = false
    private var allowsInitialFileCreation = false
    /// A save refused because the file is gone has told the user once; a
    /// successful write re-arms it.
    private(set) var announcedMissingFile = false
    /// The backup of text whose file is gone, written over while typing goes
    /// on rather than one more file for every save refused.
    private var missingFileBackup: URL?
    /// A write that failed (disk full, no permission) has been reported; the
    /// debounced save retries every 1.5 s while typing, and each retry used to
    /// raise the same sheet again. A successful write re-arms it.
    private(set) var announcedWriteFailure = false
    /// Reports a failed write. Tests replace it to count the reports.
    static var showWriteFailure: @MainActor (Error) -> Void = { error in
        MiaoYanAlert.show(
            message: I18n.str("Save Failed"),
            informativeText: I18n.str(error.localizedDescription),
            style: .warning
        )
    }
    /// Shows a failed save as a toast in the front window; false when no
    /// window could show it. Tests replace it to see the message.
    static var showFailure: @MainActor (String) -> Bool = { message in
        guard let controller = (NSApp.mainWindow ?? NSApp.keyWindow)?.contentViewController else { return false }
        controller.toast(message: message, style: .failure)
        return true
    }
    /// The directory is between its old and new paths; retain edits until relocation finishes.
    var isMovingWithFolder = false
    public var hasPendingSave: Bool {
        guard !isRetired else { return false }
        return saveWorkItem.map { !$0.isCancelled } == true
    }
    var needsSave: Bool {
        !isRetired && hasUnpersistedChanges
    }

    /// Drops edits not yet written, for Reload from Disk: otherwise the
    /// debounced save fired after the reload and wrote the old text back.
    func discardPendingSave() {
        saveWorkItem?.cancel()
        saveWorkItem = nil
        hasUnpersistedChanges = false
    }

    private var decryptedTemporarySrc: URL?
    public var ciphertextWriter = OperationQueue()

    init(url: URL, with project: Project) {
        ciphertextWriter.maxConcurrentOperationCount = 1
        ciphertextWriter.qualityOfService = .userInteractive

        self.url = url
        self.project = project
        allowsInitialFileCreation = !FileManager.default.fileExists(atPath: url.path)
        fileID = FileIdentity(at: url)

        super.init()

        parseURL(loadProject: false)
    }

    init(
        name: String? = nil,
        project: Project? = nil,
        type: NoteType? = nil
    ) {
        ciphertextWriter.maxConcurrentOperationCount = 1
        ciphertextWriter.qualityOfService = .userInteractive

        let resolvedProject = project ?? Storage.sharedInstance().getMainProject()
        let resolvedName =
            (name?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? name!
            : String()

        self.project = resolvedProject
        self.name = resolvedName

        self.type = type ?? .markdown
        let ext = self.type.fileExtension

        url = NameHelper.getUniqueFileName(
            name: resolvedName,
            project: resolvedProject,
            ext: ext)
        allowsInitialFileCreation = true

        super.init()
        parseURL()
    }

    public func hasTitle() -> Bool {
        true
    }

    public func getURL() -> URL {
        decryptedTemporarySrc ?? url
    }

    public func loadProject(url: URL) {
        self.url = url

        if let project = sharedStorage.getProjectBy(url: url) {
            self.project = project
        }
    }

    func load() {
        guard !keepsUnsavedText() else { return }
        if let read = readContent() {
            adoptReadContent(read.text, damaged: read.damaged, stamp: read.stamp, digest: read.digest)
            loadModifiedLocalAt()
            return
        }
        markLoadFailure(context: "Note.load")
    }

    func loadAsync() async {
        guard !keepsUnsavedText() else { return }
        if let read = await readContentAsync() {
            // Typed while the file was being read.
            guard !keepsUnsavedText() else { return }
            adoptReadContent(read.text, damaged: read.damaged, stamp: read.stamp, digest: read.digest)
            loadModifiedLocalAt()
            return
        }
        // A failed read would refuse every save of what was typed meanwhile.
        guard !keepsUnsavedText() else { return }
        markLoadFailure(context: "Note.loadAsync")
    }

    /// Text waiting to be saved is newer than the file, so a read never
    /// replaces it.
    private func keepsUnsavedText() -> Bool {
        guard hasUnpersistedChanges, !isRetired else { return false }
        isContentLoaded = true
        return true
    }

    /// Every successful read goes through here, so a body changed on disk by
    /// another app or device also refreshes the backlinks it contributes.
    private func adoptReadContent(_ attributedString: NSAttributedString, damaged: Bool, stamp: FileStamp?, digest: Int) {
        content = NSMutableAttributedString(attributedString: attributedString)
        diskState = DiskState(stamp: stamp, digest: digest)
        isContentLoaded = true
        readFailed = false
        hasDamagedText = damaged
        // The index is keyed by title; a file opened from outside the
        // library would stand in for a library note of the same name.
        if !isTrash(), !project.isExternal {
            WikilinkIndex.shared.updateNote(title: title, content: content.string, url: url)
        }
    }

    /// A missing file is a new or deleted note, not a failed read; only a
    /// file that exists and still could not be read blocks saving.
    private func markLoadFailure(context: String) {
        isContentLoaded = false
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        readFailed = true
        let error = CocoaError(.fileReadUnknown, userInfo: [NSFilePathErrorKey: url.path])
        AppDelegate.trackError(error, context: context)
    }

    func reload() -> Bool {
        guard let modifiedAt = getFileModifiedDate() else {
            return false
        }

        if modifiedAt != modifiedLocalAt {
            if let read = readContent() {
                adoptReadContent(read.text, damaged: read.damaged, stamp: read.stamp, digest: read.digest)
                undoManager.removeAllActions()
            } else {
                markLoadFailure(context: "Note.reload")
            }
            loadModifiedLocalAt()
            return true
        }

        return false
    }

    public func forceReload() {
        if let read = readContent() {
            adoptReadContent(read.text, damaged: read.damaged, stamp: read.stamp, digest: read.digest)
            loadModifiedLocalAt()
            undoManager.removeAllActions()
            return
        }
        markLoadFailure(context: "Note.forceReload")
    }

    /// Re-reads a resident note whose file changed on disk since this app
    /// last read or wrote it, when there are no local edits waiting. File
    /// events are paused while typing, so a sync that lands then is never
    /// delivered; without this the stale text is shown and saved back over
    /// the synced version on the next switch. Only marks the text stale, so
    /// the caller's async load reads the file off the main thread.
    @discardableResult
    func invalidateIfChangedOnDisk() -> Bool {
        guard !isRetired, isContentLoaded, !hasUnpersistedChanges, !hasPendingSave else { return false }
        let changedOnDisk: Bool
        if let knownStamp = diskState?.stamp, let currentStamp = Self.stamp(at: url) {
            changedOnDisk = currentStamp != knownStamp
        } else if let modifiedAt = getFileModifiedDate() {
            changedOnDisk = modifiedAt > modifiedLocalAt
        } else {
            return false
        }
        guard changedOnDisk else { return false }
        isContentLoaded = false
        undoManager.removeAllActions()
        return true
    }

    /// What every open does first: text changed elsewhere is read again, and
    /// versions iCloud set aside when two devices wrote at once, which nothing
    /// else on the Mac shows, are copied into version history.
    func checkDiskBeforeOpening() {
        invalidateIfChangedOnDisk()
        Task {
            guard await NoteVersionManager.shared.keepConflictVersions(of: url) > 0 else { return }
            _ = Self.showFailure(I18n.str("This note changed elsewhere. That version is in version history"))
        }
    }

    func loadModifiedLocalAt() {
        guard let modifiedAt = getFileModifiedDate() else {
            modifiedLocalAt = Date()
            return
        }

        modifiedLocalAt = modifiedAt
    }

    // Populates creation/modification dates and pin state directly from disk.
    // Used by Storage's sandbox fallback path (App Store builds whose deferred
    // directory enumeration drops the security-scoped extension) so a note
    // built outside loadProjects ends up with the same metadata fields set.
    func loadMetadataFromDisk() {
        loadModifiedLocalAt()
        creationDate = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate

        isPinned = PinSync.isPinned(url)
    }

    public func getExtensionForContainer() -> String {
        type.fileExtension
    }

    public func getFileModifiedDate() -> Date? {
        do {
            // The file a link points to, which saves write and reads read;
            // the link's own date never moved, so a synced change behind it
            // went unseen.
            let path = getURL().resolvingSymlinksInPath().path

            let attr = try FileManager.default.attributesOfItem(atPath: path)

            return attr[FileAttributeKey.modificationDate] as? Date
        } catch {
            AppDelegate.trackError(error, context: "Note.loadModificationDate")
            AppDelegate.trackError(error, context: "Note.getModificationDate")
            return nil
        }
    }

    func move(to: URL, project: Project? = nil) -> Bool {
        do {
            var destination = to

            // On a case-insensitive volume a case-only rename finds the note
            // itself at the destination; that is not a clash to rename around.
            if FileManager.default.fileExists(atPath: to.path), !Self.isSameFile(url, to) {
                guard let project = project ?? sharedStorage.getProjectBy(url: to) else { return false }

                let ext = getExtensionForContainer()
                destination = NameHelper.getUniqueFileName(name: title, project: project, ext: ext)
            }

            try FileManager.default.moveItem(at: url, to: destination)

            let restorePin = isPinned
            if isPinned {
                removePin()
            }

            overwrite(url: destination)

            if restorePin {
                addPin()
            }

        } catch {
            AppDelegate.trackError(error, context: "Note.moveFile")
            return false
        }

        return true
    }

    nonisolated static func isSameFile(_ a: URL, _ b: URL) -> Bool {
        let key: Set<URLResourceKey> = [.fileResourceIdentifierKey]
        guard let first = try? a.resourceValues(forKeys: key).fileResourceIdentifier,
            let second = try? b.resourceValues(forKeys: key).fileResourceIdentifier
        else { return false }
        return first.isEqual(second)
    }

    func getNewURL(name: String) -> URL {
        let escapedName =
            name
            .replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: "/", with: ":")

        var newUrl = url.deletingLastPathComponent()
        newUrl.appendPathComponent(escapedName + "." + url.pathExtension)
        return newUrl
    }

    public func remove() {
        if !isTrash(), !isEmpty() {
            _ = removeFile()
        } else {
            _ = removeFile()

            if isPinned {
                removePin()
            }
        }
    }

    public func getCursorPosition() -> Int? {
        var position: Int?

        let cursorData =
            (try? url.extendedAttribute(forName: AppIdentifier.cursorKey))
            ?? (try? url.extendedAttribute(forName: AppIdentifier.legacyCursorKey))
        if let data = cursorData {
            position = data.withUnsafeBytes { (ptr: UnsafeRawBufferPointer) -> Int in
                ptr.load(as: Int.self)
            }

            return position
        }

        return nil
    }

    public func isEmpty() -> Bool {
        content.length == 0
    }

    enum FileRemovalResult {
        case moved(destination: URL, original: URL)
        case hiddenFromMiaoYanTrash
    }

    /// `pins` is where a note deleted from the Trash loses its pin.
    func removeFile(completely: Bool = false, pins: PinCloud = PinSync.cloud) -> FileRemovalResult? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }

        if isTrash() {
            do {
                if Storage.isSystemTrashProject(project) {
                    // The app Trash is already the volume's system Trash.
                    // Calling trashItem again only renames the file in place
                    // ("note.md" -> "note 2.md"), so FSEvents imports it as
                    // a new note. Mark it as removed from MiaoYan instead; it
                    // stays recoverable in Finder's Trash and scans ignore the
                    // marker only while the file remains in a Trash project.
                    try url.setExtendedAttribute(
                        data: Data([1]),
                        forName: AppIdentifier.removedFromTrashKey)
                } else {
                    try FileManager.default.trashItem(at: url, resultingItemURL: nil)
                }
                // Gone from the library: a later note of this name in the
                // Trash must not come back pinned.
                pins.removed(url)
                NoteVersionManager.shared.removeVersions(for: self)
            } catch {
                AppDelegate.trackError(error, context: "Note.systemTrashError")
                return nil
            }
            return .hiddenFromMiaoYanTrash
        }

        do {
            // A note restored from Finder keeps its xattrs. Clear the marker
            // before a later soft delete so it appears in MiaoYan Trash again.
            try? url.removeExtendedAttribute(forName: AppIdentifier.removedFromTrashKey)

            guard let dst = Storage.sharedInstance().trashItem(url: url) else {
                var resultingItemUrl: NSURL?
                try FileManager.default.trashItem(at: url, resultingItemURL: &resultingItemUrl)

                guard let dst = resultingItemUrl else { return nil }

                let originalURL = url
                overwrite(url: dst as URL)
                return .moved(destination: url, original: originalURL)
            }

            try FileManager.default.moveItem(at: url, to: dst)

            let originalURL = url
            overwrite(url: dst)
            return .moved(destination: url, original: originalURL)

        } catch {
            AppDelegate.trackError(error, context: "Note.trashError")
        }

        return nil
    }

    @objc func getDateForLabel() -> String {
        guard
            let date = (project.sortBy == .creationDate || UserDefaultsManagement.sort == .creationDate)
                ? creationDate
                : modifiedLocalAt
        else { return String() }
        return NoteListDate.short(date, locale: Self.listDateLocale)
    }

    /// The app's own language, which can differ from the system's, with the
    /// system's region and 12 or 24-hour clock.
    static let listDateLocale = NoteListDate.displayLocale(language: Bundle.main.preferredLocalizations.first ?? "en")

    @objc func getCreationDateForLabel() -> String? {
        guard let creationDate = creationDate else { return nil }
        return Self.dateFormatter.formatTimeForDisplay(creationDate)
    }

    @objc func getCreateTime() -> String? {
        guard let createDate = creationDate else { return nil }
        return Self.dateFormatter.formatTimeForDisplay(createDate)
    }

    @objc func getUpdateTime() -> String? {
        guard let updateDate = getFileModifiedDate() else { return nil }
        return Self.dateFormatter.formatTimeForDisplay(updateDate)
    }

    @objc func getRelativePath() -> String? {
        url.path.replacingOccurrences(of: UserDefaultsManagement.storagePath ?? "", with: "")
    }

    /// A file read: its text, whether it was damaged UTF-8, its stamp taken
    /// before the read (a change landing during it then shows as one) and
    /// its digest.
    struct FileRead {
        let text: NSAttributedString
        let damaged: Bool
        let stamp: FileStamp?
        let digest: Int
    }

    /// The file's text and what it was read from, for a caller that adopts
    /// it itself without `load()` (the file watcher), so the read also
    /// decides whether the note is damaged, both ways: UTF-8 with invalid
    /// bytes, which `NoteText.decode` shows as U+FFFD, is not written back.
    func readFile() -> FileRead? {
        guard let read = readContent() else { return nil }
        hasDamagedText = read.damaged
        return read
    }

    private func readContent() -> FileRead? {
        guard let url = getContentFileURL() else { return nil }
        let stamp = Self.stamp(at: url)
        guard let data = try? Data(contentsOf: url) else { return nil }
        if let text = try? NSAttributedString(data: data, options: getDocOptions(), documentAttributes: nil) {
            return FileRead(text: text, damaged: false, stamp: stamp, digest: Self.digest(data))
        }
        guard let text = NoteText.decode(data) else { return nil }
        return FileRead(
            text: NSAttributedString(string: text), damaged: NoteText.mayBeDamagedUTF8(data), stamp: stamp, digest: Self.digest(data))
    }

    /// Every byte hashed; `Data`'s own hash reads only the first 80.
    nonisolated static func digest(_ data: Data) -> Int {
        var hasher = Hasher()
        data.withUnsafeBytes { hasher.combine(bytes: $0) }
        return hasher.finalize()
    }

    /// The stamp of the file at `url`, a link followed to its file.
    nonisolated static func stamp(at url: URL) -> FileStamp? {
        var info = stat()
        guard stat(url.path, &info) == 0 else { return nil }
        return FileStamp(
            inode: UInt64(info.st_ino), size: Int64(info.st_size),
            modified: [Int(info.st_mtimespec.tv_sec), info.st_mtimespec.tv_nsec])
    }

    private func readContentAsync() async -> FileRead? {
        guard let url = getContentFileURL() else { return nil }

        let read = await Task.detached(priority: .userInitiated) { () -> DecodedFile? in
            let stamp = Note.stamp(at: url)
            guard let data = try? Data(contentsOf: url), let text = NoteText.decode(data) else { return nil }
            return DecodedFile(text: text, damaged: NoteText.mayBeDamagedUTF8(data), stamp: stamp, digest: Note.digest(data))
        }.value

        guard let read else { return nil }

        let attrs: [NSAttributedString.Key: Any] = [
            .font: UserDefaultsManagement.noteFont as Any
        ]
        return FileRead(
            text: NSAttributedString(string: read.text, attributes: attrs), damaged: read.damaged, stamp: read.stamp, digest: read.digest)
    }

    private struct DecodedFile: Sendable {
        let text: String
        let damaged: Bool
        let stamp: FileStamp?
        let digest: Int
    }

    /// Notes what the file holds now, `bytes` being what was just read or
    /// written.
    func recordDiskState(of bytes: Data, stamp: FileStamp?? = nil) {
        diskState = DiskState(stamp: stamp ?? Self.stamp(at: url), digest: Self.digest(bytes))
    }

    /// The file's text when it no longer is what this app last read or
    /// wrote: another device or app changed it since.
    private func textWrittenElsewhere(since known: DiskState, at url: URL) -> (text: String, digest: Int)? {
        if let stamp = Self.stamp(at: url), stamp == known.stamp { return nil }
        guard let data = try? Data(contentsOf: url) else { return nil }
        let digest = Self.digest(data)
        guard digest != known.digest, let text = NoteText.decode(data) ?? String(bytes: data, encoding: .isoLatin1) else { return nil }
        return (text, digest)
    }

    /// Backs up the version another device wrote before this save replaces
    /// it, with a snapshot to compare in version history. Saving while it
    /// came in used to write over it with nothing kept. Said only outside a
    /// rename's link pass, whose own write to a note opened meanwhile can
    /// land here and is merged after.
    /// When the backup folder cannot be written the save still goes ahead,
    /// the typing being the one copy of its text, and says the other version
    /// is in version history.
    private func keepVersionWrittenElsewhere(_ text: String, digest: Int) {
        guard digest != keptElsewhereDigest else { return }
        NoteVersionManager.shared.saveConflictSnapshot(for: url, text: text)
        let backedUp = FileSystemEventManager.writeConflictBackup(for: self, editorContent: text, storage: sharedStorage)
        if backedUp { keptElsewhereDigest = digest }
        let isOwnRenameWrite =
            sharedStorage.pendingWikilinkRewrite != nil
            && sharedStorage.isPendingRenameWrite(of: content.string, disk: text)
        guard !isOwnRenameWrite else { return }
        _ = Self.showFailure(
            I18n.str(backedUp ? "This note changed elsewhere. That version was backed up" : "This note changed elsewhere. That version is in version history"))
    }

    func isMarkdown() -> Bool {
        type == .markdown
    }

    func addPin(cloudSave: Bool = true) {
        sharedStorage.pinned += 1
        isPinned = true
        var pin = true
        let data = Data(bytes: &pin, count: 1)
        try? url.setExtendedAttribute(data: data, forName: AppIdentifier.pinKey)
        PinSync.cloud.setPinned(true, url)
    }

    func removePin(cloudSave: Bool = true) {
        if isPinned {
            sharedStorage.pinned -= 1
            isPinned = false
            var pin = false
            let data = Data(bytes: &pin, count: 1)
            try? url.setExtendedAttribute(data: data, forName: AppIdentifier.pinKey)
            PinSync.cloud.setPinned(false, url)
        }
    }

    func togglePin() {
        if !isPinned {
            addPin()
        } else {
            removePin()
        }
    }

    /// Preview, export and word count hide leading frontmatter by the same
    /// rule as the iPhone reader, which lives in `MiaoYanCore.Frontmatter`.
    func cleanMetaData(content: String) -> String {
        String(Frontmatter.body(of: content))
    }

    func getPrettifiedContent() -> String {
        ensureContentLoaded()
        let content = NotesTextProcessor.convertAppLinks(in: content)
        return cleanMetaData(content: content.string)
    }

    public func overwrite(url: URL) {
        let previousURL = self.url
        let previousTitle = self.title
        self.url = url
        if previousURL != url {
            sharedStorage.residentNotePaths.remove(previousURL.resolvingSymlinksInPath().path)
            if isContentLoaded {
                sharedStorage.residentNotePaths.insert(url.resolvingSymlinksInPath().path)
            }
            NoteVersionManager.shared.moveVersions(from: previousURL, to: url)
            PinSync.cloud.moved(from: previousURL, to: url)
        }

        parseURL()
        if previousURL != url, !project.isExternal {
            if project.isTrash {
                WikilinkIndex.shared.removeNote(title: previousTitle, url: previousURL)
            } else {
                WikilinkIndex.shared.relocate(from: previousURL, to: url, newTitle: title)
            }
        }
    }

    func parseURL(loadProject: Bool = true) {
        if !url.pathComponents.isEmpty {
            container = .none
            name = url.pathComponents.last!

            if container == .none {
                type = .markdown
            }

            loadTitle()
        }

        if loadProject {
            self.loadProject(url: url)
        }
    }

    private func loadTitle() {
        title =
            url
            .deletingPathExtension()
            .pathComponents
            .last!
            .replacingOccurrences(of: ":", with: "/")
    }

    public func save(attributed: NSAttributedString) {
        let mutable = NSMutableAttributedString(attributedString: attributed)

        save(content: mutable)
    }

    /// A read-only note (`loadFailed`) is refused here, before its buffer or
    /// pending state changes: refused only at the write, a preview checkbox
    /// or Clean Typography left it marked unsaved for the session, which kept
    /// its folder from moving and logged a refusal on every note switch.
    public func save(content: NSMutableAttributedString) {
        guard !isRetired, !loadFailed else { return }
        // Typing hands `note.content` here on every keystroke, already free of
        // attachments, so the unload passes run only when there is one to undo.
        self.content = content.hasAttachmentAttribute ? content.unLoad() : content
        hasUnpersistedChanges = true

        debounceSave(attributedString: self.content)
    }

    public func save(globalStorage: Bool = true) {
        guard !isRetired, !loadFailed else { return }
        hasUnpersistedChanges = true

        // Immediate save for manual requests or structure changes
        _ = executeSave(attributedString: content, globalStorage: globalStorage)
    }

    /// Synchronously runs any pending debounced save and clears the work item.
    /// Use from app/window lifecycle hooks (terminate, will-close, resign-key)
    /// and from explicit Cmd+S so unsaved edits cannot disappear in the 1.5s
    /// debounce window. If a previous write failed after its timer fired, this
    /// retries the still-dirty content even though no work item remains.
    ///
    /// Note on the worst-case race: if the debounce timer fires at almost
    /// exactly the same instant a caller invokes flushPendingSave, both can
    /// end up calling executeSave with the same content (`workItem.cancel()`
    /// is documented to only prevent execution that has not yet started).
    /// The double-write is harmless because executeSave is idempotent for the
    /// same `content` value, costing one extra atomic disk write at most. The
    /// debounceSave hook below also clears `saveWorkItem` from inside its own
    /// handler so the second branch becomes a no-op as soon as the workItem
    /// finishes naturally.
    @discardableResult
    public func flushPendingSave(globalStorage: Bool = true) -> Bool {
        guard !isRetired else { return false }
        if let workItem = saveWorkItem, !workItem.isCancelled {
            workItem.cancel()
            saveWorkItem = nil
        }
        guard hasUnpersistedChanges else { return true }
        return executeSave(attributedString: content, globalStorage: globalStorage)
    }

    private func debounceSave(attributedString: NSAttributedString, globalStorage: Bool = true) {
        guard !isRetired else { return }
        saveWorkItem?.cancel()

        // Two-step bind so the closure can compare against its own
        // DispatchWorkItem identity. After the timer fires naturally we
        // clear `saveWorkItem` if it still points at us; that turns a
        // subsequent successful flushPendingSave call into a no-op. A failed
        // write remains retryable through hasUnpersistedChanges.
        var pending: DispatchWorkItem!
        pending = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            if self.saveWorkItem === pending {
                self.saveWorkItem = nil
            }
            _ = self.executeSave(attributedString: attributedString, globalStorage: globalStorage)
        }

        saveWorkItem = pending
        // Debounce for 1.5 seconds
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: pending)
    }

    @discardableResult
    private func executeSave(attributedString: NSAttributedString, globalStorage: Bool = true) -> Bool {
        guard !isRetired else { return false }
        guard !isMovingWithFolder else { return false }
        guard !loadFailed else {
            saveWorkItem?.cancel()
            let error = CocoaError(.fileWriteNoPermission, userInfo: [NSFilePathErrorKey: url.path])
            AppDelegate.trackError(error, context: readFailed ? "Note.saveRefusedAfterFailedLoad" : "Note.saveRefusedDamagedText")
            return false
        }
        // Cancel pending debounce if we are saving immediately
        saveWorkItem?.cancel()
        // Renamed or moved outside MiaoYan since the last event: the text
        // belongs in that file under its new name.
        if !allowsInitialFileCreation { followMovedFile() }
        // Only a loaded note is resident: a note written without being opened
        // (made in a folder not on screen) stayed in the set forever, so the
        // rename pass skipped it and its links kept the old title on disk.
        if isContentLoaded { sharedStorage.residentNotePaths.insert(url.resolvingSymlinksInPath().path) }

        let attributes = getFileAttributes()

        do {
            let fileWrapper = getFileWrapper(attributedString: attributedString)

            let contentSrc: URL? = getContentFileURL()
            guard contentSrc != nil || allowsInitialFileCreation else {
                let error = NSError(
                    domain: NSCocoaErrorDomain,
                    code: CocoaError.fileNoSuchFile.rawValue,
                    userInfo: [NSFilePathErrorKey: getURL().path])
                AppDelegate.trackError(error, context: "Note.writeMissingFile")
                // Typing into a note removed outside MiaoYan was dropped with
                // nothing on screen; keep it, and say so once, not on every
                // keystroke. Marked only once shown: a save flushed with no
                // window up (quitting, a background flush) leaves the next
                // one to say it.
                let notice = keepTextOfMissingFile()
                if !announcedMissingFile {
                    announcedMissingFile = Self.showFailure(
                        notice ?? I18n.str("This note no longer exists on disk, so edits are not saved"))
                }
                return false
            }
            let dst = contentSrc ?? getURL()
            if let contentSrc, let known = diskState, let other = textWrittenElsewhere(since: known, at: contentSrc) {
                keepVersionWrittenElsewhere(other.text, digest: other.digest)
            }

            var originalContentsURL: URL?
            if let contentSrc = contentSrc {
                originalContentsURL = contentSrc
            }

            if let originalContentsURL = originalContentsURL {
                try Self.writeReplacingExistingFile(
                    fileWrapper,
                    at: dst,
                    originalContentsURL: originalContentsURL)
            } else {
                try fileWrapper.write(to: dst, options: .atomic, originalContentsURL: nil)
            }
            // The text is on disk by now. Restoring the old dates and mode is
            // best effort: the owner and group, which copyfile already carried
            // where it could, need rights a user may not have (a folder whose
            // group is wheel), and failing on them reported "Save Failed" for
            // a save that had worked.
            do {
                try FileManager.default.setAttributes(Self.restorableAttributes(attributes), ofItemAtPath: dst.path)
            } catch {
                AppDelegate.trackError(error, context: "Note.restoreAttributes")
            }

            modifiedLocalAt = Date()
            if let bytes = fileWrapper.regularFileContents { recordDiskState(of: bytes) }
            // Kept once while saves fail; after one lands, the same version
            // coming back is news again.
            keptElsewhereDigest = nil
            NoteVersionManager.shared.saveVersionIfNeeded(for: self)
            if !project.isExternal {
                WikilinkIndex.shared.updateNote(title: title, content: attributedString.string, url: url)
            }
        } catch {
            AppDelegate.trackError(error, context: "Note.writeError")
            AppDelegate.trackError(error, context: "Note.write")

            if !announcedWriteFailure {
                announcedWriteFailure = true
                Task { @MainActor in Note.showWriteFailure(error) }
            }
            return false
        }

        if globalStorage {
            sharedStorage.add(self)
        }
        allowsInitialFileCreation = false
        announcedMissingFile = false
        missingFileBackup = nil
        announcedWriteFailure = false
        hasUnpersistedChanges = false
        return true
    }

    /// The file is gone and nothing shows where to, so the text not saved yet
    /// is kept as a conflict backup and in version history; the file itself
    /// is never made again. `buffer` is the editor's text when the editor
    /// holds this note, kept too when it differs. `isLast` is the call before
    /// the note is let go: history takes the text then and the first time
    /// only, or each save refused while typing would push an older version
    /// out. Returns what to tell the user, nil when there was nothing to keep.
    func keepTextOfMissingFile(buffer: String? = nil, isLast: Bool = false) -> String? {
        guard !isRetired else { return nil }
        let isBlank = { (text: String) in text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        var texts = needsSave ? [content.string] : []
        if let buffer, buffer != content.string { texts.append(buffer) }
        texts.removeAll(where: isBlank)
        guard !texts.isEmpty else { return nil }
        let isFirst = missingFileBackup == nil
        var backedUp = true
        for (index, text) in texts.enumerated() {
            let backup = FileSystemEventManager.conflictBackup(
                for: self, text: text, storage: sharedStorage, replacing: index == 0 ? missingFileBackup : nil)
            if index == 0 { missingFileBackup = backup }
            if backup == nil { backedUp = false }
            if isFirst || isLast || backup == nil { NoteVersionManager.shared.saveConflictSnapshot(for: url, text: text) }
        }
        return I18n.str(
            backedUp ? "This note is no longer on disk. Your edits were backed up" : "This note is no longer on disk. Your edits are in version history")
    }

    /// Writes through a sibling temporary item, then swaps it with the live
    /// file only while that destination still exists. FileWrapper's atomic
    /// write recreates a missing destination, even with originalContentsURL,
    /// which lets an external delete race resurrect a note. RENAME_SWAP
    /// requires both paths to exist at the instant of the exchange.
    /// Nonisolated so a rename can rewrite links in other notes off the main thread.
    nonisolated static func writeReplacingExistingFile(
        _ fileWrapper: FileWrapper,
        at destination: URL,
        originalContentsURL: URL
    ) throws {
        // A note file that is itself a symlink is written through: swapping
        // the path replaced the link with a plain file and left the file it
        // pointed at on the old text.
        let destination = destination.resolvingSymlinksInPath()
        let originalContentsURL = originalContentsURL.resolvingSymlinksInPath()
        let replacement =
            destination
            .deletingLastPathComponent()
            // Not the note's own name, which may already be as long as a file
            // name can be.
            .appendingPathComponent(".\(UUID().uuidString)")

        defer {
            if FileManager.default.fileExists(atPath: replacement.path) {
                do {
                    try FileManager.default.removeItem(at: replacement)
                } catch {
                    Task { @MainActor in AppDelegate.trackError(error, context: "Note.cleanupReplacementFile") }
                }
            }
        }

        try fileWrapper.write(to: replacement, options: .atomic, originalContentsURL: nil)

        let metadataResult = originalContentsURL.path.withCString { source in
            replacement.path.withCString { target in
                copyfile(source, target, nil, UInt32(COPYFILE_METADATA))
            }
        }
        guard metadataResult == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }

        try Self.swapExistingFile(at: destination, with: replacement)
    }

    /// Atomically exchanges two existing filesystem items. Kept internal so
    /// the fail-closed missing-destination behavior has direct test coverage.
    nonisolated static func swapExistingFile(at destination: URL, with replacement: URL) throws {
        let result = replacement.path.withCString { source in
            destination.path.withCString { target in
                renamex_np(source, target, UInt32(RENAME_SWAP))
            }
        }
        guard result == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    /// Permanently closes the write lifecycle of a Note instance after its
    /// filesystem removal succeeds. Watcher, editor, and upload callbacks may
    /// still hold the old object, so the final save sink must reject them.
    func retireAfterRemoval() {
        guard !isRetired else { return }
        isRetired = true
        sharedStorage.residentNotePaths.remove(url.resolvingSymlinksInPath().path)
        // A closed outside file was never indexed, and its title may be a
        // library note's.
        if !project.isExternal {
            WikilinkIndex.shared.removeNote(title: title, url: url)
        }
        hasUnpersistedChanges = false
        saveWorkItem?.cancel()
        saveWorkItem = nil
    }

    public func getContentFileURL() -> URL? {
        let url = getURL()

        if FileManager.default.fileExists(atPath: url.path) {
            return url
        }

        return nil
    }

    public func getFileWrapper(with imagesWrapper: FileWrapper? = nil) -> FileWrapper {
        let fileWrapper = getFileWrapper(attributedString: content)

        fileWrapper.filename = name

        return fileWrapper
    }

    /// The attributes a save puts back after replacing the file: its dates
    /// (creation date orders the list), mode and hidden extension.
    nonisolated static func restorableAttributes(_ attributes: [FileAttributeKey: Any]) -> [FileAttributeKey: Any] {
        let keys: [FileAttributeKey] = [.creationDate, .modificationDate, .posixPermissions, .extensionHidden]
        return attributes.filter { keys.contains($0.key) }
    }

    func getFileAttributes() -> [FileAttributeKey: Any] {
        var attributes: [FileAttributeKey: Any] = [:]

        modifiedLocalAt = Date()

        do {
            // The real file's, not a symlink's: the write goes through the
            // link, and these are set back on what it points at.
            attributes = try FileManager.default.attributesOfItem(atPath: url.resolvingSymlinksInPath().path)
        } catch {}

        attributes[.modificationDate] = modifiedLocalAt
        return attributes
    }

    func getFileWrapper(attributedString: NSAttributedString) -> FileWrapper {
        do {
            let range = NSRange(location: 0, length: attributedString.length)
            let documentAttributes = getDocAttributes()
            return try attributedString.fileWrapper(from: range, documentAttributes: documentAttributes)
        } catch {
            return FileWrapper()
        }
    }

    func getTitleWithoutLabel() -> String {
        let title = url.deletingPathExtension().pathComponents.last!.replacingOccurrences(of: ":", with: "/")

        if title.isValidUUID {
            return ""
        }

        return title
    }

    func getDocOptions(with encoding: String.Encoding = .utf8) -> [NSAttributedString.DocumentReadingOptionKey: Any] {

        return [
            .documentType: NSAttributedString.DocumentType.plain,
            .characterEncoding: NSNumber(value: encoding.rawValue),
        ]
    }

    func getDocAttributes() -> [NSAttributedString.DocumentAttributeKey: Any] {
        var options: [NSAttributedString.DocumentAttributeKey: Any]

        options = [
            .documentType: NSAttributedString.DocumentType.plain,
            .characterEncoding: NSNumber(value: String.Encoding.utf8.rawValue),
        ]

        return options
    }

    func isTrash() -> Bool {
        project.isTrash
    }

    public func contains<S: StringProtocol>(terms: [S]) -> Bool {
        ensureContentLoaded()
        return name.localizedStandardContains(terms) || content.string.localizedStandardContains(terms)
    }

    public func getImageUrl(imageName: String) -> URL? {
        if imageName.starts(with: "http://") || imageName.starts(with: "https://") {
            return URL(string: imageName)
        }

        if imageName.starts(with: "/i/") {
            return project.url.appendingPathComponent(imageName)
        }

        if type == .markdown {
            return project.url.appendingPathComponent(imageName)
        }

        return nil
    }

    public func getAllImages(content: NSMutableAttributedString? = nil) -> [(url: URL, path: String)] {
        let content = content ?? self.content
        var res = [(url: URL, path: String)]()

        NotesTextProcessor.imageInlineRegex.regularExpression.enumerateMatches(
            in: content.string, options: NSRegularExpression.MatchingOptions(rawValue: 0), range: NSRange(0..<content.length),
            using: { result, _, _ in

                guard let range = result?.range(at: 3), content.length >= range.location else { return }

                let imagePath = content.attributedSubstring(from: range).string.removingPercentEncoding

                if let imagePath = imagePath, let url = self.getImageUrl(imageName: imagePath), !url.isRemote() {
                    res.append((url: url, path: imagePath))
                }
            })

        return res
    }

    /// Every local file the body links, each once: the images
    /// `getAllImages` finds (relative paths too) and every `i/` and `files/`
    /// reference `AttachmentFile.references` reads, which the iPhone uses,
    /// a dropped file's `[Report v2.pdf](/files/Report-v2.pdf)` included.
    /// Moving a note carried only the images, so a linked PDF stayed behind
    /// and the moved note's link pointed nowhere.
    func getAllAttachments() -> [(url: URL, path: String)] {
        var attachments = getAllImages()
        var seen = Set(attachments.map { $0.url.standardizedFileURL.path })
        for reference in AttachmentFile.references(in: content.string) {
            let name = reference.name.removingPercentEncoding ?? reference.name
            let url = project.url.appendingPathComponent(reference.folder).appendingPathComponent(name)
            guard seen.insert(url.standardizedFileURL.path).inserted else { continue }
            attachments.append((url: url, path: "/\(reference.folder)/\(name)"))
        }
        return attachments
    }

    /// `text` stands in for a body that is not loaded; `links` is
    /// `AttachmentLinks.links(in: text)` when the caller already has it, as
    /// the orphan scan does after reading notes off the main actor.
    public func getReferencedAttachmentPaths(in text: String? = nil, links: Set<String>? = nil) -> Set<String> {
        var referenced = Set<String>()

        for image in getAllImages(content: text.map { NSMutableAttributedString(string: $0) }) {
            referenced.insert(image.url.path)
        }

        let noteString = text ?? content.string
        guard !noteString.isEmpty else { return referenced }

        for link in links ?? AttachmentLinks.links(in: noteString) {
            if let absolutePath = resolveAttachmentAbsolutePath(forNormalizedPath: link) {
                referenced.insert(absolutePath)
            }
        }

        return referenced
    }

    /// The file names every attachment link in `text` ends in, wherever it
    /// points. A note in the Trash resolves its links against the Trash, so
    /// a `../files/a.pdf` there resolves to nothing; its files are kept by
    /// name instead (2026-11-22).
    func referencedAttachmentNames(in text: String, links: Set<String>? = nil) -> Set<String> {
        let links = links ?? AttachmentLinks.links(in: text)
        var names = Set(getReferencedAttachmentPaths(in: text, links: links).map { ($0 as NSString).lastPathComponent })
        for link in links {
            names.insert((link as NSString).lastPathComponent)
        }
        return names
    }

    private func resolveAttachmentAbsolutePath(forNormalizedPath path: String) -> String? {
        AttachmentLinks.resolve(
            path, folder: project.url.path, noteDirectory: url.deletingLastPathComponent().path,
            library: project.getParent().url.path)
    }

    public func duplicate() {
        guard let duplicateName = getDupeName() else { return }

        let directory = url.deletingLastPathComponent()
        let duplicateURL = directory.appendingPathComponent(duplicateName).appendingPathExtension(url.pathExtension)

        try? FileManager.default.copyItem(at: self.url, to: duplicateURL)
    }

    public func getDupeName() -> String? {
        let fileName = url.deletingPathExtension().lastPathComponent
        let directory = url.deletingLastPathComponent()

        let baseName: String
        if fileName.hasSuffix(" Copy") {
            baseName = String(fileName.dropLast(5))  // Remove " Copy"
        } else if let range = fileName.range(of: " Copy ") {
            baseName = String(fileName[..<range.lowerBound])
        } else {
            baseName = fileName
        }

        var copyName = baseName + " Copy"
        var copyNumber = 2

        while FileManager.default.fileExists(atPath: directory.appendingPathComponent(copyName).appendingPathExtension(url.pathExtension).path) {
            copyName = baseName + " Copy \(copyNumber)"
            copyNumber += 1
        }

        return copyName
    }

    public func dealContent() {
        loadTitleFromFileName()
        isParsed = true
    }

    private func loadTitleFromFileName() {
        guard let lastComponent = url.deletingPathExtension().pathComponents.last else { return }
        title = lastComponent.replacingOccurrences(of: ":", with: "/")
    }

    public func invalidateCache() {
        invalidateRowCache()
        // Text not on disk yet stays the note's text: marked unread, the next
        // load would put the old file over it.
        if !hasUnpersistedChanges { isContentLoaded = false }
    }

    /// Forgets only what a list row shows. A rename or a new row date leaves
    /// the body as it was, and marking it unread made the open note reload
    /// its file over the typing that followed.
    func invalidateRowCache() {
        imageUrl = nil
        preview = String()
        loadTitleFromFileName()
        isParsed = false
    }

    // Synchronous load. Blocks the calling thread for the entire file read; on
    // large notes that means main-thread stalls. Prefer ensureContentLoadedAsync()
    // for new code and limit this to paths where async is impractical (search
    // iteration, save/unload of already-resident notes) or content is known small.
    public func ensureContentLoaded() {
        if !isContentLoaded {
            load()
        }
    }

    public func ensureContentLoadedAsync() async {
        if !isContentLoaded {
            await loadAsync()
        }
    }

    public func markContentAsLoaded() {
        isContentLoaded = true
    }

    public func isEqualURL(url: URL) -> Bool {
        url.path == self.url.path
    }

    public func append(string: NSMutableAttributedString) {
        content.append(string)
    }

    public func append(image data: Data, url: URL? = nil) {
        guard let path = ImagesProcessor.writeFile(data: data, url: url, note: self) else { return }

        var prefix = "\n\n"
        if content.length == 0 {
            prefix = String()
        }

        let markdown = NSMutableAttributedString(string: "\(prefix)![](\(path))")
        append(string: markdown)
    }

    @objc public func getName() -> String {
        if title.isValidUUID {
            return "Untitled Note"
        }

        return title
    }

    public func showIconInList() -> Bool {
        isPinned
    }

    /// Moves the note into `project`, taking its `i/` and `files/` attachments
    /// along and rewriting links whose target name had to change. Callers
    /// invalidate the note's cache once they are done with it.
    func move(toProject project: Project) {
        guard self.project != project else { return }
        // A file dropped into the note is still being copied into its folder;
        // moved now, the copy would land in the folder it left and the moved
        // note's link would point nowhere. The note stays until it lands.
        if ImagesProcessor.isCopying(into: self) {
            _ = Self.showFailure(I18n.str("A file is still being copied into this note, so it was not moved"))
            return
        }
        if hasUnpersistedChanges {
            guard flushPendingSave(globalStorage: false) else { return }
        }
        let destination = project.url.appendingPathComponent(name)
        var rewrittenAttachmentContent = false
        var previousContent = NSMutableAttributedString()

        if type == .markdown, container == .none {
            // A multi-select move or a drag carries notes that were never
            // opened; without their text there is no list of images to carry.
            ensureContentLoaded()
            // Without the text there is no list of images, so the note would
            // arrive with its /i/ links pointing at a folder it left; a damaged
            // note's renamed image links could not be saved either.
            if loadFailed {
                AppDelegate.trackError(
                    NSError(domain: "NoteError", code: 3, userInfo: [NSLocalizedDescriptionKey: "Note is read-only, move skipped"]),
                    context: "Note.move(toProject:).loadFailed")
                _ = Self.showFailure(I18n.str("This note is read-only, so it was not moved"))
                return
            }
            // Taken after the load: a snapshot of a never-opened note was empty,
            // and a failed move put that empty text back as the loaded content.
            previousContent = NSMutableAttributedString(attributedString: content)
            let attachments = getAllAttachments()
            if !attachments.isEmpty {
                relocateAttachments(attachments, to: project)
                rewrittenAttachmentContent = content.string != previousContent.string
            }
        }

        guard move(to: destination, project: project) else {
            if rewrittenAttachmentContent {
                content = previousContent
            }
            return
        }
        if rewrittenAttachmentContent {
            save(globalStorage: false)
        }
    }

    /// Copies each attachment into `project` (`relocateAttachment`), then
    /// points the links at where the copies landed, every rewrite found in
    /// the text as it was before any of them. Run one after another, a later
    /// rewrite took over a link an earlier one had just written: `assets/b.png`
    /// landed as `/i/b.png`, the note's own `/i/b.png` then clashed and got a
    /// new name, and both links went to it.
    func relocateAttachments(_ attachments: [(url: URL, path: String)], to project: Project) {
        var rewrites: [String: String] = [:]
        for attachment in attachments {
            if let newPath = relocateAttachment(from: attachment.url, imagePath: attachment.path, to: project) {
                rewrites[attachment.path] = newPath
            }
        }
        rewriteAttachmentLinks(rewrites)
    }

    /// Copies one attachment into `project`'s attachment folder under its own
    /// name. Moving a note copies rather than moves, because another note may
    /// share the image; the original is left for Clean Unused Attachments. On a
    /// name clash with a different file the copy gets a fresh name. A link
    /// that names an `i/` or `files/` folder keeps that folder, so moving a
    /// note never changes how it renders: `![](/i/logo.ico)` stays an image
    /// rather than becoming a `/files/` link, and a PSD an older build kept
    /// in `i/` stays there (maintainer, 2026-11-25). Only a link outside
    /// those folders (`assets/b.png`) is sorted by the shared rule. Returns
    /// the path the note's links must take when the copy landed under another
    /// path than the link names (a fresh name, an image linked from another
    /// folder); `relocateAttachments` rewrites them.
    private func relocateAttachment(from imageURL: URL, imagePath: String, to project: Project) -> String? {
        let manager = FileManager.default
        let dstPrefix = Self.attachmentPrefix(namedBy: imagePath) ?? NotesTextProcessor.getAttachPrefix(url: imageURL)
        let folder = project.url.appendingPathComponent(dstPrefix)
        guard manager.fileExists(atPath: imageURL.path) else { return nil }

        if !manager.fileExists(atPath: folder.path) {
            try? manager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: nil)
        }

        var target = folder.appendingPathComponent(imageURL.lastPathComponent)
        if target.standardizedFileURL.path == imageURL.standardizedFileURL.path { return nil }
        var copied = false
        if manager.fileExists(atPath: target.path) {
            copied = manager.contentsEqual(atPath: target.path, andPath: imageURL.path)
            if !copied {
                guard let fileName = ImagesProcessor.getFileName(from: imageURL, to: folder, ext: imageURL.pathExtension) else { return nil }
                target = folder.appendingPathComponent(fileName)
            }
        }

        if !copied {
            do {
                try manager.copyItem(at: imageURL, to: target)
                try? manager.setAttributes([.modificationDate: Date()], ofItemAtPath: target.path)
            } catch {
                AppDelegate.trackError(error, context: "Note.relocateAttachment")
                return nil
            }
        }

        let newPath = dstPrefix + target.lastPathComponent
        return newPath == imagePath ? nil : newPath
    }

    /// `/i/` or `/files/` when the folder a link names is one of them,
    /// root-relative or relative (`/i/a.png`, `i/a.png`, `../files/a.pdf`).
    nonisolated static func attachmentPrefix(namedBy path: String) -> String? {
        let folder = ((path as NSString).deletingLastPathComponent as NSString).lastPathComponent
        let attachmentFolders = [AttachmentFile.folder(for: .image), AttachmentFile.folder(for: .file)]
        return attachmentFolders.contains(folder) ? "/\(folder)/" : nil
    }

    /// Points every link to each old path in the body, written plain or
    /// percent-encoded, as Markdown (`](/files/a.pdf "title")`, `](<…>)`) or
    /// as `src="…"`, at its new path. Every link is found in the text before
    /// any is changed, and all are replaced in one pass.
    private func rewriteAttachmentLinks(_ rewrites: [String: String]) {
        guard !rewrites.isEmpty else { return }
        let encode = { (path: String) in path.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? path }
        let string = content.string
        let text = string as NSString
        // By start: a link matches one old path only, written plain or encoded.
        var edits: [Int: (range: NSRange, text: String)] = [:]
        for (oldPath, newPath) in rewrites {
            let replacement = encode(newPath)
            for old in Set([oldPath, encode(oldPath)]) {
                let pattern = #"(\]\(\s*<?|src=["'])"# + NSRegularExpression.escapedPattern(for: old) + #"(?=[)\s"'>])"#
                guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
                for match in regex.matches(in: string, range: NSRange(location: 0, length: text.length)) {
                    edits[match.range.location] = (match.range, text.substring(with: match.range(at: 1)) + replacement)
                }
            }
        }
        for edit in edits.values.sorted(by: { $0.range.location > $1.range.location }) {
            content.replaceCharacters(in: edit.range, with: edit.text)
        }
    }

    /// APFS caps a file name at 255 UTF-8 bytes. A longer title can never be
    /// renamed to, so callers check this first and say so instead of trying.
    /// The title is counted as given, spaces included, since not every rename
    /// path trims it.
    nonisolated static let maxFileNameBytes = 255

    nonisolated static func fileNameFits(_ title: String, ext: String) -> Bool {
        let extBytes = ext.isEmpty ? 0 : ext.utf8.count + 1
        return title.utf8.count + extBytes <= maxFileNameBytes
    }

    /// Renames the file after `title`, as the title bar does: `:` becomes
    /// `-` and `/` becomes Finder's `:`, a case-only change is allowed, and a
    /// name another file already has is refused, and so is a title of spaces,
    /// whose empty name resolved to the folder itself plus `.md` and moved the
    /// note out of its folder. Returns false when the file was not moved.
    func renameFile(to title: String, in targetStorage: Storage? = nil) -> Bool {
        let fileName =
            title
            .trimmingCharacters(in: CharacterSet.whitespaces)
            .replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: "/", with: ":")
        guard !fileName.isEmpty else { return false }
        let current = getFileName()
        let dst = project.url.appendingPathComponent(fileName).appendingPathExtension(url.pathExtension)
        let isCaseChange = current.lowercased() == title.lowercased() && current != title
        // move(to:) retitles the note from its new file name.
        let oldTitle = self.title
        guard (!FileManager.default.fileExists(atPath: dst.path) || isCaseChange) && move(to: dst) else { return false }
        let settledTitle = self.title.isEmpty ? title : self.title
        if !project.isTrash, !project.isExternal {
            let rewrote = (targetStorage ?? sharedStorage).rewriteIncomingWikilinks(
                from: oldTitle, to: settledTitle, excluding: url)
            if rewrote {
                AppEnvironment.current.wikilinkIndex.renameNote(from: oldTitle, to: settledTitle, url: url)
            } else if isContentLoaded {
                AppEnvironment.current.wikilinkIndex.updateNote(title: settledTitle, content: content.string, url: url)
            }
        }
        self.title = settledTitle
        return true
    }

    public func getFileName() -> String {
        let fileName = url.deletingPathExtension().pathComponents.last!.replacingOccurrences(of: ":", with: "/")
        return fileName
    }

    public func getDefaultTitle() -> String? {
        return I18n.str("Untitled Note")
    }

    public func getTitle() -> String? {
        if !title.isEmpty {
            if title.isValidUUID {
                return getDefaultTitle()
            }

            if title.starts(with: "![") {
                return nil
            }

            return title
        }

        if getFileName().isValidUUID {
            let previewCharsQty = preview.count
            if previewCharsQty > 0 {
                return getDefaultTitle()
            }
        }

        return nil
    }

    public func getExportTitle() -> String {

        let title = getTitle() ?? getFileName()
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let sanitizedTitle = trimmedTitle.replacingOccurrences(of: "/", with: "_")

        return sanitizedTitle
    }

}
