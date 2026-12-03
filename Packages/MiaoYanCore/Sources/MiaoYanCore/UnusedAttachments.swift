import Foundation

/// Clean Unused Attachments on the iPhone and iPad: the files in an `i/` or
/// `files/` folder that no note in the library links. Every directory is a
/// folder with its own `i/` and `files/`, links are read by
/// `AttachmentLinks` as the Mac reads them, notes in the library's `Trash`
/// keep their files by name, and anything that cannot be read cleans
/// nothing. The Mac's own scan is `Storage.findOrphanAttachments`, which
/// walks its registered folders the same way.
public enum UnusedAttachments {
    private static let attachmentFolderNames: Set<String> = ["i", "files"]
    private static let noteExtensions: Set<String> = ["md", "markdown", "txt"]

    /// What a scan found: the unused files, or why nothing may be cleaned.
    public enum Scan: Equatable, Sendable {
        case found([URL])
        /// A note or a folder could not be read: a note there could link
        /// any of the files.
        case unreadable
        /// A note iCloud keeps only online, or has not brought up to date;
        /// its download has started, so a later run can read it.
        case downloading
    }

    /// The files in the library at `root`'s `i/` and `files/` folders that
    /// no note links, or why nothing may be cleaned: a note or a folder that
    /// could not be read (a note there could link any of them), or a note
    /// still downloading. A file changed since `cutoff` is never offered, as
    /// one just inserted may not have its link saved yet. `read` gives a
    /// note's text (the iPhone reads through a file coordinator).
    public static func scan(
        in root: URL, changedBefore cutoff: Date,
        read: (URL) throws -> String = defaultRead
    ) -> Scan {
        guard let listing = try? walk(root) else { return .unreadable }
        // With no i/ or files/ anywhere there is nothing to clean, and no
        // note needs reading: one only in iCloud must not turn "nothing
        // unused" into a failure.
        guard !listing.attachmentFolders.isEmpty else { return .found([]) }
        guard listing.onlyInICloud == nil else { return .downloading }

        let library = root.path
        var referenced = Set<String>()
        // A note in the Trash resolves its links against the Trash, so its
        // files are kept by name: a restore puts it back beside them.
        var trashNames = Set<String>()
        // A note that cannot be read could link any file, so nothing is
        // cleaned; one kept in an attachment folder that cannot be read
        // (an attached .txt in another encoding) is taken for an attachment.
        let notes = listing.notes.map { ($0, $1, false) } + listing.attachmentNotes.map { ($0, $1, true) }
        for (note, inTrash, attached) in notes {
            guard let text = try? read(note) else {
                if attached { continue }
                return .unreadable
            }
            let directory = note.deletingLastPathComponent().path
            let paths = AttachmentLinks.paths(in: text, noteDirectory: directory, library: library)
            if inTrash {
                trashNames.formUnion(paths.map { ($0 as NSString).lastPathComponent })
                trashNames.formUnion(AttachmentLinks.links(in: text).map { ($0 as NSString).lastPathComponent })
            } else {
                referenced.formUnion(paths)
            }
        }
        // A note resolves against its folder as walked, an attachment folder
        // may have been reached another way (a symlink, /var against
        // /private/var), so both sides are compared resolved as well.
        let canonical = Set(referenced.map { ($0 as NSString).resolvingSymlinksInPath })

        var unused: [URL] = []
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .creationDateKey, .contentModificationDateKey]
        for folder in listing.attachmentFolders {
            guard
                let enumerator = FileManager.default.enumerator(
                    // A package (an .rtfd, a .pages) is one attachment: its
                    // inner files offered one by one broke the document.
                    at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants])
            else { continue }
            for case let file as URL in enumerator {
                let values = try? file.resourceValues(forKeys: Set(keys))
                if (values?.isDirectory == true && values?.isPackage != true) || file.lastPathComponent.hasSuffix(".icloud") { continue }
                // A note kept in an attachment folder is a note, read for its
                // links by the walk, never a file to clean.
                if noteExtensions.contains(file.pathExtension.lowercased()) { continue }
                let lastChange = [values?.creationDate, values?.contentModificationDate].compactMap { $0 }.max()
                guard let lastChange, lastChange < cutoff else { continue }
                let path = file.standardizedFileURL.path
                if referenced.contains(path) || referenced.contains(file.path)
                    || canonical.contains((path as NSString).resolvingSymlinksInPath)
                {
                    continue
                }
                if trashNames.contains(file.lastPathComponent) { continue }
                unused.append(file)
            }
        }
        return .found(unused)
    }

    /// A note's text as the Mac reads it: UTF-8, or the legacy readings
    /// `NoteText.decode` falls back to.
    public static func defaultRead(_ url: URL) throws -> String {
        guard let text = NoteText.decode(try Data(contentsOf: url)) else {
            throw CocoaError(.fileReadInapplicableStringEncoding)
        }
        return text
    }

    private struct Folder {
        let url: URL
        let inTrash: Bool
        let inAttachments: Bool
    }

    private struct Listing {
        var notes: [(url: URL, inTrash: Bool)] = []
        /// Notes kept inside an `i/` or `files/` folder.
        var attachmentNotes: [(url: URL, inTrash: Bool)] = []
        var attachmentFolders: [URL] = []
        /// A note iCloud keeps only online, or has not brought up to date.
        var onlyInICloud: URL?
    }

    /// Every note below `root` at any depth, the Trash's included, and every
    /// `i/` and `files/` folder outside the Trash. Hidden and package folders
    /// are not entered for notes; an attachment folder is, since a note kept
    /// there links files beside it. Each real directory is
    /// entered once, so a linked folder is read through its target and a
    /// link back up the tree ends. Throws when a folder cannot be listed or
    /// a link's target is gone, since the notes there would go uncounted.
    private static func walk(_ root: URL) throws -> Listing {
        var listing = Listing()
        var walked = Set<String>()
        var listedFolders = Set<String>()
        // `inAttachments`: below an `i/` or `files/` already listed, whose
        // scan covers every folder inside it.
        var pending = [Folder(url: root, inTrash: false, inAttachments: false)]
        // The Trash is walked first, as the Trash, so a link to it elsewhere
        // in the library finds it walked: reached through the link first,
        // its notes counted as live and its files lost their keep by name.
        let topLevel = try FileManager.default.contentsOfDirectory(atPath: root.path).map { root.appendingPathComponent($0) }
        for item in topLevel where item.lastPathComponent.caseInsensitiveCompare("Trash") == .orderedSame {
            if (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true { pending.append(Folder(url: item, inTrash: true, inAttachments: false)) }
        }
        let keys: [URLResourceKey] = [
            .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .ubiquitousItemDownloadingStatusKey,
        ]
        while let folder = pending.popLast() {
            let (directory, inTrash, inAttachments) = (folder.url, folder.inTrash, folder.inAttachments)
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
                    if (name as NSString).pathExtension == "icloud",
                        noteExtensions.contains((inner as NSString).pathExtension.lowercased())
                    {
                        try? FileManager.default.startDownloadingUbiquitousItem(at: item)
                        listing.onlyInICloud = listing.onlyInICloud ?? item
                    }
                    continue
                }
                var values = try item.resourceValues(forKeys: Set(keys))
                if values.isSymbolicLink == true {
                    let target = item.resolvingSymlinksInPath()
                    if target.path == item.path {
                        // A broken link to an image or other file is no folder,
                        // nor is any broken link among the attachments.
                        let ext = item.pathExtension.lowercased()
                        if inAttachments || (!ext.isEmpty && !noteExtensions.contains(ext)) { continue }
                        throw CocoaError(.fileReadNoSuchFile, userInfo: [NSFilePathErrorKey: item.path])
                    }
                    values = try target.resourceValues(forKeys: Set(keys))
                    // The scan of an attachment folder does not follow a
                    // linked folder, so the walk does not either: reached
                    // from here first, the folder's own `i/` went unlisted.
                    if inAttachments, values.isDirectory == true { continue }
                }
                if values.isDirectory == true {
                    guard values.isPackage != true else { continue }
                    if attachmentFolderNames.contains(name) {
                        if !inTrash, !inAttachments, listedFolders.insert(item.resolvingSymlinksInPath().path).inserted {
                            listing.attachmentFolders.append(item)
                        }
                        pending.append(Folder(url: item, inTrash: inTrash, inAttachments: true))
                    } else {
                        let isTrash = directory == root && name.caseInsensitiveCompare("Trash") == .orderedSame
                        pending.append(Folder(url: item, inTrash: inTrash || isTrash, inAttachments: inAttachments))
                    }
                } else if noteExtensions.contains(item.pathExtension.lowercased()) {
                    // A note iCloud has downloaded but not brought up to
                    // date may lack a link the Mac just added; nothing is
                    // cleaned until it is current.
                    if let status = values.ubiquitousItemDownloadingStatus, status != .current {
                        try? FileManager.default.startDownloadingUbiquitousItem(at: item)
                        listing.onlyInICloud = listing.onlyInICloud ?? item
                    }
                    if inAttachments {
                        listing.attachmentNotes.append((item, inTrash))
                    } else {
                        listing.notes.append((item, inTrash))
                    }
                }
            }
        }
        return listing
    }
}
