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
            let folder = getProjects().first(where: { $0.url.path == path }) ?? registeredFolder(atPath: path),
            !Self.shouldHideRemovedTrashItem(at: url, in: folder)
        else { return nil }
        return folder
    }
}

extension Note {
    /// The file was renamed or moved outside MiaoYan: the note goes on at its
    /// new path, with the text not saved yet, its undo, pin, version history
    /// and backlinks. False when the file is still there, is gone, or is
    /// nowhere the library lists.
    @discardableResult
    func followMovedFile() -> Bool {
        guard let fileID, Storage.isGone(url), let target = Storage.currentURL(of: fileID, movedFrom: url) else { return false }
        return follow(to: target)
    }

    /// Goes on at `target`, which holds this note's file. A note listed
    /// there already gives way, unless it is open or has text of its own to
    /// save.
    @discardableResult
    func follow(to target: URL) -> Bool {
        guard !isMovingWithFolder, sharedStorage.folder(listing: target, for: self) != nil else { return false }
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
