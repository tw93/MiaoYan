import AppKit
import Foundation
import MiaoYanCore

@MainActor
final class WikilinkIndex: ObservableObject {
    static let shared = WikilinkIndex()

    private var outlinks: [String: Set<String>] = [:]
    /// Keyed by the lowercased title linked to, as opening a link ignores case.
    private var inlinks: [String: Set<String>] = [:]
    /// Every indexed note's title, lowercased, so `[[C# Notes]]` is read as
    /// the note "C# Notes" when there is one, the way opening it reads it.
    private var titleKeys: Set<String> = []
    /// Each indexed title's files, keyed lowercased, so a link to a note in
    /// a folder storage has not listed yet can still be opened.
    private var titleURLs: [String: [URL]] = [:]

    private init() {}

    private var rebuildTask: Task<Void, Never>?

    /// Backlinks cover every note, not only the listed ones, and most bodies
    /// are not loaded, so those are read from disk off the main thread.
    /// Storage lists only the root's and first-level folders' notes until a
    /// deeper folder is opened, so the library roots are also walked on disk
    /// with the sidebar's folder rules. Saves keep the index current through
    /// updateNote afterwards.
    func rebuildFromAllNotes(in storage: Storage) {
        rebuildTask?.cancel()
        let notes = storage.noteList.filter { !$0.isTrash() && !$0.project.isExternal }
        let listed = notes.map { ListedNote(title: $0.title, url: $0.url, text: $0.isContentLoaded ? $0.content.string : nil) }
        let roots = storage.libraryNoteScanRoots()
        let trashPaths = Set(storage.getProjects().filter(\.isTrash).map { $0.url.resolvingSymlinksInPath().path })
        let extensions = storage.allowedExtensions
        rebuildTask = Task {
            let reader = Task.detached(priority: .utility) {
                Self.readEntries(listed: listed, roots: roots, trashPaths: trashPaths, allowedExtensions: extensions)
            }
            // A newer rebuild cancels this one; the walk stops with it.
            let entries = await withTaskCancellationHandler {
                await reader.value
            } onCancel: {
                reader.cancel()
            }
            guard !Task.isCancelled else { return }
            apply(entries)
        }
    }

    private struct ListedNote: Sendable {
        let title: String
        let url: URL
        let text: String?
    }

    /// Listed notes first (their loaded text wins), then every other note
    /// file under the roots (including symlinked folders), each with the links
    /// its text holds: the regex runs here, off the main thread, which only
    /// fills the two maps. Stops adding files from disk past `maxWalkedNotes`.
    nonisolated private static let maxWalkedNotes = 20_000

    nonisolated private static func readEntries(
        listed: [ListedNote], roots: [URL], trashPaths: Set<String>, allowedExtensions: [String]
    ) -> [Entry] {
        func links(_ text: String) -> Set<String> {
            rawTargets(in: text)
        }
        func read(_ url: URL) -> String {
            (try? Data(contentsOf: url)).flatMap(NoteText.decode) ?? ""
        }
        var entries: [Entry] = []
        var seen = Set<String>()
        for note in listed {
            seen.insert(note.url.resolvingSymlinksInPath().path)
            entries.append(Entry(title: note.title, url: note.url, links: links(note.text ?? read(note.url))))
        }
        let diskURLs = Storage.walkLibraryNoteURLs(
            roots: roots,
            trashPaths: trashPaths,
            allowedExtensions: allowedExtensions,
            initialSeen: seen,
            limit: maxWalkedNotes
        )
        for url in diskURLs {
            if Task.isCancelled { return entries }
            let title = url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: ":", with: "/")
            entries.append(Entry(title: title, url: url, links: links(read(url))))
        }
        return entries
    }

    /// Titles with their text, for callers that read bodies from disk.
    func rebuild(entries: [(title: String, text: String)]) {
        apply(entries.map { Entry(title: $0.title, url: nil, links: Self.rawTargets(in: $0.text)) })
    }

    private struct Entry: Sendable {
        let title: String
        let url: URL?
        let links: Set<String>
    }

    /// Entries hold each note's raw link targets; they are resolved once all
    /// titles are known.
    private func apply(_ entries: [Entry]) {
        outlinks.removeAll()
        inlinks.removeAll()
        titleKeys = Set(entries.map { $0.title.lowercased() })
        titleURLs = [:]
        for entry in entries {
            if let url = entry.url { titleURLs[entry.title.lowercased(), default: []].append(url) }
        }

        for entry in entries {
            let title = entry.title
            let links = resolve(entry.links)
            outlinks[title] = links

            for target in links {
                inlinks[target.lowercased(), default: []].insert(title)
            }
        }
    }

    func getBacklinks(for noteTitle: String) -> [String] {
        Array(inlinks[noteTitle.lowercased()] ?? []).sorted()
    }

    func getOutlinks(for noteTitle: String) -> [String] {
        Array(outlinks[noteTitle] ?? []).sorted()
    }

    var allIndexedTitles: [String] {
        Array(outlinks.keys)
    }

    /// Every indexed title, lowercased: listed notes and those in folders
    /// storage has not opened.
    var indexedTitleKeys: Set<String> { titleKeys }

    /// The listed notes titled `target`, exact case first. When none is
    /// listed, the indexed files with that title are registered first:
    /// storage lists a deeper folder only once it is opened, while `[[`
    /// completion and backlinks offer every note in the library, and a click
    /// on one of those answered that no note had the title.
    func notes(titled target: String, in storage: Storage) -> [Note] {
        func listed() -> [Note] {
            let candidates = storage.noteList.filter { !$0.isTrash() && !$0.project.isExternal }
            let exact = candidates.filter { $0.title == target }
            return exact.isEmpty ? candidates.filter { $0.title.caseInsensitiveCompare(target) == .orderedSame } : exact
        }
        let found = listed()
        guard found.isEmpty, let urls = titleURLs[target.lowercased()] else { return found }
        for url in urls { _ = storage.addLibraryNote(at: url) }
        return listed()
    }

    /// The left part of each `[[...]]` outside fenced and inline code, whole:
    /// the same links the editor makes clickable and a rename rewrites.
    nonisolated private static func rawTargets(in text: String) -> Set<String> {
        WikilinkEditing.linkedTitles(in: text) { _ in true }
    }

    private func resolve(_ raw: Set<String>) -> Set<String> {
        Set(
            raw.compactMap { target in
                let title = WikilinkEditing.resolveTarget(target) { titleKeys.contains($0.lowercased()) }.title
                return title.isEmpty ? nil : title
            })
    }

    func updateNote(title: String, content: String) {
        titleKeys.insert(title.lowercased())
        let links = resolve(Self.rawTargets(in: content))
        let newKeys = Set(links.map { $0.lowercased() })

        if let oldLinks = outlinks[title] {
            for oldTarget in oldLinks where !newKeys.contains(oldTarget.lowercased()) {
                inlinks[oldTarget.lowercased()]?.remove(title)
            }
        }

        outlinks[title] = links

        for target in links {
            inlinks[target.lowercased(), default: []].insert(title)
        }
    }

    /// Drops what the note links to. Links other notes still write to its
    /// title stay, so a note recreated under that title finds them again.
    func removeNote(title: String) {
        if let links = outlinks[title] {
            for target in links {
                inlinks[target.lowercased()]?.remove(title)
            }
        }
        outlinks.removeValue(forKey: title)
        titleKeys.remove(title.lowercased())
    }

    /// Moves the renamed note's own links from `old` to `new`. The notes that
    /// link to it move their links when the rewrite saves them (`updateNote`
    /// on save, `adoptRewrittenNotes` for the pass from disk); moving them
    /// here too claimed links in files the pass skipped, such as a note iCloud
    /// had not downloaded, which still say `[[old]]`.
    func renameNote(from old: String, to new: String) {
        guard old != new else { return }
        titleKeys.remove(old.lowercased())
        titleKeys.insert(new.lowercased())
        if let links = outlinks.removeValue(forKey: old) {
            for target in links {
                let targetKey = target.lowercased()
                inlinks[targetKey]?.remove(old)
                inlinks[targetKey, default: []].insert(new)
            }
            outlinks[new] = links
        }
    }
}

/// `[[Title|shown text]]` links to `Title` and reads `shown text`, as on
/// iPhone (MobileHtmlRenderer) and in Obsidian; without a bar both are the
/// title.
nonisolated func wikilinkParts(_ inner: String) -> (target: String, label: String) {
    let parts = inner.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
    let target = parts[0].trimmingCharacters(in: .whitespaces)
    let label = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : ""
    return (target, label.isEmpty ? target : label)
}

extension Storage {
    /// One rename `pendingWikilinkRewrite` is carrying out.
    struct PendingRename {
        let from: String
        let to: String
        let titleKeys: Set<String>
    }

    /// The note at `url` in a library folder storage has not listed yet,
    /// added with the folders down to it the way expanding them in the
    /// sidebar adds them. Nil for a file outside the library, in the Trash or
    /// in a folder the sidebar never lists.
    func addLibraryNote(at url: URL) -> Note? {
        if let note = getBy(url: url) { return note }
        guard FileManager.default.fileExists(atPath: url.path),
            let project = registeredFolder(atPath: url.deletingLastPathComponent().path),
            !project.isTrash, !project.isExternal
        else { return nil }
        let note = Note(url: url, with: project)
        note.load()
        note.loadModifiedLocalAt()
        add(note)
        return note
    }

    /// Rewrites `[[oldTitle]]` and `[[oldTitle|alias]]` across every loaded and
    /// unloaded note in this library when a note is renamed, preserving aliases,
    /// fenced and inline code, creation/modification dates and extended attributes.
    /// Returns false without rewriting when another listed note still owns
    /// `oldTitle`, so links to that sibling are not hijacked. Listed notes
    /// alone decide, as a link click opens only those: deciding again in the
    /// background pass rewrote the loaded notes and then left the rest.
    @MainActor
    @discardableResult
    func rewriteIncomingWikilinks(from oldTitle: String, to newTitle: String, excluding renamedURL: URL) -> Bool {
        let oldClean = oldTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let newClean = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !oldClean.isEmpty, !newClean.isEmpty, oldClean != newClean else { return false }

        let excludedPath = renamedURL.resolvingSymlinksInPath().path
        // The title first: resolving every listed note's links before
        // comparing titles cost a large library a noticeable pause.
        let siblingStillHasOldTitle = noteList.contains {
            $0.title.caseInsensitiveCompare(oldClean) == .orderedSame
                && !$0.isTrash() && !$0.project.isExternal
                && $0.url.resolvingSymlinksInPath().path != excludedPath
        }
        guard !siblingStillHasOldTitle else { return false }
        var handledPaths: Set<String> = [excludedPath]

        let activeEditors = Self.activeEditors()

        // Titles as they are now, so `[[C# Notes]]` stays with the note
        // "C# Notes" when "C" is renamed, including notes in folders storage
        // has not listed, which the index has read.
        let titleKeys = Set(noteList.map { $0.title.lowercased() }).union(AppEnvironment.current.wikilinkIndex.indexedTitleKeys)

        handledPaths.formUnion(
            rewriteLoadedNotes(
                from: oldClean, to: newClean, excluding: excludedPath, titleKeys: titleKeys, editors: activeEditors))
        // The renamed note's own links to itself (`[[Old#Setup]]`) follow it
        // too; left out, they pointed at a title no note had any more. One
        // not loaded is left to the pass from disk.
        if let renamed = getBy(url: renamedURL), !renamed.isTrash() {
            if renamed.isContentLoaded {
                if !renamed.loadFailed {
                    applyRenamedLinks(to: renamed, from: oldClean, to: newClean, titleKeys: titleKeys, editors: activeEditors)
                }
            } else {
                handledPaths.remove(excludedPath)
            }
        }

        // Notes not loaded are found and read from disk off the main thread: a
        // large library, or iCloud bringing a note down, held the rename there.
        let scan = unloadedWikilinkScan(excluding: handledPaths)
        let previous = pendingWikilinkRewrite
        wikilinkRewriteGeneration += 1
        let generation = wikilinkRewriteGeneration
        pendingWikilinkRenames.append(PendingRename(from: oldClean, to: newClean, titleKeys: titleKeys))
        pendingWikilinkRewrite = Task { [weak self] in
            if let previous {
                await previous.value
                // The rename before this one may have just brought a note
                // opened in between onto this rename's old title; the pass
                // below skips loaded notes, so they take this rename here,
                // unless a note has taken the old title since and the links
                // now mean it.
                if let self, !self.noteList.contains(where: { $0.title.lowercased() == oldClean.lowercased() }) {
                    self.rewriteLoadedNotes(
                        from: oldClean, to: newClean, excluding: excludedPath,
                        titleKeys: Set(self.noteList.map { $0.title.lowercased() }).union(AppEnvironment.current.wikilinkIndex.indexedTitleKeys),
                        editors: Self.activeEditors())
                }
            }
            let outcome = await Task.detached(priority: .userInitiated) {
                Storage.rewriteUnloadedWikilinks(scan, from: oldClean, to: newClean, titleKeys: titleKeys)
            }.value
            for (error, context) in outcome.errors {
                AppDelegate.trackError(error, context: context)
            }
            guard let self else { return }
            self.adoptRewrittenNotes(
                outcome.rewritten, from: oldClean, to: newClean, titleKeys: titleKeys, editors: Self.activeEditors())
            if self.wikilinkRewriteGeneration == generation {
                self.pendingWikilinkRewrite = nil
                self.pendingWikilinkRenames = []
            }
        }
        return true
    }

    /// Rewrites every loaded note but the renamed one and returns their paths.
    @MainActor
    @discardableResult
    private func rewriteLoadedNotes(
        from oldTitle: String, to newTitle: String, excluding excludedPath: String, titleKeys: Set<String>,
        editors: [EditTextView]
    ) -> Set<String> {
        var handled: Set<String> = []
        for note in noteList where note.isContentLoaded && !note.isTrash() && !note.project.isExternal {
            let resolved = note.url.resolvingSymlinksInPath().path
            guard resolved != excludedPath else { continue }
            handled.insert(resolved)
            guard !note.loadFailed else { continue }
            applyRenamedLinks(to: note, from: oldTitle, to: newTitle, titleKeys: titleKeys, editors: editors)
        }
        return handled
    }

    /// Brings notes the background pass rewrote on disk up to date in memory.
    /// One opened while the pass ran holds the file's text from before or
    /// after the write, plus anything typed since, so it takes the same edits
    /// on the text it holds now; putting the pass's text in its place lost
    /// that typing.
    @MainActor
    func adoptRewrittenNotes(
        _ rewritten: [(URL, String)], from oldTitle: String, to newTitle: String, titleKeys: Set<String>,
        editors: [EditTextView]
    ) {
        let index = AppEnvironment.current.wikilinkIndex
        for (url, text) in rewritten {
            guard let listed = getBy(url: url) else { continue }
            // The pass's own write is what the note now knows of its file, or
            // the save below would keep it as a version written elsewhere.
            // A save that came in after it has noted its own write already.
            let stamp = Note.stamp(at: url)
            if listed.isContentLoaded, let bytes = try? Data(contentsOf: url), bytes == Data(text.utf8) {
                listed.recordDiskState(of: bytes, stamp: stamp)
            }
            if listed.isContentLoaded, !listed.loadFailed {
                applyRenamedLinks(to: listed, from: oldTitle, to: newTitle, titleKeys: titleKeys, editors: editors)
            }
            listed.loadModifiedLocalAt()
            index.updateNote(title: listed.title, content: listed.isContentLoaded ? listed.content.string : text)
        }
    }

    /// The editors that can hold a note: the storyboard window's and the shell's.
    @MainActor
    static func activeEditors() -> [EditTextView] {
        var editors: [EditTextView] = []
        if let vcEditor = (NSApp.delegate as? AppDelegate)?.appContext.viewController?.editArea {
            editors.append(vcEditor)
        }
        if #available(macOS 14, *),
            let shell = (NSApp.delegate as? AppDelegate)?.shellWindowController as? ShellWindowController
        {
            editors.append(shell.model.editor.textView)
        }
        return editors
    }

    /// Rewrites one loaded note's links. A note open for editing is edited in
    /// place, so its undo history and caret stay; one shown read-only (preview,
    /// presentation) cannot take edits, so its text is rewritten, saved and
    /// shown again, as every open note was before.
    @MainActor
    func applyRenamedLinks(
        to note: Note, from oldTitle: String, to newTitle: String, titleKeys: Set<String>, editors: [EditTextView]
    ) {
        let exists: (String) -> Bool = { titleKeys.contains($0.lowercased()) }
        let owner = editors.first { $0.storageNote === note }
        if let owner, owner.isEditable(note: note), !owner.isPresentationModeActive, !owner.isMagicPPTModeActive,
            let ts = owner.textStorage
        {
            owner.applyLinkRenameEdits(
                WikilinkEditing.renamedTargetEdits(in: ts.string, from: oldTitle, to: newTitle, titleExists: exists))
            return
        }
        guard
            let rewritten = WikilinkEditing.rewriteRenamedTarget(
                in: note.content.string, from: oldTitle, to: newTitle, titleExists: exists)
        else { return }
        // A read-only mode keeps the note's buffer in the editor, and leaving
        // it saves that buffer: it takes the same edits, outside undo, so it
        // cannot write the old links back. Typing undo measured on the old
        // text goes with them.
        if let owner, let ts = owner.textStorage {
            let edits = WikilinkEditing.renamedTargetEdits(in: ts.string, from: oldTitle, to: newTitle, titleExists: exists)
            for edit in edits.reversed() where NSMaxRange(edit.range) <= ts.length {
                ts.replaceCharacters(in: edit.range, with: edit.replacement)
            }
        }
        note.content = NSMutableAttributedString(string: rewritten)
        note.undoManager.removeAllActions()
        note.save()
        // Refill only an editor showing this note now: in preview the buffer
        // keeps the last edited note while the selection moves on (#543), and
        // refilling the buffer's owner switched the window to a note nobody
        // had selected.
        let readOnly: (EditTextView) -> Bool = {
            $0.isPreviewModeActive || $0.isPresentationModeActive || $0.isMagicPPTModeActive
        }
        editors.first { readOnly($0) && EditTextView.note === note }?.fill(note: note, options: .forced)
    }

    /// Whether `disk` is `memory` with the links of the renames under way
    /// rewritten: the background pass's own write to a note opened since it
    /// began, which `adoptRewrittenNotes` brings in, not an outside edit.
    @MainActor
    func isPendingRenameWrite(of memory: String, disk: String) -> Bool {
        var text = memory
        for rename in pendingWikilinkRenames {
            let rewritten = WikilinkEditing.rewriteRenamedTarget(
                in: text, from: rename.from, to: rename.to, titleExists: { rename.titleKeys.contains($0.lowercased()) })
            guard let rewritten else { continue }
            if rewritten == disk { return true }
            text = rewritten
        }
        return false
    }

    /// Lets quitting wait for the link rewrite of a rename, at most `cap`
    /// seconds: before it moved off the main thread it always finished first,
    /// and a quit mid-pass left the notes not yet reached on the old title.
    @MainActor
    func deferUntilLinkRewriteFinishes(cap: TimeInterval = 10, _ done: @escaping @MainActor () -> Void) -> Bool {
        guard let task = pendingWikilinkRewrite else { return false }
        var fired = false
        let finish = {
            guard !fired else { return }
            fired = true
            done()
        }
        Task { @MainActor in
            await task.value
            finish()
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(cap * 1_000_000_000))
            finish()
        }
        return true
    }

    /// What the background pass walks, gathered on the main actor.
    struct UnloadedWikilinkScan: Sendable {
        let listedURLs: [URL]
        let roots: [URL]
        let trashPaths: Set<String>
        let extensions: [String]
        let seen: Set<String>
    }

    struct UnloadedWikilinkOutcome: Sendable {
        var rewritten: [(URL, String)] = []
        var errors: [(any Error, String)] = []
    }

    @MainActor
    func libraryNoteScanRoots() -> [URL] {
        guard !UserDefaultsManagement.isSingleMode else { return [] }
        let roots = getRootProjects().filter { !$0.isTrash }.map(\.url)
        let rootPrefixes = roots.map {
            let p = $0.resolvingSymlinksInPath().path
            return p.hasSuffix("/") ? p : p + "/"
        }
        let extraDirs = getProjects()
            .filter { !$0.isTrash && !$0.isExternal }
            .map(\.url)
            .filter { dir in
                let resolved = dir.resolvingSymlinksInPath().path
                let slash = resolved.hasSuffix("/") ? resolved : resolved + "/"
                return !rootPrefixes.contains { slash.hasPrefix($0) }
            }
        return roots + extraDirs
    }

    @MainActor
    private func unloadedWikilinkScan(excluding initialSeen: Set<String>) -> UnloadedWikilinkScan {
        let listed = noteList.filter { !$0.isTrash() && !$0.project.isExternal && !$0.isContentLoaded }.map(\.url)
        return UnloadedWikilinkScan(
            listedURLs: listed,
            roots: libraryNoteScanRoots(),
            trashPaths: Set(getProjects().filter(\.isTrash).map { $0.url.resolvingSymlinksInPath().path }),
            extensions: allowedExtensions,
            seen: initialSeen)
    }

    nonisolated static func rewriteUnloadedWikilinks(
        _ scan: UnloadedWikilinkScan, from oldTitle: String, to newTitle: String, titleKeys: Set<String> = [],
        cloudStatus: (URL) -> URLUbiquitousItemDownloadingStatus? = { Storage.cloudStatus($0) }
    ) -> UnloadedWikilinkOutcome {
        var outcome = UnloadedWikilinkOutcome()
        let exists: (String) -> Bool = { titleKeys.contains($0.lowercased()) }
        for url in unloadedWikilinkCandidates(scan) {
            // A copy iCloud has not brought up to date is skipped like one never
            // downloaded: rewriting it wrote the old text over an edit made on
            // another device, which then sat in a conflict version nobody reads.
            if let status = cloudStatus(url), status != .current {
                continue
            }
            // Fast pre-check before acquiring a file-coordinator write lock:
            // nearly every note in the library has no link to `oldTitle`.
            guard let probeData = try? Data(contentsOf: url, options: .mappedIfSafe),
                let probeText = String(data: probeData, encoding: .utf8),
                WikilinkEditing.rewriteRenamedTarget(in: probeText, from: oldTitle, to: newTitle, titleExists: exists) != nil
            else { continue }

            // Re-read and swap under one coordinated write, which keeps other
            // coordinated writers (iCloud) out. MiaoYan's own saves are not
            // coordinated: one landing in between is backed up by the watcher
            // as a conflict rather than merged.
            var coordinatorError: NSError?
            NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &coordinatorError) { dst in
                let real = dst.resolvingSymlinksInPath()
                guard let attrs = try? FileManager.default.attributesOfItem(atPath: real.path),
                    let data = try? Data(contentsOf: dst),
                    let text = String(data: data, encoding: .utf8),
                    let rewritten = WikilinkEditing.rewriteRenamedTarget(in: text, from: oldTitle, to: newTitle, titleExists: exists)
                else { return }
                do {
                    let wrapper = FileWrapper(regularFileWithContents: Data(rewritten.utf8))
                    try Note.writeReplacingExistingFile(wrapper, at: dst, originalContentsURL: dst)
                    try? FileManager.default.setAttributes(Note.restorableAttributes(attrs), ofItemAtPath: real.path)
                    outcome.rewritten.append((url, rewritten))
                } catch {
                    outcome.errors.append((error, "Storage.rewriteIncomingWikilinks"))
                }
            }
            if let coordinatorError {
                outcome.errors.append((coordinatorError, "Storage.rewriteIncomingWikilinks.coordinate"))
            }
        }
        return outcome
    }

    /// Whether `url` lies inside an `i/` or `files/` folder, where what
    /// Clean Unused Attachments finds is an attachment: a broken link or a
    /// note that does not decode there no longer fails the whole scan.
    nonisolated static func isInAttachmentFolder(_ url: URL) -> Bool {
        url.deletingLastPathComponent().pathComponents.contains { $0 == "i" || $0 == "files" }
    }

    /// Nil for a file outside iCloud, which is always up to date.
    nonisolated static func cloudStatus(_ url: URL) -> URLUbiquitousItemDownloadingStatus? {
        (try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]))?.ubiquitousItemDownloadingStatus
    }

    nonisolated private static func unloadedWikilinkCandidates(_ scan: UnloadedWikilinkScan) -> [URL] {
        var candidateURLs: [URL] = []
        var seenPaths = scan.seen
        for url in scan.listedURLs where seenPaths.insert(url.resolvingSymlinksInPath().path).inserted {
            candidateURLs.append(url)
        }
        candidateURLs.append(
            contentsOf: walkLibraryNoteURLs(
                roots: scan.roots,
                trashPaths: scan.trashPaths,
                allowedExtensions: scan.extensions,
                initialSeen: seenPaths
            ))
        return candidateURLs
    }

    /// Symlink-aware, cycle-safe directory walk shared by `WikilinkIndex` and
    /// `rewriteUnloadedWikilinks` so backlinks and link rewrites see the exact
    /// same notes, including notes inside linked folders.
    nonisolated static func walkLibraryNoteURLs(
        roots: [URL],
        trashPaths: Set<String>,
        allowedExtensions: [String],
        initialSeen: Set<String> = [],
        limit: Int = .max
    ) -> [URL] {
        let skipFolders: Set<String> = [".cache", "i", ".Trash", "Trash", "files"]
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey]
        var found: [URL] = []
        var seenPaths = initialSeen
        var walkedDirs: Set<String> = []
        var pending = Array(roots.reversed())

        while let directory = pending.popLast() {
            if Task.isCancelled || found.count >= limit { return found }
            let resolvedDir = directory.resolvingSymlinksInPath().path
            guard !trashPaths.contains(resolvedDir), walkedDirs.insert(resolvedDir).inserted else { continue }
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { continue }
            for name in names where !name.hasPrefix(".") {
                if Task.isCancelled || found.count >= limit { return found }
                let item = directory.appendingPathComponent(name)
                guard var values = try? item.resourceValues(forKeys: keys) else { continue }
                if values.isSymbolicLink == true {
                    let target = item.resolvingSymlinksInPath()
                    guard target.path != item.path,
                        let targetValues = try? target.resourceValues(forKeys: keys)
                    else { continue }
                    values = targetValues
                }
                if values.isDirectory == true {
                    if values.isPackage != true,
                        !skipFolders.contains(name),
                        !trashPaths.contains(item.resolvingSymlinksInPath().path),
                        !Self.isHiddenAssetsFolder(item, allowedExtensions: allowedExtensions)
                    {
                        pending.append(item)
                    }
                } else if allowedExtensions.contains(item.pathExtension.lowercased()) {
                    let resolved = item.resolvingSymlinksInPath().path
                    if seenPaths.insert(resolved).inserted {
                        found.append(item)
                    }
                }
            }
        }
        return found
    }
}

extension EditTextView {
    /// Replaces renamed link targets in the open note as one undoable step,
    /// keeping the caret on the same text; the editor's own text-change path
    /// then saves the note.
    func applyLinkRenameEdits(_ edits: [WikilinkEditing.RenameEdit]) {
        guard !edits.isEmpty, let ts = textStorage else { return }
        let selection = selectedRange()
        var caret = selection.location
        breakUndoCoalescing()
        undoManager?.beginUndoGrouping()
        var appliedAny = false
        for edit in edits.reversed() where NSMaxRange(edit.range) <= ts.length {
            guard shouldChangeText(in: edit.range, replacementString: edit.replacement) else { continue }
            ts.replaceCharacters(in: edit.range, with: edit.replacement)
            didChangeText()
            appliedAny = true
            let newLen = (edit.replacement as NSString).length
            if NSMaxRange(edit.range) <= caret {
                caret += newLen - edit.range.length
            } else if edit.range.location < caret {
                caret = edit.range.location + newLen
            }
        }
        undoManager?.endUndoGrouping()
        guard appliedAny else { return }
        setSelectedRange(NSRange(location: min(max(caret, 0), ts.length), length: 0))
        fillHighlightLinks()
    }
}
