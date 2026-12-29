import Cocoa
import CoreServices
import Darwin
import Foundation
import MiaoYanCore
import UniformTypeIdentifiers

struct DirectoryItem {
    let url: URL
    let modificationDate: Date
    let creationDate: Date
}

@MainActor
class Storage {
    static var instance: Storage?

    var noteList = [Note]()
    var projects = [Project]()

    /// Files opened from Finder outside the library (sidebar `Opened`). Each
    /// sits in an `isExternal` project for its own folder, kept out of
    /// `projects` so it never shows as a folder, a Move target or in All
    /// Notes, and its images still resolve beside it. Held for this run
    /// only; `noteList` is rebuilt on reload, so they are added back there.
    private(set) var openedNotes = [Note]()
    /// Folder access for the opened files, held while the app runs: a save
    /// writes a sibling temp file and images go to `i/` beside the note, and
    /// the sandbox grants the folder only during application:open:.
    private var openedFolderScopes = [URL]()

    public var tags = [String]()

    struct LoadedProjectInfo {
        let lastScan: Date
        let contentModifiedAt: Date?
        let hadError: Bool
    }

    var loadedProjectInfo: [String: LoadedProjectInfo] = [:]

    /// The rename link rewrite running over notes not loaded; each rename
    /// waits for the one before it, and tests await it.
    var pendingWikilinkRewrite: Task<Void, Never>?
    /// Which rename `pendingWikilinkRewrite` belongs to; the last one clears it.
    var wikilinkRewriteGeneration = 0
    /// The renames that rewrite is carrying out, in order.
    var pendingWikilinkRenames: [PendingRename] = []
    /// Resolved paths of library notes currently loaded in memory, checked by
    /// the detached wikilink rename pass so it never races an open note.
    let residentNotePaths = ResidentPathSet()

    var allowedExtensions = [
        "md", "markdown",
        "txt",
    ]
    nonisolated private static let attachmentDirectoryNames = ["i", "files"]

    var pinned: Int = 0

    /// A note went on under its file's new name or place (`Note.follow(to:)`);
    /// the window's event manager refreshes what it shows.
    var noteFollowedItsFile: ((Note) -> Void)?
    /// Folders were registered from disk, or moved along (`registerFolders(near:)`).
    var foldersFollowedDisk: ((_ added: [Project], _ moved: [Project]) -> Void)?
    /// A folder listed before held notes no event had named yet (`loadMissingNotes(for:)`).
    var missingNotesListed: (([Note]) -> Void)?

    private var scopedURLs = [URL]()
    private(set) var isMovingFolder = false
    private var movingFolderPaths: (source: URL, target: URL)?
    private var deferredMoveEvents: [(URL, (URL) -> Void)] = []
    private var folderMoveCompletions: [() -> Void] = []

    /// `loadsLibrary: false` gives an empty storage that never touches the
    /// user's notes folder, for tests that build their own folders.
    init(loadsLibrary: Bool = true) {
        guard loadsLibrary, var url = UserDefaultsManagement.storageUrl else {
            return
        }

        startAccessingSecurityScopedResourceIfNeeded(url, bookmarkData: UserDefaultsManagement.storageBookmark)

        if UserDefaultsManagement.isSingleMode, let singleModeUrl = UserDefaultsManagement.singleModeURL {
            let singleModeScopeURL = UserDefaultsManagement.singleModeScopeURL ?? singleModeUrl
            let singleModeScopeBookmark = UserDefaultsManagement.singleModeAccessBookmark ?? UserDefaultsManagement.singleModeBookmark

            startAccessingSecurityScopedResourceIfNeeded(singleModeScopeURL, bookmarkData: singleModeScopeBookmark)
            if !FileManager.default.directoryExists(atUrl: singleModeUrl) {
                url = singleModeUrl.deletingLastPathComponent()
            } else {
                url = singleModeUrl
            }
        }

        addRootProject(url: url)
        checkLibraryTrash()
    }

    /// Registers the library root, named "iCloud Drive" when it is that.
    @discardableResult
    private func addRootProject(url: URL) -> Project {
        var name = url.lastPathComponent
        if let iCloudURL = getCloudDrive(), iCloudURL == url {
            name = "iCloud Drive"
        }
        let project = Project(url: url, label: name, isRoot: true, isDefault: true)
        _ = add(project: project)
        return project
    }

    public func getChildProjects(project: Project) -> [Project] {
        projects.filter {
            $0.parent == project
        }
        .sorted(by: { $0.label.localizedStandardCompare($1.label) == .orderedAscending })
    }

    /// A folder's subfolders, read from disk and registered as projects the
    /// first time they are seen. Attachment, cache and hidden folders, and
    /// folders holding only attachments, are left out. Shared by both
    /// sidebars.
    public func subfolders(of project: Project) -> [Project] {
        let options: FileManager.DirectoryEnumerationOptions = [.skipsHiddenFiles, .skipsPackageDescendants, .skipsSubdirectoryDescendants]
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .isHiddenKey, .localizedNameKey]
        guard let enumerator = FileManager.default.enumerator(at: project.url, includingPropertiesForKeys: keys, options: options) else {
            return []
        }
        let skipFolders: Set<String> = [".cache", "i", ".Trash", "files"]
        var found: [Project] = []
        for case let url as URL in enumerator {
            let name = url.lastPathComponent
            guard !skipFolders.contains(name), !name.hasPrefix("."),
                let values = try? url.resourceValues(forKeys: Set(keys)),
                values.isDirectory == true, values.isPackage == false,
                !Self.isHiddenAssetsFolder(url, allowedExtensions: allowedExtensions),
                !isAttachmentOnlyFolder(url: url)
            else { continue }
            // The library scan registers folders under the path as listed; a
            // moved folder is registered under its resolved path. Match either,
            // and register new ones as listed, or a library reached through a
            // symlink gets two folders for one directory.
            let resolvedPath = url.resolvingSymlinksInPath().path
            if let existing = projects.first(where: { $0.url.path == url.path })
                ?? projects.first(where: { $0.url.resolvingSymlinksInPath().path == resolvedPath })
            {
                found.append(existing)
            } else {
                let sub = Project(url: url, parent: project)
                _ = add(project: sub)
                found.append(sub)
            }
        }
        return found.sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
    }

    /// A folder in `folderTree(under:)`, with how many levels it sits below
    /// the top-level folder it was reached from.
    public struct FolderTreeEntry {
        public let project: Project
        public let depth: Int
    }

    /// Every folder under `topLevel`, depth first: each top-level folder,
    /// then its subfolders in the order `subfolders(of:)` gives them, as the
    /// sidebar lists them when everything is expanded. The sidebar reads a
    /// folder's subfolders only once it is opened, so a menu offering every
    /// folder walks the disk itself. A folder reached a second time, through
    /// a symlink back up the tree, is listed once, and the walk goes no
    /// deeper than `maxDepth`, the most `NSMenuItem.indentationLevel` shows.
    public func folderTree(under topLevel: [Project], maxDepth: Int = 15) -> [FolderTreeEntry] {
        var entries: [FolderTreeEntry] = []
        var seen = Set<String>()
        func walk(_ project: Project, depth: Int) {
            guard seen.insert(project.url.resolvingSymlinksInPath().path).inserted else { return }
            entries.append(FolderTreeEntry(project: project, depth: depth))
            guard depth < maxDepth else { return }
            for child in subfolders(of: project) {
                walk(child, depth: depth + 1)
            }
        }
        for project in topLevel {
            walk(project, depth: 0)
        }
        return entries
    }

    public func getRootProject() -> Project? {
        projects.first(where: { $0.isRoot })
    }

    public func getDefault() -> Project? {
        projects.first(where: { $0.isDefault })
    }

    public func getRootProjects() -> [Project] {
        projects.filter(\.isRoot).sorted(by: { $0.label.localizedStandardCompare($1.label) == .orderedAscending })
    }

    public func getDefaultTrash() -> Project? {
        projects.first(where: { $0.isTrash })
    }

    /// Discover descendants before loading notes, even when the sidebar has
    /// never opened a folder. Walk real folders first so an alias cannot take
    /// a library folder's place in the hierarchy. Only folders not registered
    /// yet are walked below; one that is a registered folder under a new name
    /// or place is moved along and passed to `moved`.
    func registerLibraryFolders(under root: Project, maxDepth: Int = 15, moved: ((Project) -> Void)? = nil) -> [Project] {
        struct LinkedFolder {
            let url: URL
            let resolvedPath: String
            let parent: Project
            let depth: Int
        }

        var added: [Project] = []
        var pending: [(project: Project, depth: Int)] = [(root, 0)]
        var pendingIndex = 0
        var links: [LinkedFolder] = []
        var linksIndex = 0
        var registeredPaths = Set(projects.map { $0.url.resolvingSymlinksInPath().path })
        let resolvedRoot = root.getParent().url.resolvingSymlinksInPath().path
        let rootPrefix = resolvedRoot.hasSuffix("/") ? resolvedRoot : resolvedRoot + "/"

        let known = Dictionary(projects.compactMap { folder in folder.fileID.map { ($0, folder) } }, uniquingKeysWith: { first, _ in first })
        func movedAlong(_ url: URL, parent: Project, depth: Int) -> Bool {
            guard let project = followFolder(to: url, under: parent, known: known) else { return false }
            registeredPaths = Set(projects.map { $0.url.resolvingSymlinksInPath().path })
            // Its old name may belong to a new folder by now.
            pending += [(project, depth), (parent, depth - 1)]
            moved?(project)
            return true
        }

        func register(_ url: URL, resolvedPath: String, parent: Project, depth: Int) {
            guard !registeredPaths.contains(resolvedPath), !movedAlong(url, parent: parent, depth: depth) else { return }
            registeredPaths.insert(resolvedPath)
            let project = Project(url: url, label: url.lastPathComponent, parent: parent)
            projects.append(project)
            added.append(project)
            if depth < maxDepth {
                pending.append((project, depth))
            }
        }

        while pendingIndex < pending.count || linksIndex < links.count {
            if pendingIndex < pending.count {
                let (parent, depth) = pending[pendingIndex]
                pendingIndex += 1
                guard depth < maxDepth else { continue }
                for folder in getSubFolders(url: parent.url) ?? [] {
                    let url = folder as URL
                    let name = url.lastPathComponent
                    guard name.caseInsensitiveCompare("Trash") != .orderedSame else { continue }

                    let isSymlink = (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
                    let resolvedPath = url.resolvingSymlinksInPath().path
                    if !isSymlink {
                        register(url, resolvedPath: resolvedPath, parent: parent, depth: depth + 1)
                    } else {
                        // A link must not make an excluded folder in this
                        // library visible by giving it a different name.
                        if resolvedPath.hasPrefix(rootPrefix),
                            resolvedPath.dropFirst(rootPrefix.count).split(separator: "/").contains(where: {
                                $0.hasPrefix(".") || Self.attachmentDirectoryNames.contains(String($0))
                                    || $0.caseInsensitiveCompare("Trash") == .orderedSame
                            })
                        {
                            continue
                        }
                        if movedAlong(url, parent: parent, depth: depth + 1) { continue }
                        links.append(LinkedFolder(url: url, resolvedPath: resolvedPath, parent: parent, depth: depth + 1))
                    }
                }
            } else {
                let link = links[linksIndex]
                linksIndex += 1
                register(link.url, resolvedPath: link.resolvedPath, parent: link.parent, depth: link.depth)
            }
        }

        return added
    }

    /// The Trash is the library's own `Trash` folder, the one the iPhone and
    /// iPad app moves notes into too, so a note deleted on any device shows
    /// in every device's Trash (maintainer 2026-11-06). It used to be the
    /// volume's system Trash when there was one, which for an iCloud library
    /// is iCloud's own `.Trash`: notes deleted on the phone never showed on
    /// the Mac and the other way round. The folder is made by the first
    /// delete (`trashItem(url:)`), not at launch, so a library nobody deletes
    /// from gains no folder. Deleting from this Trash still hands the file to
    /// the system Trash (`Note.removeFile`).
    func checkLibraryTrash() {
        if UserDefaultsManagement.isSingleMode {
            return
        }
        guard let trashURL = getDefault()?.url.appendingPathComponent("Trash", isDirectory: true),
            !projectExist(url: trashURL)
        else {
            return
        }
        projects.append(Project(url: trashURL, isTrash: true))
    }

    /// Whether the Trash holds a note, loaded or not. The Trash is not loaded
    /// at launch, and a note another device deleted is only on disk, so the
    /// sidebar asked `getAllTrash()` alone and hid the Trash row.
    public func trashHasNotes() -> Bool {
        if !getAllTrash().isEmpty { return true }
        guard let trash = getDefaultTrash()?.url else { return false }
        let items = (try? FileManager.default.contentsOfDirectory(at: trash, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        return items.filter { allowedExtensions.contains($0.pathExtension.lowercased()) }.contains {
            (try? $0.extendedAttribute(forName: AppIdentifier.removedFromTrashKey)) == nil
        }
    }

    private func getCloudDrive() -> URL? {
        if let iCloudDocumentsURL = FileManager.default.url(forUbiquityContainerIdentifier: nil)?.appendingPathComponent("Documents").resolvingSymlinksInPath() {
            var isDirectory = ObjCBool(true)
            if FileManager.default.fileExists(atPath: iCloudDocumentsURL.path, isDirectory: &isDirectory), isDirectory.boolValue {
                return iCloudDocumentsURL
            }
        }

        return nil
    }

    func projectExist(url: URL) -> Bool {
        projects.contains(where: { $0.url == url })
    }

    /// After a folder moved on disk to `newURL`: rewrites the folder, every
    /// registered subfolder and every note below it in place. Updating only
    /// the folder and its direct notes left subfolders and their notes on
    /// the old path, where every save failed; dropping and reloading the
    /// folder also removed it from `projects` and gave the open note a twin.
    public func relocateFolder(_ project: Project, to newURL: URL) {
        let oldURL = project.url
        let resolvedNewURL = newURL.resolvingSymlinksInPath()
        PinSync.folderMoved(from: oldURL, to: resolvedNewURL)
        WikilinkIndex.shared.relocate(from: oldURL, to: resolvedNewURL)
        let oldPath = oldURL.path
        let newPath = resolvedNewURL.path
        func moved(_ path: String) -> String? {
            if path == oldPath { return newPath }
            guard path.hasPrefix(oldPath + "/") else { return nil }
            return newPath + path.dropFirst(oldPath.count)
        }
        for folder in projects {
            if let path = folder.linkURL.flatMap({ moved($0.path) }) { folder.linkURL = URL(fileURLWithPath: path, isDirectory: false) }
            guard let path = moved(folder.url.path) else { continue }
            if let info = loadedProjectInfo.removeValue(forKey: folder.url.path) {
                loadedProjectInfo[path] = info
            }
            // Per-folder sort and display settings are keyed by path.
            if let value = UserDefaults.standard.object(forKey: folder.url.path) {
                UserDefaults.standard.set(value, forKey: path)
                UserDefaults.standard.removeObject(forKey: folder.url.path)
            }
            folder.url = URL(fileURLWithPath: path, isDirectory: true)
        }
        if let url = UserDefaultsManagement.lastSelectedURL, let path = moved(url.path) {
            UserDefaultsManagement.lastSelectedURL = URL(fileURLWithPath: path)
        }
        if let path = UserDefaultsManagement.lastProjectPath, let movedPath = moved(path) {
            UserDefaultsManagement.lastProjectPath = movedPath
        }
        project.label = newURL.lastPathComponent
        for note in noteList {
            guard let path = moved(note.url.path) else { continue }
            let newNoteURL = URL(fileURLWithPath: path)
            if note.isContentLoaded {
                residentNotePaths.remove(note.url.resolvingSymlinksInPath().path)
                residentNotePaths.insert(newNoteURL.resolvingSymlinksInPath().path)
            }
            NoteVersionManager.shared.moveVersions(from: note.url, to: newNoteURL)
            note.url = newNoteURL
        }
    }

    /// Whether a folder of this name in `parent` would be listed as one: not
    /// empty, hidden, an attachment folder or the library's Trash, and not a
    /// way out of `parent`.
    func isUsableFolderName(_ name: String, in parent: URL) -> Bool {
        guard !name.isEmpty,
            !name.contains("/"),
            !name.hasPrefix("."),
            !Self.attachmentDirectoryNames.contains(name.lowercased()),
            Note.fileNameFits(name, ext: "")
        else { return false }
        let parentPath = parent.resolvingSymlinksInPath().path
        let isUnderRoot = getRootProjects().contains { $0.url.resolvingSymlinksInPath().path == parentPath }
        return !isUnderRoot || name.caseInsensitiveCompare("Trash") != .orderedSame
    }

    /// Renames a folder in place for both sidebars, a linked one by its link:
    /// the folder it points to keeps its name. Returns nil when the name
    /// is empty, unchanged, reserved (`.` / `i` / `files` / root `Trash`), or
    /// would reach outside the parent folder.
    func renameFolder(_ project: Project, to name: String) throws -> URL? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let oldURL = project.listedURL
        guard name != oldURL.lastPathComponent, isUsableFolderName(name, in: oldURL.deletingLastPathComponent()) else { return nil }
        guard !isMovingFolder else { throw FolderMoveError.busy }
        // Renaming the library root or the Trash would leave the stored
        // location and its bookmark pointing at a folder that is gone.
        guard !project.isRoot, !project.isDefault, !project.isTrash else { throw FolderMoveError.protectedFolder }
        let isLink = project.linkURL != nil
        let newURL = oldURL.deletingLastPathComponent().appendingPathComponent(name, isDirectory: !isLink)
        try FileManager.default.moveItem(at: oldURL, to: newURL)
        if isLink { relocateLink(of: project, to: newURL) } else { relocateFolder(project, to: newURL) }
        return newURL
    }

    enum FolderMoveError: Error, LocalizedError, Equatable {
        case protectedFolder, invalidDestination, descendant, conflict, unsavedChanges, busy

        var errorDescription: String? {
            switch self {
            case .protectedFolder: return "This folder cannot be moved."
            case .invalidDestination: return "Choose a folder in the same library."
            case .descendant: return "A folder cannot be moved into itself or its subfolders."
            case .conflict: return "A folder with this name already exists at the destination."
            case .unsavedChanges: return "Save the pending changes before moving this folder."
            case .busy: return "A folder is already being moved."
            }
        }
    }

    /// Moves within one library without replacing files or changing Note identities.
    /// The watcher must ignore the intermediate paths until the model follows the disk.
    func moveFolder(_ project: Project, to destination: URL) async throws {
        guard !isMovingFolder else { throw FolderMoveError.busy }
        let root = project.getParent()
        guard !project.isRoot, !project.isDefault, !project.isTrash, root.isRoot,
            projects.contains(where: { $0 === project })
        else { throw FolderMoveError.protectedFolder }
        // What would move is the folder it points to, leaving the link broken.
        guard project.linkURL == nil else { throw FolderMoveError.protectedFolder }

        isMovingFolder = true
        defer {
            isMovingFolder = false
            let completions = folderMoveCompletions
            folderMoveCompletions.removeAll()
            for completion in completions { completion() }
        }
        let source = project.url
        let rootURL = root.url
        let target = try await Task.detached {
            try Self.folderMoveTarget(source: source, destination: destination, root: rootURL)
        }.value
        guard target.path != source.path else { return }

        let notes = noteList.filter { $0.url.path.hasPrefix(source.path + "/") }
        for note in notes where note.needsSave {
            guard note.flushPendingSave(globalStorage: false) else { throw FolderMoveError.unsavedChanges }
        }
        movingFolderPaths = (source, target)
        for note in notes { note.isMovingWithFolder = true }
        var movedOnDisk = false
        defer {
            for note in notes {
                note.isMovingWithFolder = false
                if note.needsSave { _ = note.flushPendingSave(globalStorage: false) }
            }
            movingFolderPaths = nil
            let events = deferredMoveEvents
            deferredMoveEvents.removeAll()
            for (url, handler) in events {
                let path = url.path
                if movedOnDisk, path == source.path || path.hasPrefix(source.path + "/") {
                    handler(URL(fileURLWithPath: target.path + path.dropFirst(source.path.count)))
                } else {
                    handler(url)
                }
            }
        }
        try await Task.detached {
            // An exclusive rename cannot overwrite a racing destination or
            // fall back to a long, partially completed cross-volume copy.
            let result = source.path.withCString { from in
                target.path.withCString { to in renamex_np(from, to, UInt32(RENAME_EXCL)) }
            }
            guard result == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        }.value
        movedOnDisk = true

        let parentURL = target.deletingLastPathComponent()
        var parent = root
        let components = parentURL.pathComponents.dropFirst(rootURL.pathComponents.count)
        for component in components {
            let url = parent.url.appendingPathComponent(component, isDirectory: true)
            if let existing = projects.first(where: { $0.url.path == url.path }) {
                parent = existing
            } else {
                let folder = Project(url: url, parent: parent)
                _ = add(project: folder)
                parent = folder
            }
        }
        relocateFolder(project, to: target)
        project.parent = parent
    }

    /// Unrelated watcher events keep flowing; affected events are rechecked
    /// against their final paths after a successful move, or their old paths on failure.
    func deferDuringFolderMove(at url: URL, handler: @escaping (URL) -> Void) -> Bool {
        let url = url.resolvingSymlinksInPath()
        guard let paths = movingFolderPaths,
            [paths.source, paths.target].contains(where: { url.path == $0.path || url.path.hasPrefix($0.path + "/") })
        else { return false }
        deferredMoveEvents.append((url, handler))
        return true
    }

    func deferUntilFolderMoveFinishes(_ completion: @escaping () -> Void) -> Bool {
        guard isMovingFolder else { return false }
        folderMoveCompletions.append(completion)
        return true
    }

    nonisolated private static func folderMoveTarget(source: URL, destination: URL, root: URL) throws -> URL {
        let source = source.resolvingSymlinksInPath().standardizedFileURL
        let parent = destination.resolvingSymlinksInPath().standardizedFileURL
        let root = root.resolvingSymlinksInPath().standardizedFileURL
        guard source.path.hasPrefix(root.path + "/"),
            parent.path == root.path || parent.path.hasPrefix(root.path + "/")
        else { throw FolderMoveError.invalidDestination }
        guard parent.path != source.path, !parent.path.hasPrefix(source.path + "/") else { throw FolderMoveError.descendant }
        var folder = parent
        while folder.path != root.path {
            let values = try folder.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isHiddenKey])
            guard values.isDirectory == true, values.isPackage != true,
                values.isHidden != true,
                !folder.lastPathComponent.hasPrefix("."),
                !attachmentDirectoryNames.contains(folder.lastPathComponent)
            else { throw FolderMoveError.invalidDestination }
            folder.deleteLastPathComponent()
        }
        let target = parent.appendingPathComponent(source.lastPathComponent, isDirectory: true)
        guard target.path != source.path else { return source }
        guard !FileManager.default.fileExists(atPath: target.path) else { throw FolderMoveError.conflict }
        return target
    }

    /// `project` and every registered folder under it, with their notes.
    private func tree(of project: Project) -> (folders: [Project], notes: [Note]) {
        let folders = projects.filter { $0 === project || Self.isFolder($0, inside: project) }
        let paths = Set(folders.map(\.url.path))
        return (folders, noteList.filter { $0.project == project || paths.contains($0.project.url.path) })
    }

    /// Writes the waiting edits of every note in `project` and the folders
    /// under it. Deleting a folder calls this before moving it to the Trash:
    /// flushed afterwards by `removeBy(project:)`, the save found its file
    /// gone, so an edit typed in the last 1.5s never reached the Trash copy.
    public func flushPendingSaves(inside project: Project) {
        for note in tree(of: project).notes where note.needsSave {
            _ = note.flushPendingSave(globalStorage: false)
        }
    }

    /// Drops a folder and every registered folder under it, with their notes.
    /// Left behind, a subfolder of a deleted folder stayed a Move target that
    /// recreated the deleted path, and its notes could still be saved.
    public func removeBy(project: Project) {
        let (removed, list) = tree(of: project)

        for note in list {
            // A library root removed from the sidebar keeps its files, so an
            // edit still waiting is written first; a folder already moved to
            // the Trash fails closed here and recreates nothing.
            if note.needsSave { _ = note.flushPendingSave(globalStorage: false) }
            note.retireAfterRemoval()
            removeBy(note: note)
        }

        projects.removeAll { candidate in removed.contains { $0 === candidate } || candidate == project }
        for folder in removed + [project] {
            loadedProjectInfo.removeValue(forKey: folder.url.path)
        }
    }

    /// Whether `folder` sits below `ancestor`, by parent chain or by path.
    /// Paths are compared as registered and resolved, since a folder may be
    /// registered under /tmp while its child came in under /private/tmp.
    static func isFolder(_ folder: Project, inside ancestor: Project) -> Bool {
        guard folder != ancestor else { return false }
        if folder.isDescendant(of: ancestor) { return true }
        let paths = { (url: URL) in [url.standardizedFileURL.path, url.resolvingSymlinksInPath().standardizedFileURL.path] }
        let ancestorPaths = paths(ancestor.url)
        return paths(folder.url).contains { path in
            ancestorPaths.contains { path.hasPrefix($0 + "/") }
        }
    }

    public func add(project: Project) -> [Project] {
        var added = [Project]()

        if !projects.contains(project) {
            projects.append(project)
            added.append(project)
        }

        let shouldScanSubProjects: Bool
        if project.isRoot {
            if UserDefaultsManagement.isSingleMode, let singleModeUrl = UserDefaultsManagement.singleModeURL {
                shouldScanSubProjects =
                    FileManager.default.directoryExists(atUrl: singleModeUrl)
                    && project.url == singleModeUrl
            } else {
                shouldScanSubProjects = true
            }
        } else {
            shouldScanSubProjects = false
        }

        if shouldScanSubProjects {
            added += registerLibraryFolders(under: project)
        }

        return added
    }

    /// Registers a freshly imported folder tree (for example from a Notion or
    /// Roam `.zip` export), its nested non-attachment subfolders, and all
    /// written note files so the sidebar and search see them immediately.
    @MainActor
    public func registerImportedFolder(at folderURL: URL, noteURLs: [URL]) -> Project {
        let main = getMainProject()
        let rootProject = Project(url: folderURL, label: folderURL.lastPathComponent, parent: main)
        _ = add(project: rootProject)
        _ = registerLibraryFolders(under: rootProject)
        addImportedNotes(noteURLs)
        // The watcher may have listed the folder while it was being written.
        return projects.first { $0 == rootProject } ?? rootProject
    }

    private func startAccessingSecurityScopedResourceIfNeeded(_ url: URL, bookmarkData: Data?) {
        guard bookmarkData != nil else {
            return
        }

        if url.startAccessingSecurityScopedResource() {
            scopedURLs.append(url)
        }
    }

    static func isSystemTrashProject(_ project: Project) -> Bool {
        guard project.isTrash,
            let systemTrash = try? FileManager.default.url(
                for: .trashDirectory,
                in: .allDomainsMask,
                appropriateFor: project.url,
                create: false)
        else { return false }

        return systemTrash.resolvingSymlinksInPath().standardizedFileURL
            == project.url.resolvingSymlinksInPath().standardizedFileURL
    }

    static func shouldHideRemovedTrashItem(at url: URL, in project: Project) -> Bool {
        project.isTrash
            && (try? url.extendedAttribute(forName: AppIdentifier.removedFromTrashKey)) != nil
    }

    public static func sharedInstance() -> Storage {
        guard let storage = instance else {
            instance = Storage()
            return instance!
        }
        return storage
    }

    public func loadProjects(withTrash: Bool = false, skipRoot: Bool = false) {
        if !skipRoot {
            noteList.removeAll()
            loadedProjectInfo.removeAll()
            noteList.append(contentsOf: openedNotes)
        }

        let singleModeRootProject: Project? = {
            guard UserDefaultsManagement.isSingleMode,
                let singleModeURL = UserDefaultsManagement.singleModeURL,
                FileManager.default.directoryExists(atUrl: singleModeURL)
            else {
                return nil
            }
            return getRootProject()
        }()

        for project in projects {
            if project.isTrash, !withTrash {
                continue
            }

            if project.isRoot, skipRoot {
                continue
            }
            if let singleModeRootProject, project.isDescendant(of: singleModeRootProject) {
                loadLabel(project)
                continue
            }
            if UserDefaultsManagement.isSingleMode, let singleModeUrl = UserDefaultsManagement.singleModeURL {
                let singleRootUrl = singleModeUrl.deletingLastPathComponent()
                if project.url == singleModeUrl {
                    loadLabel(project)
                }
                if project.url == singleRootUrl {
                    loadLabel(project)
                }
            } else {
                loadLabel(project)
            }
        }
    }

    public func reconfigureForSingleMode(originalFileURL: URL? = nil, siblingFiles: [URL]? = nil) {
        guard UserDefaultsManagement.isSingleMode,
            let singleModeUrl = UserDefaultsManagement.singleModeURL
        else {
            return
        }

        for url in scopedURLs {
            url.stopAccessingSecurityScopedResource()
        }
        scopedURLs.removeAll()

        let singleModeScopeURL = UserDefaultsManagement.singleModeScopeURL ?? singleModeUrl
        let singleModeScopeBookmark = UserDefaultsManagement.singleModeAccessBookmark ?? UserDefaultsManagement.singleModeBookmark
        startAccessingSecurityScopedResourceIfNeeded(singleModeScopeURL, bookmarkData: singleModeScopeBookmark)

        let rootUrl =
            FileManager.default.directoryExists(atUrl: singleModeUrl)
            ? singleModeUrl : singleModeUrl.deletingLastPathComponent()
        openedNotes.removeAll { $0.url.isInside(directory: rootUrl) }

        projects.removeAll()
        noteList.removeAll()
        loadedProjectInfo.removeAll()
        pinned = 0

        let project = addRootProject(url: rootUrl)
        loadProjects()
        resetResidentNotePaths()

        // Sandbox fallback: in App Store builds the sandbox extension from
        // application:open: may not persist to the deferred directory enumeration
        // in loadLabel. Use the pre-enumerated sibling files to populate the list
        // so ALL .md files in the directory are visible, not just the opened one.
        if noteList.isEmpty, let files = siblingFiles, !files.isEmpty {
            for fileURL in files {
                let resolved = fileURL.resolvingSymlinksInPath()
                guard FileManager.default.fileExists(atPath: resolved.path),
                    !FileManager.default.directoryExists(atUrl: resolved)
                else { continue }
                let note = Note(url: resolved, with: project)
                note.loadMetadataFromDisk()
                noteList.append(note)
            }
        } else if noteList.isEmpty, let fileURL = originalFileURL {
            // Final fallback: just the opened file
            let resolved = fileURL.resolvingSymlinksInPath()
            if FileManager.default.fileExists(atPath: resolved.path),
                !FileManager.default.directoryExists(atUrl: resolved)
            {
                let note = Note(url: resolved, with: project)
                note.loadMetadataFromDisk()
                noteList.append(note)
            }
        }
    }

    /// Leaves single-file mode in place, back to the library the app
    /// launched with. Call after `UserDefaultsManagement.clearSingleMode()`.
    public func reconfigureForLibrary() {
        guard !UserDefaultsManagement.isSingleMode, let url = UserDefaultsManagement.storageUrl else { return }

        for url in scopedURLs {
            url.stopAccessingSecurityScopedResource()
        }
        scopedURLs.removeAll()
        startAccessingSecurityScopedResourceIfNeeded(url, bookmarkData: UserDefaultsManagement.storageBookmark)

        projects.removeAll()
        noteList.removeAll()
        loadedProjectInfo.removeAll()
        pinned = 0

        addRootProject(url: url)
        checkLibraryTrash()
        loadProjects()
        resetResidentNotePaths()
        loadDocuments {}
    }

    func loadDocuments(tryCount: Int = 0, completion: @escaping () -> Void) {
        noteList = sortNotes(noteList: noteList, filter: "")

        guard !checkFirstRun() else {
            if tryCount == 0 {
                loadProjects()
                loadDocuments(tryCount: 1) {}
                return
            }
            return
        }
    }

    public func getMainProject() -> Project {
        projects.first!
    }

    public func getProjects() -> [Project] {
        projects
    }

    public func getProjectBy(element: Int) -> Project? {
        if projects.indices.contains(element) {
            return projects[element]
        }

        return nil
    }

    public func getProjectPaths() -> [String] {
        var pathList: [String] = []
        let projects = getProjects()

        for project in projects {
            pathList.append(NSString(string: project.url.path).expandingTildeInPath)
        }
        // Opened files' folders are watched too, so an edit made in another
        // app reaches the editor instead of being saved over. A new file
        // there finds no folder in `projects` and is not listed.
        for path in Set(openedNotes.map(\.project.url.path)) where !pathList.contains(path) {
            pathList.append(path)
        }

        return pathList
    }

    public func getProjectBy(url: URL) -> Project? {
        if let project = projectContaining(url) { return project }
        // File events report the path as the disk names it (/private/tmp,
        // a symlinked library's target) while folders are registered by the
        // resolved path; without this a note created there was never listed.
        // The folder is resolved, not the file: resolution keeps /private on
        // a path that does not exist (yet, or any more).
        let resolved = Self.resolvingFolder(of: url)
        guard resolved.path != url.path else { return nil }
        return projectContaining(resolved)
    }

    nonisolated static func resolvingFolder(of url: URL) -> URL {
        url.deletingLastPathComponent().resolvingSymlinksInPath().appendingPathComponent(url.lastPathComponent)
    }

    func projectContainingPathAsGiven(_ url: URL) -> Bool {
        projectContaining(url) != nil
    }

    private func projectContaining(_ url: URL) -> Project? {
        let projectURL = url.deletingLastPathComponent()
        let path = projectURL.path

        // Find all projects that could be parents (prefix match)
        let candidates = projects.filter { project in
            let projectPath = project.url.path
            if path == projectPath {
                return true
            }
            let normalized = projectPath.hasSuffix("/") ? projectPath : projectPath + "/"
            return path.hasPrefix(normalized)
        }

        // Return the one with the longest path (most specific match)
        return candidates.max(by: { $0.url.path.count < $1.url.path.count })
    }

    func sortNotes(noteList: [Note], filter: String, project: Project? = nil, operation: Operation? = nil) -> [Note] {
        let precedes = noteOrder(filter: filter)
        return noteList.sorted { operation?.isCancelled == true ? false : precedes($0, $1) }
    }

    /// Whether the first note is listed before the second.
    func noteOrder(filter: String) -> (Note, Note) -> Bool {
        let hasFilter = !filter.isEmpty
        // Read once per sort: the comparator runs n log n times and each
        // UserDefaults read costs more than the comparison itself.
        let sort = UserDefaultsManagement.sort
        let sortDirection: SortDirection = UserDefaultsManagement.sortDirection ? .desc : .asc

        return { [self] in
            if hasFilter {
                let firstMatch = $0.title.range(of: filter, options: [.caseInsensitive, .anchored]) != nil
                if firstMatch {
                    let secondMatch = $1.title.range(of: filter, options: [.caseInsensitive, .anchored]) != nil
                    if secondMatch {
                        return sortQuery(note: $0, next: $1, sort: sort, sortDirection: sortDirection)
                    }
                    return true
                }
            }

            return sortQuery(note: $0, next: $1, sort: sort, sortDirection: sortDirection)
        }
    }

    private func sortQuery(note: Note, next: Note, sort: SortBy, sortDirection: SortDirection) -> Bool {
        if note.isPinned == next.isPinned {
            switch sort {
            case .creationDate:
                if let prevDate = note.creationDate, let nextDate = next.creationDate {
                    return sortDirection == .asc && prevDate < nextDate || sortDirection == .desc && prevDate > nextDate
                }
            case .modificationDate, .none:
                return sortDirection == .asc && note.modifiedLocalAt < next.modifiedLocalAt || sortDirection == .desc && note.modifiedLocalAt > next.modifiedLocalAt
            case .title:
                let result = note.title.localizedStandardCompare(next.title)
                return sortDirection == .asc && result == .orderedAscending || sortDirection == .desc && result == .orderedDescending
            }
        }

        return note.isPinned && !next.isPinned
    }

    func loadLabel(_ item: Project, loadContent: Bool = false) {
        let result = readDirectoryWithStatus(item.url)
        let documents = result.items
        let contentModifiedAt = directoryContentModifiedAt(item.url)

        for document in documents {
            let url = document.url

            guard !Self.shouldHideRemovedTrashItem(at: url, in: item) else { continue }

            if let currentNoteURL = EditTextView.note?.url,
                currentNoteURL.resolvingSymlinksInPath().path == url.resolvingSymlinksInPath().path
            {
                // Re-use the existing Note object so the currently open file
                // stays visible in the list after a single-mode reload.
                if let existingNote = EditTextView.note {
                    if existingNote.isPinned {
                        pinned += 1
                    }
                    noteList.append(existingNote)
                }
                continue
            }

            let note = Note(url: Self.resolvingFolder(of: url), with: item)

            if url.pathComponents.isEmpty {
                continue
            }

            note.modifiedLocalAt = document.modificationDate
            note.creationDate = document.creationDate
            note.project = item

            note.isPinned = PinSync.isPinned(note.url)

            if loadContent {
                note.load()
            }

            if note.isPinned {
                pinned += 1
            }

            noteList.append(note)
        }
        loadedProjectInfo[item.url.path] = LoadedProjectInfo(
            lastScan: Date(),
            contentModifiedAt: contentModifiedAt,
            hadError: result.hadError
        )
    }

    public func loadMissingNotes(for project: Project) {
        let projectPath = project.url.path
        let now = Date()
        let contentModifiedAt = directoryContentModifiedAt(project.url)

        if let info = loadedProjectInfo[projectPath] {
            if !info.hadError {
                if project.isCloudDrive {
                    if now.timeIntervalSince(info.lastScan) < 2.0 {
                        return
                    }
                } else {
                    if let contentModifiedAt = contentModifiedAt,
                        contentModifiedAt == info.contentModifiedAt
                    {
                        return
                    }

                    if contentModifiedAt == nil,
                        now.timeIntervalSince(info.lastScan) < 1.0
                    {
                        return
                    }
                }
            } else if now.timeIntervalSince(info.lastScan) < 2.0 {
                return
            }
        }

        let result = readDirectoryWithStatus(project.url)
        let documents = result.items
        // One set instead of scanning the whole list for every file.
        let loadedPaths = Set(noteList.map { $0.url.path })
        // Built for the first document not found by its path: resolving every
        // note's links held each folder click in a large iCloud library.
        lazy var loadedResolvedPaths = Set(noteList.map { $0.url.resolvingSymlinksInPath().path })
        let wasListed = loadedProjectInfo[projectPath]?.hadError == false
        var arrived: [Note] = []

        for document in documents {
            let url = Self.resolvingFolder(of: document.url)

            guard !Self.shouldHideRemovedTrashItem(at: url, in: project) else { continue }

            // Check if note is already loaded to avoid duplicates
            if loadedPaths.contains(url.path) || loadedResolvedPaths.contains(url.resolvingSymlinksInPath().path) {
                continue
            }

            let note = Note(url: url, with: project)

            if url.pathComponents.isEmpty {
                continue
            }

            note.modifiedLocalAt = document.modificationDate
            note.creationDate = document.creationDate
            note.project = project

            note.isPinned = PinSync.isPinned(note.url)

            if note.isPinned {
                pinned += 1
            }

            noteList.append(note)
            arrived.append(note)
        }
        loadedProjectInfo[projectPath] = LoadedProjectInfo(
            lastScan: now,
            contentModifiedAt: contentModifiedAt,
            hadError: result.hadError
        )
        if wasListed, !arrived.isEmpty { missingNotesListed?(arrived) }
    }

    /// Reconcile a Trash project before presenting it. FSEvents can coalesce
    /// or delay a removal from the system Trash, so the in-memory list may
    /// still contain a Note whose file is already gone. Retiring the old
    /// object closes every late-save path before it is removed from storage.
    func retireMissingNotes(in project: Project) {
        let missingNotes = noteList.filter {
            $0.project == project
                && (!FileManager.default.fileExists(atPath: $0.url.path)
                    || Self.shouldHideRemovedTrashItem(at: $0.url, in: project))
        }
        for note in missingNotes {
            note.retireAfterRemoval()
            removeBy(note: note)
        }
    }

    private func directoryContentModifiedAt(_ url: URL) -> Date? {
        Self.contentModifiedAt(url)
    }

    /// A URL caches its resource values, and a project keeps one URL for its
    /// whole life: read without clearing, the date never moved, so a local
    /// folder looked unchanged and `loadMissingNotes` skipped its rescan.
    nonisolated static func contentModifiedAt(_ url: URL) -> Date? {
        var url = url
        url.removeAllCachedResourceValues()
        return (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    struct DirectoryReadResult {
        let items: [DirectoryItem]
        let hadError: Bool
    }

    func readDirectoryWithStatus(_ url: URL) -> DirectoryReadResult {
        let url = url.resolvingSymlinksInPath()

        do {
            let directoryFiles =
                try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.contentModificationDateKey, .creationDateKey, .typeIdentifierKey, .fileSizeKey], options: .skipsHiddenFiles)

            let items =
                directoryFiles.filter {
                    allowedExtensions.contains($0.pathExtension.lowercased())
                        && isValidUTI(url: $0)
                }
                .map { url in
                    DirectoryItem(
                        url: url,
                        modificationDate: (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date.distantPast,
                        creationDate: (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? Date.distantPast
                    )
                }
            return DirectoryReadResult(items: items, hadError: false)
        } catch {
            AppDelegate.trackError(error, context: "Storage.notFound: \(url.path)")
        }

        return DirectoryReadResult(items: [], hadError: true)
    }

    public func readDirectory(_ url: URL) -> [DirectoryItem] {
        readDirectoryWithStatus(url).items
    }

    public func isValidUTI(url: URL) -> Bool {
        // A directory listing prefetches the size, so this costs no extra
        // stat per note at launch; other URLs fall back to reading it.
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map { UInt64($0) } ?? url.fileSize
        guard size < 100_000_000 else {
            return false
        }

        guard let typeIdentifier = (try? url.resourceValues(forKeys: [.typeIdentifierKey]))?.typeIdentifier else {
            return false
        }

        guard let utType = UTType(typeIdentifier) else {
            return false
        }

        if utType.conforms(to: .directory) {
            return false
        }

        return utType.conforms(to: .text)
            || utType.conforms(to: .plainText)
            || typeIdentifier == "net.daringfireball.markdown"
            || typeIdentifier == "public.markdown"
    }

    func add(_ note: Note) {
        if !noteList.contains(where: { $0.name == note.name && $0.project == note.project }) {
            noteList.append(note)
        }
    }

    func removeBy(note: Note) {
        if let i = noteList.firstIndex(where: { $0 === note }) {
            noteList.remove(at: i)
        }
    }

    /// Pure decision the storage takes on first launch / each launch about
    /// whether to seed the bundled demo folders. Extracted as a static helper
    /// so the case matrix (specifically the V3.5.1 regression `13964acd` where
    /// existing users with non-empty noteLists never got the initialized flag
    /// set) is regression-testable without spinning up a real Storage.
    enum InitContentDecision: Equatable {
        case skip  // already initialized; nothing to do
        case markInitialized  // user has notes; just record the flag
        case createInitFolders  // empty noteList + flag unset; seed demo
    }

    static func decideInitContent(noteListIsEmpty: Bool, hasCreatedInitContent: Bool) -> InitContentDecision {
        if !noteListIsEmpty { return .markInitialized }
        if hasCreatedInitContent { return .skip }
        return .createInitFolders
    }

    func checkFirstRun() -> Bool {
        switch Storage.decideInitContent(
            noteListIsEmpty: noteList.isEmpty,
            hasCreatedInitContent: UserDefaultsManagement.hasCreatedInitContent
        ) {
        case .markInitialized:
            UserDefaultsManagement.hasCreatedInitContent = true
            return false
        case .skip:
            return false
        case .createInitFolders:
            break
        }

        guard let resourceURL = Bundle.main.resourceURL else {
            return false
        }

        guard let destination = getDemoSubdirURL() else {
            return false
        }

        // Skip directory structure in single mode
        if UserDefaultsManagement.isSingleMode {
            return true
        }

        // The note list may skip iCloud notes not downloaded yet, and the
        // iPhone may have written the guide before the Mac read it.
        guard
            GuideSeed.shouldSeed(
                libraryHasNotes: GuideSeed.libraryHasNotes(at: destination, extensions: allowedExtensions),
                guideFolderExists: GuideSeed.guideFolderExists(in: destination),
                seededOnThisDevice: false)
        else {
            UserDefaultsManagement.hasCreatedInitContent = true
            return false
        }

        let plan = GuideSeed.plan(forLanguage: Locale.preferredLanguages.first ?? "")
        let initialURL = resourceURL.appendingPathComponent("Initial")
        let folderURL = destination.appendingPathComponent(plan.folder)

        do {
            try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true, attributes: nil)
            for file in plan.notes {
                let source = initialURL.appendingPathComponent(file)
                if FileManager.default.fileExists(atPath: source.path) {
                    try? FileManager.default.copyItem(at: source, to: folderURL.appendingPathComponent(file))
                }
            }

            // Rescan subdirectories and add them as projects
            guard let rootProject = getRootProject() else {
                return false
            }
            _ = registerLibraryFolders(under: rootProject)
        } catch {
            AppDelegate.trackError(error, context: "Storage.initialSetup")
            return false
        }

        // A new library opens on the introduction.
        if let first = plan.notes.first {
            // Resolved as every loaded note's URL is, or a library reached
            // through a symlink opens on nothing.
            UserDefaultsManagement.lastSelectedURL = folderURL.appendingPathComponent(first).resolvingSymlinksInPath()
        }
        UserDefaultsManagement.hasCreatedInitContent = true
        return true
    }

    /// The guide folder the library started with, when it is still there.
    func guideProject() -> Project? {
        guard let root = getRootProject() else { return nil }
        return projects.first { !$0.isTrash && GuideSeed.isGuideFolder($0.url, root: root.url) }
    }

    func getBy(url: URL) -> Note? {
        if noteList.isEmpty {
            return nil
        }

        // Every file event lands here, and a pull brings thousands of files
        // that are not listed. No link to a folder changes a file's name, so
        // the names alone settle those, without a path built per note.
        let name = url.lastPathComponent.lowercased()
        let named = noteList.filter { $0.name.lowercased() == name }
        guard !named.isEmpty else { return nil }

        // The exact path first handles case-sensitive volumes holding both
        // README.md and readme.md, then the path in any case, then the path
        // with links resolved.
        let exactPath = url.path
        if let note = named.first(where: { $0.url.path == exactPath }) { return note }
        let path = exactPath.lowercased()
        if let note = named.first(where: { $0.url.path.lowercased() == path }) { return note }
        let resolvedPath = url.resolvingSymlinksInPath().path
        return named.first(where: { $0.url.resolvingSymlinksInPath().path == resolvedPath })
            ?? named.first(where: { $0.url.resolvingSymlinksInPath().path.lowercased() == resolvedPath.lowercased() })
    }

    func getBy(name: String) -> Note? {
        noteList.first(where: {
            $0.name == name

        })
    }

    func getBy(title: String) -> Note? {
        noteList.first(where: {
            $0.title.lowercased() == title.lowercased()

        })
    }

    func getBy(startWith: String) -> [Note]? {
        noteList.filter {
            $0.title.starts(with: startWith)
        }
    }

    func getDemoSubdirURL() -> URL? {
        if let project = projects.first {
            return project.url
        }

        return nil
    }

    func removeNotes(
        notes: [Note],
        fsRemove: Bool = true,
        completely: Bool = false,
        partialFailure: ((Int) -> Void)? = nil,
        didRemove: (([Note]) -> Void)? = nil,
        completion: @escaping ([URL: URL]?) -> Void
    ) {
        guard !notes.isEmpty else {
            completion(nil)
            return
        }

        // Run the file IO first. If the trash / move fails for a note, keep
        // it in the in-memory list and the sidebar so the user does not see
        // it disappear from the UI while the file is still on disk. Without
        // this ordering a denied permission, full Trash, or iCloud stall
        // would silently make the note vanish from MiaoYan but persist as
        // an orphan file.
        var removed = [URL: URL]()
        var succeeded = [Note]()
        var failedCount = 0

        for note in notes {
            if !fsRemove {
                succeeded.append(note)
                continue
            }

            // Preserve the latest editor bytes in the recoverable Trash copy.
            // The watcher path skips this because its file is already gone;
            // flushing there would recreate the externally removed note.
            guard note.flushPendingSave(globalStorage: false) else {
                failedCount += 1
                continue
            }

            // A file opened from Finder belongs to its own folder, not the
            // library: deleting it only closes it here, and the file stays
            // where it is rather than moving into the library's Trash.
            if note.project.isExternal {
                succeeded.append(note)
                continue
            }

            let originalPath = note.url.path
            if let removal = note.removeFile(completely: completely) {
                if case .moved(let destination, let original) = removal {
                    removed[destination] = original
                }
                succeeded.append(note)
            } else if !FileManager.default.fileExists(atPath: originalPath) {
                // removeFile returned nil because the file was already gone.
                // Treat as success so the empty row does not linger.
                succeeded.append(note)
            } else {
                failedCount += 1
            }
        }

        for note in succeeded {
            note.retireAfterRemoval()
            removeBy(note: note)
            openedNotes.removeAll { $0 === note }
        }
        didRemove?(succeeded)

        if failedCount > 0 {
            let warning = NSError(
                domain: "com.tw93.miaoyan.delete",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "removeNotes: \(failedCount) of \(notes.count) failed"])
            AppDelegate.trackError(warning, context: "Storage.removeNotes.partialFailure")
            partialFailure?(failedCount)
        }

        if !removed.isEmpty {
            completion(removed)
        } else {
            completion(nil)
        }
    }

    func getSubFolders(url: URL) -> [NSURL]? {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .isHiddenKey, .isSymbolicLinkKey]
        let options: FileManager.DirectoryEnumerationOptions = [.skipsHiddenFiles, .skipsPackageDescendants, .skipsSubdirectoryDescendants]

        guard let fileEnumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys, options: options) else {
            return nil
        }

        var extensions = allowedExtensions
        // Common image and file extensions to skip as "folders"
        for ext in ["jpg", "png", "gif", "jpeg", "json", "JPG", "PNG", ".icloud"] {
            extensions.append(ext)
        }
        // Specific folder names to skip
        let skipFolders = Set([".cache", "i", ".Trash", "files"])

        var subDirs = [NSURL]()

        for case let fileURL as URL in fileEnumerator {
            // Skip check for extensions (optimization: check extension first as it's faster)
            if extensions.contains(fileURL.pathExtension) { continue }

            // Skip check for specific folder names
            if skipFolders.contains(fileURL.lastPathComponent) { continue }
            if Self.isHiddenAssetsFolder(fileURL, allowedExtensions: allowedExtensions) { continue }

            do {
                let resourceValues = try fileURL.resourceValues(forKeys: Set(keys))

                // Symlinks first: .isDirectoryKey follows the link, so a directory-symlink
                // would otherwise be appended twice.
                if resourceValues.isSymbolicLink ?? false {
                    let resolved = fileURL.resolvingSymlinksInPath()
                    var isDir: ObjCBool = false
                    if FileManager.default.fileExists(atPath: resolved.path, isDirectory: &isDir),
                        isDir.boolValue,
                        let resolvedValues = try? resolved.resourceValues(forKeys: [.isPackageKey]),
                        !(resolvedValues.isPackage ?? true)
                    {
                        if isAttachmentOnlyFolder(url: resolved) { continue }
                        subDirs.append(fileURL as NSURL)
                    }
                    continue
                }

                if let isDirectory = resourceValues.isDirectory, isDirectory,
                    let isPackage = resourceValues.isPackage, !isPackage
                {
                    if isAttachmentOnlyFolder(url: fileURL) { continue }
                    subDirs.append(fileURL as NSURL)
                }
            } catch {
                continue
            }
        }

        return subDirs
    }

    /// `assets` usually holds a page's images, often in subfolders the
    /// attachment-only check below lets through, so it stays out of the
    /// sidebar unless notes sit directly in it: a folder of notes someone
    /// named assets used to disappear.
    nonisolated static func isHiddenAssetsFolder(_ url: URL, allowedExtensions: [String]) -> Bool {
        guard url.lastPathComponent == "assets" else { return false }
        let children = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return !children.contains { allowedExtensions.contains($0.pathExtension.lowercased()) }
    }

    /// True when `url` is a leaf folder that holds only attachment-style files:
    /// at least one file, no note file (md/markdown/txt), and no subfolder. Such
    /// folders (an `images` / `videos` dir of inline media, regardless of name)
    /// carry nothing to navigate to, so the sidebar hides them. Empty folders and
    /// folders that contain notes or subfolders return false, so a freshly created
    /// folder still appears. Immediate children only, no recursion, so a large
    /// media dir costs one shallow read and symlink loops are impossible.
    func isAttachmentOnlyFolder(url: URL) -> Bool {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey]
        let options: FileManager.DirectoryEnumerationOptions = [.skipsHiddenFiles, .skipsPackageDescendants, .skipsSubdirectoryDescendants]
        guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys, options: options) else {
            return false
        }

        var hasFile = false
        for case let fileURL as URL in enumerator {
            let values = try? fileURL.resourceValues(forKeys: Set(keys))
            // A subfolder means this is a structural folder, not a leaf media dump.
            if values?.isDirectory == true { return false }
            // A note file means there is something to navigate to; keep it.
            if allowedExtensions.contains(fileURL.pathExtension.lowercased()) { return false }
            hasFile = true
        }

        return hasFile
    }

    public func getAllTrash() -> [Note] {
        noteList.filter {
            $0.isTrash()
        }
    }

    /// Attachments no note refers to. Most bodies are not loaded, so those
    /// are read from disk first; if any note cannot be read the result is
    /// nil, because its images would otherwise count as unused.
    /// Only files last changed before `cutoff` (a day ago) are offered.
    public func findOrphanAttachments(changedBefore cutoff: Date = Date().addingTimeInterval(-86_400), completion: @escaping @MainActor ([URL]?) -> Void) {
        var referenced = Set<String>()
        var unloaded: [Note] = []
        // Images referenced from the Trash are kept by file name: those notes
        // resolve /i/ against the Trash folder, but a restore puts them back
        // next to the images they point at.
        var trashNames = Set<String>()
        var listed = Set<String>()
        for note in noteList where !note.project.isExternal {
            listed.insert(note.url.standardizedFileURL.path)
            if note.project.isTrash, note.isContentLoaded {
                trashNames.formUnion(note.referencedAttachmentNames(in: note.content.string))
                continue
            }
            if note.isContentLoaded {
                referenced.formUnion(note.getReferencedAttachmentPaths())
            } else {
                unloaded.append(note)
            }
        }
        let folders = projects.filter { !$0.isTrash && !$0.isExternal }
        let folderURLs = folders.map(\.url)
        // Trash notes are listed only once the Trash is opened.
        let trashFolders = projects.filter(\.isTrash)
        let trashURLs = trashFolders.map(\.url)
        let extensions = allowedExtensions

        Task { @MainActor in
            // A folder can be registered (the sidebar lists its subfolders)
            // before its notes are loaded. Every folder whose attachments are
            // scanned must also have every note in it counted, listed or not.
            // A note anywhere below such a folder can reach its i/ with ../,
            // so the whole tree under it is walked, each directory once.
            let (scanned, trashFiles) = await Task.detached(priority: .userInitiated) {
                // With no i/ or files/ anywhere there is nothing to clean, and
                // no note needs reading: one only in iCloud must not turn
                // "nothing unused" into a failure.
                guard folderURLs.contains(where: { !Storage.attachmentFolders(in: $0).isEmpty }) else {
                    return (Result<[(attachmentFolders: [URL], noteFiles: [URL])], Error>.success([]), Result<[[URL]], Error>.success([]))
                }
                var walked = Set(trashURLs.map { $0.resolvingSymlinksInPath().path })
                let listings = Result {
                    try folderURLs.map { try Storage.attachmentListing(of: $0, extensions: extensions, walked: &walked) }
                }
                // The Trash is read the same way, folders inside it included:
                // a note there that cannot be read keeps everything.
                var trashWalked = Set<String>()
                let trash = Result {
                    try trashURLs.map { try Storage.noteFiles(below: $0, extensions: extensions, walked: &trashWalked) }
                }
                return (listings, trash)
            }.value
            let listings: [(attachmentFolders: [URL], noteFiles: [URL])]
            let trashListings: [[URL]]
            switch (scanned, trashFiles) {
            case (.success(let value), .success(let trash)):
                listings = value
                trashListings = trash
            case (.failure(let error), _), (_, .failure(let error)):
                AppDelegate.trackError(error, context: "Storage.findOrphanAttachments.list")
                completion(nil)
                return
            }
            var attachmentFolders: [URL] = []
            // One project per folder, looked up by path: a deep library holds
            // thousands of unlisted notes in a few hundred folders.
            var folderProjects: [String: Project] = [:]
            for project in self.projects where !project.isTrash {
                folderProjects[project.url.standardizedFileURL.path] = project
            }
            // Every folder's notes count, with or without an i/ of its own: a
            // note anywhere in the library may point at any folder's i/ with
            // ../, and the link check allows that up to the library root.
            for (project, listing) in zip(folders, listings) {
                attachmentFolders += listing.attachmentFolders
                for url in listing.noteFiles
                where !listed.contains(url.standardizedFileURL.path)
                    && !listed.contains(url.resolvingSymlinksInPath().standardizedFileURL.path)
                {
                    unloaded.append(Note(url: url, with: Self.folderProject(of: url, below: project, in: &folderProjects)))
                }
            }
            for (project, files) in zip(trashFolders, trashListings) {
                for url in files where !listed.contains(url.standardizedFileURL.path) {
                    unloaded.append(Note(url: url, with: project))
                }
            }
            let urls = unloaded.map(\.url)
            // Each note's links are found here with its read, off the main
            // actor; only the image pattern and resolving against the note's
            // folder are left for the loop below.
            let reads = await Task.detached(priority: .userInitiated) {
                urls.map { url -> (text: String, links: Set<String>)? in
                    guard let text = (try? Data(contentsOf: url)).flatMap(NoteText.decode) else { return nil }
                    return (text, AttachmentLinks.links(in: text))
                }
            }.value
            for (note, read) in zip(unloaded, reads) {
                guard let read else {  // one in an attachment folder is taken for an attachment
                    if Self.isInAttachmentFolder(note.url, below: note.project.getParent().url) { continue }
                    let error = CocoaError(.fileReadUnknown, userInfo: [NSFilePathErrorKey: note.url.path])
                    AppDelegate.trackError(error, context: "Storage.findOrphanAttachments.read")
                    completion(nil)
                    return
                }
                if note.project.isTrash {
                    trashNames.formUnion(note.referencedAttachmentNames(in: read.text, links: read.links))
                } else {
                    referenced.formUnion(note.getReferencedAttachmentPaths(in: read.text, links: read.links))
                }
            }
            let paths = referenced
            let names = trashNames
            let busy = ImagesProcessor.foldersWithCopiesUnderWay
            let orphaned = await Task.detached(priority: .userInitiated) {
                // A note kept in an attachment folder is read for its links, never offered.
                Storage.scanOrphanAttachments(folders: attachmentFolders, referenced: paths, changedBefore: cutoff, copyingInto: busy)
                    .filter { !names.contains($0.lastPathComponent) && !extensions.contains($0.pathExtension.lowercased()) }
            }.value
            completion(orphaned)
        }
    }

    /// The folder a note found by the orphan scan sits in, as a project:
    /// `/i/` resolves against it. A folder the sidebar has not registered
    /// gets a project that is not added to storage.
    private static func folderProject(of note: URL, below scanned: Project, in known: inout [String: Project]) -> Project {
        let folder = note.deletingLastPathComponent()
        let path = folder.standardizedFileURL.path
        if let project = known[path] { return project }
        let project = known[folder.resolvingSymlinksInPath().standardizedFileURL.path] ?? Project(url: folder, parent: scanned)
        known[path] = project
        return project
    }

    /// A folder's attachment folders and every note file below it, at any
    /// depth. A note in a subfolder reaches this folder's i/ with ../, and a
    /// note in a folder with no i/ of its own can reach another folder's, so
    /// the notes are walked whether this folder has attachments or not
    /// (2026-11-22: a note in a never-opened folder with no i/ above it went
    /// unread, and the image it pointed at was offered for the Trash).
    nonisolated private static func attachmentListing(
        of folder: URL, extensions: [String], walked: inout Set<String>
    ) throws -> (attachmentFolders: [URL], noteFiles: [URL]) {
        (attachmentFolders(in: folder), try noteFiles(below: folder, extensions: extensions, walked: &walked))
    }

    nonisolated private static func attachmentFolders(in folder: URL) -> [URL] {
        attachmentDirectoryNames.compactMap { name -> URL? in
            let folderURL = folder.appendingPathComponent(name)
            var isDir = ObjCBool(false)
            guard FileManager.default.fileExists(atPath: folderURL.path, isDirectory: &isDir), isDir.boolValue else { return nil }
            return folderURL
        }
    }

    /// Every note file below `folder`, at any depth, matching the extension
    /// in any case so README.MD counts. Hidden and package folders are not entered, and
    /// a directory in `walked` (the Trash, or one already walked from another folder or through a symlink) is entered
    /// once. Throws when a folder below it cannot be listed or a note is only
    /// in iCloud, since the notes there would go uncounted. A `folder` that is
    /// not there holds no notes: the library's Trash is registered before the
    /// first delete makes it, and a folder removed in Finder can still be
    /// registered.
    nonisolated private static func noteFiles(
        below folder: URL, extensions: [String], walked: inout Set<String>
    ) throws -> [URL] {
        var isFolder = ObjCBool(false)
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue else { return [] }
        var notes: [URL] = []
        var onlyInICloud: URL?
        var pending = [folder]
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .ubiquitousItemDownloadingStatusKey]
        while let directory = pending.popLast() {
            guard walked.insert(directory.resolvingSymlinksInPath().path).inserted else { continue }
            // By path: macOS 27 refuses to list the URL of a linked folder
            // (ENOTDIR), which made a library holding one unreadable here.
            let items = try FileManager.default.contentsOfDirectory(atPath: directory.path).map { directory.appendingPathComponent($0) }
            for item in items {
                let name = item.lastPathComponent
                if name.hasPrefix(".") {
                    // `.Note.md.icloud`: a note iCloud keeps only online. Its
                    // links cannot be read, so nothing is cleaned this time;
                    // every such note's download starts now, so the next run
                    // can read them all.
                    let inner = (String(name.dropFirst()) as NSString).deletingPathExtension
                    if (name as NSString).pathExtension == "icloud", extensions.contains((inner as NSString).pathExtension.lowercased()) {
                        try? FileManager.default.startDownloadingUbiquitousItem(at: item)
                        onlyInICloud = onlyInICloud ?? item
                    }
                    continue
                }
                // A linked folder is walked like any other, read through its
                // target, and `walked` stops a link back up the tree. A link
                // whose target cannot be reached (an unmounted drive) throws:
                // the notes behind it would go uncounted.
                var values = try item.resourceValues(forKeys: Set(keys))
                if values.isSymbolicLink == true {
                    let target = item.resolvingSymlinksInPath()
                    if target.path == item.path {
                        // A broken link to an image or other file is no folder.
                        let ext = item.pathExtension.lowercased()
                        if (!ext.isEmpty && !extensions.contains(ext)) || isInAttachmentFolder(item, below: folder) { continue }
                        throw CocoaError(.fileReadNoSuchFile, userInfo: [NSFilePathErrorKey: item.path])
                    }
                    values = try target.resourceValues(forKeys: Set(keys))
                }
                if values.isDirectory == true {
                    if values.isPackage != true { pending.append(item) }  // attachment folders too: a note in `files/` links files beside it
                } else if extensions.contains(item.pathExtension.lowercased()) {
                    // A note iCloud has downloaded but not brought up to date
                    // may lack a link another device just added; nothing is
                    // cleaned until it is current, as `UnusedAttachments` in
                    // MiaoYanCore holds for the iPhone.
                    if let status = values.ubiquitousItemDownloadingStatus, status != .current {
                        try? FileManager.default.startDownloadingUbiquitousItem(at: item)
                        onlyInICloud = onlyInICloud ?? item
                    }
                    notes.append(item)
                }
            }
        }
        if let onlyInICloud { throw CocoaError(.fileReadUnknown, userInfo: [NSFilePathErrorKey: onlyInICloud.path]) }
        return notes
    }

    /// The note for a file opened from Finder: the library's own note when
    /// the file is in the library, otherwise one listed under Opened. Nil
    /// for a folder or a file that is gone.
    func openFromFinder(_ url: URL) -> Note? {
        let resolved = url.resolvingSymlinksInPath()
        if let note = getBy(url: resolved) ?? getBy(url: url) { return note }
        guard FileManager.default.fileExists(atPath: resolved.path),
            !FileManager.default.directoryExists(atUrl: resolved)
        else { return nil }
        let folder = resolved.deletingLastPathComponent()
        if let root = getDefault()?.url.resolvingSymlinksInPath().path,
            resolved.path.hasPrefix(root.hasSuffix("/") ? root : root + "/"),
            let project = registeredFolder(atPath: folder.path)
        {
            let note = Note(url: resolved, with: project)
            note.load()
            note.loadModifiedLocalAt()
            add(note)
            return note
        }
        let project: Project
        if let existing = openedNotes.first(where: { $0.project.url.path == folder.path })?.project {
            project = existing
        } else {
            project = Project(url: folder, isExternal: true)
            project.showInCommon = false
            project.showInSidebar = false
            startAccessingOpenedFolder(folder)
        }
        let note = Note(url: resolved, with: project)
        note.load()
        note.loadModifiedLocalAt()
        openedNotes.append(note)
        noteList.append(note)
        return note
    }

    /// The library folder at `path`, registering the folders down to it the
    /// way the sidebar does when they are expanded. Nil when the path is one
    /// the sidebar never lists (attachments, hidden folders); such a file is
    /// opened as an outside file rather than given an ancestor's folder.
    func registeredFolder(atPath path: String) -> Project? {
        guard var project = getProjectBy(url: URL(fileURLWithPath: path).appendingPathComponent("x.md")) else { return nil }
        while project.url.path != path {
            guard
                let next = subfolders(of: project).first(where: {
                    path == $0.url.path || path.hasPrefix($0.url.path + "/")
                })
            else { return nil }
            project = next
        }
        return project
    }

    /// The sandbox grants a file opened from Finder and nothing beside it, so
    /// the folder is readable only through a bookmark of a folder the user
    /// picked earlier (`rememberOpenedFolder`); without one the bookmark
    /// below fails and its images stay blank (#582). The GitHub build is not
    /// sandboxed and reads the folder either way.
    private func startAccessingOpenedFolder(_ folder: URL) {
        let path = folder.resolvingSymlinksInPath().path
        for data in UserDefaultsManagement.openedFolderBookmarks {
            var isStale = false
            guard
                let granted = try? URL(
                    resolvingBookmarkData: data, options: .withSecurityScope, relativeTo: nil,
                    bookmarkDataIsStale: &isStale)
            else { continue }
            let root = granted.resolvingSymlinksInPath().path
            guard path == root || path.hasPrefix(root.hasSuffix("/") ? root : root + "/") else { continue }
            if granted.startAccessingSecurityScopedResource() { openedFolderScopes.append(granted) }
            return
        }
        guard
            let bookmark = try? folder.bookmarkData(
                options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        else { return }
        var isStale = false
        guard
            let scoped = try? URL(
                resolvingBookmarkData: bookmark, options: .withSecurityScope, relativeTo: nil,
                bookmarkDataIsStale: &isStale),
            scoped.startAccessingSecurityScopedResource()
        else { return }
        openedFolderScopes.append(scoped)
    }

    /// The folder of a note opened from Finder that shows local images, or
    /// links videos or files (`[Report.pdf](/files/Report.pdf)`), the app cannot read, which only the user can grant by picking it in an
    /// open panel. Nil for a library note, a readable folder or a note with
    /// no local attachments.
    func folderNeedingAccess(for note: Note) -> URL? {
        guard note.project.isExternal, !note.getAllAttachments().isEmpty else { return nil }
        let folder = note.project.url
        guard (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) == nil else { return nil }
        return folder
    }

    /// Keeps a folder the user picked readable for this run and the next
    /// ones. The newest 20 are kept, enough for the course folders a reader
    /// moves between.
    func rememberOpenedFolder(_ folder: URL) {
        guard
            let bookmark = try? folder.bookmarkData(
                options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        else { return }
        if folder.startAccessingSecurityScopedResource() { openedFolderScopes.append(folder) }
        UserDefaultsManagement.openedFolderBookmarks = Array((UserDefaultsManagement.openedFolderBookmarks + [bookmark]).suffix(20))
    }

    /// Asks in a sheet on `window` to read the folder of an opened note whose
    /// images the app cannot reach (`folderNeedingAccess`).
    /// A folder in `declined` is not asked about again this run; `declinedFolder`
    /// gets the one the user turned down, `granted` runs once it is kept.
    @MainActor
    func askToReadFolder(
        of note: Note, in window: NSWindow?, declined: Set<String>,
        declinedFolder: @escaping (String) -> Void, granted: @escaping () -> Void
    ) {
        guard let folder = folderNeedingAccess(for: note), let window, !declined.contains(folder.path) else { return }
        let panel = NSOpenPanel()
        panel.directoryURL = folder
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.message = I18n.str("Allow MiaoYan to read this folder to show the note's images")
        panel.prompt = I18n.str("Allow")
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else {
                declinedFolder(folder.path)
                return
            }
            self?.rememberOpenedFolder(url)
            granted()
        }
    }

    public func initNote(url: URL) -> Note? {
        guard let project = getProjectBy(url: url) else {
            return nil
        }

        guard !Self.shouldHideRemovedTrashItem(at: url, in: project) else {
            return nil
        }

        let note = Note(url: url, with: project)

        return note
    }

    public func remove(project: Project) {
        if let index = projects.firstIndex(of: project) {
            projects.remove(at: index)
        }
    }

    /// Flush every note with unpersisted content synchronously.
    /// Called from lifecycle hooks (applicationWillTerminate, windowWillClose,
    /// windowDidResignKey) and explicit Cmd+S so the 1.5s debounce window
    /// cannot eat user edits.
    ///
    /// The .filter() pass produces a snapshot array up front so we never
    /// iterate `noteList` directly. flushPendingSave -> executeSave can
    /// trigger storage.add(self) (line ~603, when globalStorage=true), which
    /// mutates noteList. Iterating the original would crash with the
    /// "modified during iteration" trap on a hot path that the user feels.
    @discardableResult
    public func flushPendingSaves() -> Bool {
        let dirtyNotes = noteList.filter(\.needsSave)
        var allSucceeded = true
        for note in dirtyNotes where !note.flushPendingSave() {
            allSucceeded = false
        }
        return allSucceeded
    }

    public func loadProjects(from urls: [URL]) {
        var result = [URL]()
        for url in urls {
            do {
                _ = try FileManager.default.contentsOfDirectory(atPath: url.path)
                result.append(url)
            } catch {
                AppDelegate.trackError(error, context: "Storage.enumerateNotes")
            }
        }

        let projects =
            result.compactMap {
                Project(url: $0)
            }

        guard !projects.isEmpty else {
            return
        }

        self.projects.removeAll()

        for project in projects {
            self.projects.append(project)
        }
    }

    /// Where a note goes when deleted: a free name in the library Trash,
    /// made on first use. Nil when that folder cannot be made (a read-only
    /// library root, a plain file named `Trash`), and `Note.removeFile` then
    /// hands the note to the system Trash as before.
    public func trashItem(url: URL) -> URL? {
        guard let trashURL = Storage.sharedInstance().getDefaultTrash()?.url else {
            return nil
        }
        var isDirectory = ObjCBool(false)
        if FileManager.default.fileExists(atPath: trashURL.path, isDirectory: &isDirectory) {
            guard isDirectory.boolValue else { return nil }
        } else {
            do {
                try FileManager.default.createDirectory(at: trashURL, withIntermediateDirectories: false, attributes: nil)
            } catch {
                AppDelegate.trackError(error, context: "Storage.trashDir")
                return nil
            }
        }
        return Self.freeDestination(for: url, in: trashURL)
    }

    public func systemTrashDestination(for url: URL) -> URL? {
        guard
            let systemTrash = try? FileManager.default.url(
                for: .trashDirectory, in: .allDomainsMask,
                appropriateFor: Self.isLink(url) ? url.deletingLastPathComponent() : url, create: false),
            FileManager.default.fileExists(atPath: systemTrash.path)
        else {
            return trashItem(url: url)
        }
        return Self.freeDestination(for: url, in: systemTrash)
    }

    @discardableResult
    func trashFolder(_ project: Project, pins: PinCloud = PinSync.cloud) throws -> URL? {
        // A linked folder's link is what goes: the folder it points to, its
        // notes and their pins stay.
        let listedURL = project.listedURL
        guard let destination = systemTrashDestination(for: listedURL) else { return nil }
        flushPendingSaves(inside: project)
        try FileManager.default.moveItem(at: listedURL, to: destination)
        if project.linkURL == nil { pins.removed(project.url) }
        FolderOrderSync.removed(listedURL)
        return destination
    }

    private static func freeDestination(for url: URL, in folder: URL) -> URL {
        let fileName = url.deletingPathExtension().lastPathComponent
        let fileExtension = url.pathExtension
        var destination = folder.appendingPathComponent(url.lastPathComponent)
        var index = 0
        while FileManager.default.fileExists(atPath: destination.path) || isLink(destination) {
            let nextName = fileExtension.isEmpty ? "\(fileName)_\(index)" : "\(fileName)_\(index).\(fileExtension)"
            destination = folder.appendingPathComponent(nextName)
            index += 1
        }
        return destination
    }
    deinit {
        for url in scopedURLs {
            url.stopAccessingSecurityScopedResource()
        }
    }
}
