import Darwin
import Foundation

/// Which file or folder this is, whatever it is called: a rename or a move on
/// one volume keeps all three. The creation date is there for volumes that
/// hand a deleted file's number to the next one made.
struct FileIdentity: Hashable, Sendable {
    let device: Int32
    let inode: UInt64
    let born: [Int]

    /// The item at `url` itself, a link not followed. Nil when it is missing,
    /// or is a file with other hard links, whose number does not say which
    /// of its names it is.
    init?(at url: URL) {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        guard info.st_mode & S_IFMT != S_IFREG || info.st_nlink == 1 else { return nil }
        device = info.st_dev
        inode = UInt64(info.st_ino)
        born = [Int(info.st_birthtimespec.tv_sec), info.st_birthtimespec.tv_nsec]
    }
}

extension Storage {
    /// Whether nothing is at `url` any more. A path that cannot be looked at
    /// for another reason (no permission, a stalled drive) is not gone.
    nonisolated static func isGone(_ url: URL) -> Bool {
        var info = stat()
        guard stat(url.path, &info) != 0 else { return false }
        let reason = errno
        return reason == ENOENT || reason == ENOTDIR
    }

    /// Where the item that was at `oldURL` is now, as its volume names it.
    /// Nil when it is gone, or the volume cannot look an item up by number.
    nonisolated static func currentURL(of identity: FileIdentity, movedFrom oldURL: URL) -> URL? {
        // The volume is asked through a folder still on it.
        var folder = oldURL.deletingLastPathComponent()
        var volume = statfs()
        while statfs(folder.path, &volume) != 0 {
            guard folder.pathComponents.count > 1 else { return nil }
            folder.deleteLastPathComponent()
        }
        guard volume.f_fsid.val.0 == identity.device else { return nil }
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        guard fsgetpath(&buffer, buffer.count, &volume.f_fsid, identity.inode) > 0 else { return nil }
        let url = resolvingFolder(of: URL(fileURLWithPath: String(cString: buffer), isDirectory: false))
        return FileIdentity(at: url) == identity ? url : nil
    }

    /// The folder that lists a note file at `url`, or nil when the library
    /// does not show it there: outside it, hidden, an attachment, not a note.
    /// A file opened on its own is followed only within its own folder.
    func folder(listing url: URL, for note: Note) -> Project? {
        guard !url.lastPathComponent.hasPrefix("."),
            allowedExtensions.contains(url.pathExtension.lowercased()), isValidUTI(url: url)
        else { return nil }
        let path = url.deletingLastPathComponent().path
        if note.project.isExternal { return note.project.url.path == path ? note.project : nil }
        guard !isMovingFolder,
            let folder = listedFolder(atPath: path),
            !Self.shouldHideRemovedTrashItem(at: url, in: folder)
        else { return nil }
        return folder
    }

    /// The registered folder at `path`, after a look at the disk when there
    /// is none yet: a note moved into a new folder can come before it.
    private func listedFolder(atPath path: String) -> Project? {
        if let folder = projects.first(where: { $0.url.path == path }) { return folder }
        registerFolders(near: [path])
        return projects.first { $0.url.path == path }
    }

    // MARK: - Folders

    /// Single-file mode shows one folder and never the ones below it.
    private var listsSubfolders: Bool {
        guard UserDefaultsManagement.isSingleMode else { return true }
        return UserDefaultsManagement.singleModeURL.map { FileManager.default.directoryExists(atUrl: $0) } == true
    }

    /// Registers the folders added on disk below the listed folder nearest to
    /// each path, by the rules of the first scan, and moves along those
    /// renamed or moved. Only that folder's own listing and what is new below
    /// it are read, not the whole library.
    func registerFolders(near paths: Set<String>) {
        guard !isMovingFolder, listsSubfolders else { return }
        var folders: [Project] = []
        for path in paths {
            guard let folder = nearestFolder(to: path), !folders.contains(where: { $0 === folder }) else { continue }
            folders.append(folder)
        }
        var added: [Project] = []
        var moved: [Project] = []
        for folder in folders { added += registerLibraryFolders(under: folder, moved: { moved.append($0) }) }
        if !added.isEmpty || !moved.isEmpty { foldersFollowedDisk?(added, moved) }
    }

    /// The deepest listed folder at or above `path`, nil when what lies
    /// between is never listed (hidden, attachments, the Trash).
    func nearestFolder(to path: String) -> Project? {
        let above = projects.filter { path == $0.url.path || path.hasPrefix($0.url.path + "/") }
        guard let folder = above.max(by: { $0.url.path.count < $1.url.path.count }), !folder.isTrash else { return nil }
        let between = path.dropFirst(folder.url.path.count).split(separator: "/")
        return between.contains(where: { Self.isNeverListed(String($0)) }) ? nil : folder
    }

    nonisolated static func isNeverListed(_ name: String) -> Bool {
        name.hasPrefix(".") || name == "i" || name == "files" || name.caseInsensitiveCompare("Trash") == .orderedSame
    }

    /// Moves along the registered folder whose directory or link is now at
    /// `url`, with its notes, their unsaved text, history, pins and settings.
    /// Nil when `url` is a new folder.
    func followFolder(to url: URL, under parent: Project, known: [FileIdentity: Project]) -> Project? {
        guard let id = FileIdentity(at: url), let project = known[id], !project.isRoot, !project.isTrash, !project.isExternal else { return nil }
        let isLink = project.linkURL != nil
        let target = url.deletingLastPathComponent().resolvingSymlinksInPath()
            .appendingPathComponent(url.lastPathComponent, isDirectory: !isLink)
        let old = project.listedURL
        // The old path still opens it after a rename of only the case.
        let isCaseChange = old.path != target.path && old.path.lowercased() == target.path.lowercased()
        guard isCaseChange || FileIdentity(at: old) != id else { return nil }
        if isLink { relocateLink(of: project, to: target) } else { relocateFolder(project, to: target) }
        project.parent = parent
        return project
    }

    /// The registered folders no longer on disk, without those inside another
    /// one. None while the library itself, or the folder a link opens, cannot
    /// be found: a drive that went away did not delete anything.
    func missingFolders() -> [Project] {
        guard let root = getDefault(), !Self.isGone(root.url) else { return [] }
        var missing: [Project] = []
        for folder in projects.sorted(by: { $0.listedURL.path < $1.listedURL.path }) where !folder.isRoot && !folder.isTrash && !folder.isExternal {
            guard FileIdentity(at: folder.listedURL) == nil, Self.isGone(folder.listedURL), !isBehindUnreachableLink(folder),
                !missing.contains(where: { folder.listedURL.path.hasPrefix($0.listedURL.path + "/") })
            else { continue }
            missing.append(folder)
        }
        return missing
    }

    /// The folders whose path now holds another folder. Its files brought no
    /// events of their own when it was moved there whole.
    func replacedFolders() -> [Project] {
        projects.filter { folder in
            guard let known = folder.fileID, !folder.isTrash, let id = FileIdentity(at: folder.listedURL) else { return false }
            return id != known
        }
    }

    /// Only after `registerFolders(near:)`, which knows a moved folder by it.
    func rememberFolderIDs() {
        for folder in projects { folder.fileID = FileIdentity(at: folder.listedURL) ?? folder.fileID }
    }

    /// Whether the library, or a linked folder on the way to `folder`, cannot
    /// be found now, which says nothing about the notes in it.
    func isUnreachable(_ folder: Project) -> Bool {
        guard let root = getDefault(), !Self.isGone(root.url) else { return true }
        return (folder.linkURL != nil && Self.isGone(folder.url)) || isBehindUnreachableLink(folder)
    }

    private func isBehindUnreachableLink(_ folder: Project) -> Bool {
        var above = folder.parent
        while let project = above {
            if project.linkURL != nil, Self.isGone(project.url) { return true }
            above = project.parent
        }
        return false
    }

    /// Every note in `folder` and the folders below it.
    func notes(inside folder: Project) -> [Note] {
        noteList.filter { $0.project == folder || $0.project.isDescendant(of: folder) }
    }

    /// Lists the notes of the folders never read, from their metadata as the
    /// launch does, and returns them.
    func loadUnreadFolders() -> [Note] {
        guard listsSubfolders else { return [] }
        let folders = projects.filter { !$0.isTrash && !$0.isExternal && loadedProjectInfo[$0.url.path] == nil }
        guard !folders.isEmpty else { return [] }
        var listed = Set(noteList.map(\.url.path))
        var arrived: [Note] = []
        for folder in folders {
            let contentModifiedAt = Self.contentModifiedAt(folder.url)
            let read = readDirectoryWithStatus(folder.url)
            for item in read.items {
                let url = Self.resolvingFolder(of: item.url)
                guard listed.insert(url.path).inserted else { continue }
                let note = Note(url: url, with: folder)
                note.modifiedLocalAt = item.modificationDate
                note.creationDate = item.creationDate
                note.isPinned = PinSync.isPinned(url)
                if note.isPinned { pinned += 1 }
                arrived.append(note)
            }
            loadedProjectInfo[folder.url.path] = LoadedProjectInfo(lastScan: Date(), contentModifiedAt: contentModifiedAt, hadError: read.hadError)
        }
        noteList += arrived
        return arrived
    }
}

extension Note {
    /// The file was renamed or moved outside MiaoYan: the note goes on at its
    /// new path, with the text not saved yet, its undo, pin, version history
    /// and backlinks. False when the file is still there, is gone, or is
    /// nowhere the library lists.
    @discardableResult
    func followMovedFile() -> Bool {
        guard let target = movedFileURL else { return false }
        return follow(to: target)
    }

    /// Where this note's file went, nil while it is still at `url`. Another
    /// listed note's file can have the name by now, when several were renamed
    /// at once; a file no note has is an editor saving over this one, with
    /// the old file kept beside it as a backup.
    private var movedFileURL: URL? {
        guard let fileID else { return nil }
        if !Storage.isGone(url) {
            guard let there = FileIdentity(at: url), there != fileID,
                sharedStorage.noteList.contains(where: { $0 !== self && $0.fileID == there })
            else { return nil }
        }
        guard let target = Storage.currentURL(of: fileID, movedFrom: url), target.path != url.path else { return nil }
        return target
    }

    /// Goes on at `target`, which holds this note's file. A note listed
    /// there already gives way, unless it is open or has text of its own to
    /// save.
    @discardableResult
    func follow(to target: URL) -> Bool {
        guard !isMovingWithFolder, sharedStorage.folder(listing: target, for: self) != nil else { return false }
        if let other = sharedStorage.getBy(url: target), other !== self, other.movedFileURL != nil {
            // Its own file was renamed too, perhaps to this note's name: it
            // goes first, with this one out of its way so that neither takes
            // the other's history and pin.
            let old = url
            overwrite(url: old.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).\(old.pathExtension)"))
            if !other.followMovedFile() { overwrite(url: old) }
        }
        if let other = sharedStorage.getBy(url: target), other !== self {
            guard !other.needsSave, EditTextView.note !== other else { return false }
            other.retireAfterRemoval()
            sharedStorage.removeBy(note: other)
        }
        overwrite(url: target)
        fileID = FileIdentity(at: target)
        // A file written anew under the new name has no pin of its own.
        if isPinned, !PinSync.attribute(of: target) {
            try? target.setExtendedAttribute(data: Data([1]), forName: AppIdentifier.pinKey)
        }
        sharedStorage.noteFollowedItsFile?(self)
        return true
    }
    /// Takes the name as the disk spells it after a rename that changed only
    /// its case: the old spelling still opens the file, so nothing is gone.
    func adoptCaseOnDisk() {
        // A new URL, since this one may remember the old name.
        guard let name = (try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.nameKey]))?.name,
            name != url.lastPathComponent, name.lowercased() == url.lastPathComponent.lowercased()
        else { return }
        overwrite(url: url.deletingLastPathComponent().appendingPathComponent(name))
        sharedStorage.noteFollowedItsFile?(self)
    }
}
