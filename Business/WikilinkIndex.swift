import AppKit
import Foundation
import MiaoYanCore

@MainActor
final class WikilinkIndex: ObservableObject {
    static let shared = WikilinkIndex()

    private struct IndexedSource {
        var title: String
        var url: URL?
        var rawLinks: Set<String>
        var resolvedLinks: Set<String>
    }

    private var sources: [String: IndexedSource] = [:]
    /// Keyed by the lowercased title linked to, as opening a link ignores case.
    private var inlinks: [String: Set<String>] = [:]
    /// Every indexed note's title, lowercased, so `[[C# Notes]]` is read as
    /// the note "C# Notes" when there is one, the way opening it reads it.
    private var titleKeys: Set<String> = []
    /// Each indexed title's files, keyed lowercased, so a link to a note in
    /// a folder storage has not listed yet can still be opened.
    private var titleURLs: [String: [URL]] = [:]
    /// Set by a removal, a move or a new title instead of rebuilding at once:
    /// deleting, moving or importing many notes rebuilt every note's links once per note, which on
    /// a large library held the main thread for seconds. The next read builds.
    private var derivedStale = false

    private func ensureDerivedIndexes() {
        if derivedStale { rebuildDerivedIndexes() }
    }

    private init() {}

    private var rebuildTask: Task<Void, Never>?

    func waitForRebuild() async {
        await rebuildTask?.value
    }

    private static func sourceKey(title: String, url: URL?) -> String {
        if let url {
            return "u:" + url.resolvingSymlinksInPath().path
        }
        return "t:" + title
    }

    /// Whole rebuilds so far, for tests: one per read after a batch of
    /// arrivals, not one per note.
    private(set) var derivedRebuilds = 0

    private func rebuildDerivedIndexes() {
        derivedStale = false
        derivedRebuilds += 1
        inlinks.removeAll()
        titleKeys.removeAll()
        titleURLs.removeAll()
        for source in sources.values where !source.title.isEmpty {
            let key = source.title.lowercased()
            titleKeys.insert(key)
            if let url = source.url {
                titleURLs[key, default: []].append(url)
            }
        }
        for key in sources.keys {
            guard var source = sources[key], !source.title.isEmpty else { continue }
            let links = resolve(source.rawLinks)
            source.resolvedLinks = links
            sources[key] = source
            for target in links {
                inlinks[target.lowercased(), default: []].insert(source.title)
            }
        }
    }

    /// Backlinks cover every note, not only the listed ones, and most bodies
    /// are not loaded, so those are read from disk off the main thread.
    /// The library roots are also walked on disk to find folders added since
    /// the library was loaded. Saves keep the index current through
    /// updateNote afterwards.
    func rebuildFromAllNotes(in storage: Storage, isOnlineOnly: @escaping @Sendable (URL) -> Bool = { NoteText.isOnlineOnly($0) }) {
        rebuildTask?.cancel()
        let notes = storage.noteList.filter { !$0.isTrash() && !$0.project.isExternal }
        let listed = notes.map { ListedNote(title: $0.title, url: $0.url, text: $0.isContentLoaded ? $0.content.string : nil) }
        let roots = storage.libraryNoteScanRoots()
        let trashPaths = Set(storage.getProjects().filter(\.isTrash).map { $0.url.resolvingSymlinksInPath().path })
        let extensions = storage.allowedExtensions
        let before = sources
        rebuildTask = Task {
            let reader = Task.detached(priority: .utility) {
                Self.readEntries(
                    listed: listed, roots: roots, trashPaths: trashPaths, allowedExtensions: extensions, isOnlineOnly: isOnlineOnly)
            }
            // A newer rebuild cancels this one; the walk stops with it.
            let entries = await withTaskCancellationHandler {
                await reader.value
            } onCancel: {
                reader.cancel()
            }
            guard !Task.isCancelled else { return }
            apply(entries, startedFrom: before)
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
        listed: [ListedNote], roots: [URL], trashPaths: Set<String>, allowedExtensions: [String], isOnlineOnly: (URL) -> Bool
    ) -> [Entry] {
        func links(_ text: String) -> Set<String> {
            rawTargets(in: text)
        }
        // A note only online keeps its title and no links: reading it here
        // downloaded an evicted library at every launch.
        func read(_ url: URL) -> String {
            NoteText.readDownloaded(url, isOnlineOnly: isOnlineOnly) ?? ""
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
    /// titles are known. A note that arrived, changed or left since the walk
    /// began (`before`) keeps what that wrote: the walk may have passed it.
    private func apply(_ entries: [Entry], startedFrom before: [String: IndexedSource]? = nil) {
        let current = sources
        sources.removeAll()
        for entry in entries where !entry.title.isEmpty {
            let key = Self.sourceKey(title: entry.title, url: entry.url)
            sources[key] = IndexedSource(title: entry.title, url: entry.url, rawLinks: entry.links, resolvedLinks: [])
        }
        if let before {
            for key in Set(before.keys).union(current.keys) {
                let (old, new) = (before[key], current[key])
                // Reported but not read yet: it has no links of its own to keep.
                if unreadArrivals[key] != nil, sources[key] != nil { continue }
                if old?.title != new?.title || old?.rawLinks != new?.rawLinks { sources[key] = new }
            }
        }
        rebuildDerivedIndexes()
    }

    struct BacklinkItem: Equatable, Sendable {
        let sourceTitle: String
        let sourceURL: URL?
        let line: Int?
        let snippet: String?
    }

    func getBacklinks(for noteTitle: String) -> [String] {
        ensureDerivedIndexes()
        return Array(inlinks[noteTitle.lowercased()] ?? []).sorted()
    }

    /// Backlinks for `note` enriched with their first matching line number and
    /// clean context snippet so Note Info can show where the link lives and jump
    /// directly to that line.
    func getBacklinkItems(for note: Note, in storage: Storage) -> [BacklinkItem] {
        ensureDerivedIndexes()
        let rootPath = storage.getMainProject().url.resolvingSymlinksInPath().path
        let noteFolder = Self.relativeFolderPath(of: note.url, rootPath: rootPath)
        let targetKey = note.title.lowercased()
        let exists: (String) -> Bool = { [titleKeys] in titleKeys.contains($0.lowercased()) }

        var byKey: [String: BacklinkItem] = [:]
        for source in sources.values where !source.title.isEmpty {
            let matchesTarget = source.resolvedLinks.contains { $0.lowercased() == targetKey }
            guard matchesTarget else { continue }
            if let sourceURL = source.url, sourceURL.resolvingSymlinksInPath().path == note.url.resolvingSymlinksInPath().path {
                continue
            }
            let text: String? = {
                if let url = source.url, let listed = storage.getBy(url: url), listed.isContentLoaded {
                    return listed.content.string
                }
                if let url = source.url {
                    return NoteText.readDownloaded(url)
                }
                return nil
            }()
            let firstCtx = text.flatMap {
                WikilinkEditing.backlinkSnippets(in: $0, targeting: note.title, folderPath: noteFolder, titleExists: exists).first
            }
            let dedupeKey = source.url?.resolvingSymlinksInPath().path ?? source.title
            byKey[dedupeKey] = BacklinkItem(
                sourceTitle: source.title,
                sourceURL: source.url,
                line: firstCtx?.line,
                snippet: firstCtx?.snippet
            )
        }
        return byKey.values.sorted {
            $0.sourceTitle.localizedStandardCompare($1.sourceTitle) == .orderedAscending
        }
    }

    /// Finds notes mentioning `note.title` in prose without an explicit `[[...]]`
    /// wikilink, capped for fast interactive popover rendering.
    func getUnlinkedMentions(for note: Note, in storage: Storage, limit: Int = 8) -> [BacklinkItem] {
        guard note.title.trimmingCharacters(in: .whitespacesAndNewlines).count >= 2 else { return [] }
        let linkedTitles = Set(getBacklinks(for: note.title).map { $0.lowercased() })
        let targetPath = note.url.resolvingSymlinksInPath().path
        var results: [BacklinkItem] = []

        for candidate in storage.noteList where !candidate.isTrash() && !candidate.project.isExternal {
            if results.count >= limit { break }
            let path = candidate.url.resolvingSymlinksInPath().path
            guard path != targetPath, !linkedTitles.contains(candidate.title.lowercased()) else { continue }
            let text: String? =
                candidate.isContentLoaded ? candidate.content.string : NoteText.readDownloaded(candidate.url)
            guard let text,
                let mention = WikilinkEditing.unlinkedMentions(in: text, of: note.title, limit: 1).first
            else { continue }
            results.append(
                BacklinkItem(
                    sourceTitle: candidate.title,
                    sourceURL: candidate.url,
                    line: mention.line,
                    snippet: mention.snippet
                ))
        }
        return results
    }

    private static func relativeFolderPath(of fileURL: URL, rootPath: String) -> String {
        let dir = fileURL.deletingLastPathComponent().resolvingSymlinksInPath().path
        if dir == rootPath { return "" }
        if dir.hasPrefix(rootPath + "/") {
            return String(dir.dropFirst(rootPath.count + 1))
        }
        return fileURL.deletingLastPathComponent().lastPathComponent
    }

    func getOutlinks(for noteTitle: String) -> [String] {
        ensureDerivedIndexes()
        var combined = Set<String>()
        for source in sources.values where source.title == noteTitle {
            combined.formUnion(source.resolvedLinks)
        }
        return Array(combined).sorted()
    }

    var allIndexedTitles: [String] {
        Array(Set(sources.values.map(\.title)).filter { !$0.isEmpty })
    }

    /// Every indexed file with its title, listed by storage or not.
    var indexedFiles: [(title: String, url: URL)] {
        sources.values.compactMap { source in source.url.map { (source.title, $0) } }
    }

    /// Every indexed title, lowercased: listed notes and those in folders
    /// storage has not opened.
    var indexedTitleKeys: Set<String> {
        ensureDerivedIndexes()
        return titleKeys
    }

    /// Whether any indexed file outside `excludedResolvedPath` (and outside
    /// Trash) still exists on disk with `target` as its title, including notes
    /// in unexpanded subfolders that `storage.noteList` has not loaded yet.
    func hasOtherIndexedNote(titled target: String, excludingResolvedPath excludedPath: String, trashPaths: Set<String>) -> Bool {
        ensureDerivedIndexes()
        guard let urls = titleURLs[target.lowercased()] else { return false }
        for url in urls {
            let resolved = url.resolvingSymlinksInPath().path
            guard resolved != excludedPath else { continue }
            let inTrash = trashPaths.contains { resolved == $0 || resolved.hasPrefix($0 + "/") }
            if !inTrash, FileManager.default.fileExists(atPath: url.path) {
                return true
            }
        }
        return false
    }

    /// The listed notes matching `target` (supporting both `"Title"` and
    /// path-qualified `"Folder/Title"` disambiguation), exact case first.
    /// When none is listed, indexed files with that title are registered first.
    func notes(titled target: String, in storage: Storage) -> [Note] {
        ensureDerivedIndexes()
        let exists: (String) -> Bool = { [titleKeys] in titleKeys.contains($0.lowercased()) }
        let split = WikilinkEditing.splitPathTarget(target, titleExists: exists)
        let leafTitle = split.title
        let wantedFolder = split.folderPath?.lowercased()
        let rootPath = storage.getMainProject().url.resolvingSymlinksInPath().path

        func matchesFolder(_ note: Note) -> Bool {
            guard let wantedFolder, !wantedFolder.isEmpty else { return true }
            let rel = Self.relativeFolderPath(of: note.url, rootPath: rootPath).lowercased()
            return rel == wantedFolder || rel.hasSuffix("/" + wantedFolder)
        }

        func listed(matching title: String) -> [Note] {
            let candidates = storage.noteList.filter { !$0.isTrash() && !$0.project.isExternal && matchesFolder($0) }
            let exact = candidates.filter { $0.title == title }
            return exact.isEmpty ? candidates.filter { $0.title.caseInsensitiveCompare(title) == .orderedSame } : exact
        }

        var found = listed(matching: leafTitle)
        if found.isEmpty, let urls = titleURLs[leafTitle.lowercased()] {
            for url in urls { _ = storage.addLibraryNote(at: url) }
            found = listed(matching: leafTitle)
        }
        return found
    }

    /// The left part of each `[[...]]` outside fenced and inline code, whole:
    /// the same links the editor makes clickable and a rename rewrites.
    nonisolated private static func rawTargets(in text: String) -> Set<String> {
        WikilinkEditing.linkedTitles(in: text) { _ in true }
    }

    private func resolve(_ raw: Set<String>) -> Set<String> {
        let exists: (String) -> Bool = { [titleKeys] in titleKeys.contains($0.lowercased()) }
        return Set(
            raw.compactMap { target in
                let resolved = WikilinkEditing.resolveTarget(target, titleExists: exists).title
                let leaf = WikilinkEditing.splitPathTarget(resolved, titleExists: exists).title
                return leaf.isEmpty ? nil : leaf
            })
    }

    func updateNote(title: String, content: String, url: URL? = nil) {
        guard !title.isEmpty else { return }
        if url != nil {
            sources.removeValue(forKey: Self.sourceKey(title: title, url: nil))
        }
        let key = Self.sourceKey(title: title, url: url)
        let raw = Self.rawTargets(in: content)
        unreadArrivals.removeValue(forKey: key)
        // A new title can change what other notes' links mean, so everything
        // is resolved again, once, when the index is next read.
        guard !derivedStale, titleKeys.contains(title.lowercased()) else {
            sources[key] = IndexedSource(title: title, url: url, rawLinks: raw, resolvedLinks: [])
            derivedStale = true
            return
        }
        if let url {
            let existing = titleURLs[title.lowercased()] ?? []
            let resolvedPath = url.resolvingSymlinksInPath().path
            if !existing.contains(where: { $0.resolvingSymlinksInPath().path == resolvedPath }) {
                titleURLs[title.lowercased(), default: []].append(url)
            }
        }
        let links = resolve(raw)
        sources[key] = IndexedSource(title: title, url: url, rawLinks: raw, resolvedLinks: links)
        rebuildInlinksForTitle(title)
    }

    /// A change on disk whose links are to be read; one that lands while the
    /// last is being read has another number, so the file is read again.
    private struct Arrival: Equatable {
        let number: Int
        var url: URL
    }

    /// Notes indexed by title whose links are still to be read, by key.
    private var unreadArrivals: [String: Arrival] = [:]
    private var lastArrival = 0
    private var arrivalsTask: Task<Void, Never>?

    /// Indexes a note file that appeared or changed on disk without opening it:
    /// its title at once, its links read off the main thread with the others of its
    /// batch. A note opened, saved or removed meanwhile keeps what that wrote.
    func noteArrived(title: String, url: URL) {
        guard !title.isEmpty else { return }
        let key = Self.sourceKey(title: title, url: url)
        sources[key] = IndexedSource(title: title, url: url, rawLinks: sources[key]?.rawLinks ?? [], resolvedLinks: [])
        derivedStale = true
        lastArrival += 1
        unreadArrivals[key] = Arrival(number: lastArrival, url: url)
        guard arrivalsTask == nil else { return }
        arrivalsTask = Task {
            while !unreadArrivals.isEmpty {
                let batch = unreadArrivals
                let read = await Task.detached(priority: .utility) {
                    batch.mapValues { NoteText.readDownloaded($0.url).map { Self.rawTargets(in: $0) } }
                }.value
                for (key, links) in read where unreadArrivals[key] == batch[key] {
                    unreadArrivals.removeValue(forKey: key)
                    // One that iCloud took offline keeps the links it was read with.
                    if let links { sources[key]?.rawLinks = links }
                }
                derivedStale = true
            }
            arrivalsTask = nil
        }
    }

    func waitForArrivals() async {
        await arrivalsTask?.value
    }

    private func rebuildInlinksForTitle(_ sourceTitle: String) {
        for targetKey in Array(inlinks.keys) {
            inlinks[targetKey]?.remove(sourceTitle)
            if inlinks[targetKey]?.isEmpty == true {
                inlinks.removeValue(forKey: targetKey)
            }
        }
        for source in sources.values where source.title == sourceTitle {
            for target in source.resolvedLinks {
                inlinks[target.lowercased(), default: []].insert(sourceTitle)
            }
        }
    }

    /// Drops what the note links to. Links other notes still write to its
    /// title stay, so a note recreated under that title finds them again.
    func removeNote(title: String, url: URL? = nil) {
        guard !title.isEmpty else { return }
        if let url {
            // Its key is its resolved path; the scan resolving every indexed
            // note is only for a source stored under another spelling.
            if sources.removeValue(forKey: Self.sourceKey(title: title, url: url)) == nil {
                let resolvedPath = url.resolvingSymlinksInPath().path
                for (key, source) in sources where source.url?.resolvingSymlinksInPath().path == resolvedPath {
                    sources.removeValue(forKey: key)
                }
            }
        } else {
            for (key, source) in sources where source.title == title {
                sources.removeValue(forKey: key)
            }
        }
        derivedStale = true
    }

    /// Moves the renamed note's own links from `old` to `new`. The notes that
    /// link to it move their links when the rewrite saves them (`updateNote`
    /// on save, `adoptRewrittenNotes` for the pass from disk); moving them
    /// here too claimed links in files the pass skipped, such as a note iCloud
    /// had not downloaded, which still say `[[old]]`.
    func renameNote(from old: String, to new: String, url: URL? = nil) {
        guard old != new, !new.isEmpty else { return }
        if let url {
            let newPath = url.resolvingSymlinksInPath().path
            var movedSource: IndexedSource?
            for (key, source) in sources {
                if source.url?.resolvingSymlinksInPath().path == newPath || (source.title == old && source.url == nil) {
                    movedSource = source
                    sources.removeValue(forKey: key)
                    break
                }
            }
            if movedSource == nil {
                for (key, source) in sources where source.title == old {
                    movedSource = source
                    sources.removeValue(forKey: key)
                    break
                }
            }
            if var source = movedSource {
                source.title = new
                source.url = url
                sources[Self.sourceKey(title: new, url: url)] = source
            } else {
                sources[Self.sourceKey(title: new, url: url)] = IndexedSource(title: new, url: url, rawLinks: [], resolvedLinks: [])
            }
        } else {
            var updated: [(String, IndexedSource)] = []
            for (key, var source) in sources where source.title == old {
                sources.removeValue(forKey: key)
                source.title = new
                updated.append((Self.sourceKey(title: new, url: source.url), source))
            }
            if updated.isEmpty {
                sources[Self.sourceKey(title: new, url: nil)] = IndexedSource(title: new, url: nil, rawLinks: [], resolvedLinks: [])
            } else {
                for (newKey, source) in updated {
                    sources[newKey] = source
                }
            }
        }
        rebuildDerivedIndexes()
    }

    private struct RelocatedEntry {
        let oldKey: String
        let newKey: String
        let source: IndexedSource
    }

    /// An arrival renamed or moved before its links were read is read at its
    /// new place.
    private func arrivalMoved(from oldKey: String, to newKey: String, at url: URL) {
        guard var arrival = unreadArrivals.removeValue(forKey: oldKey) else { return }
        arrival.url = url
        unreadArrivals[newKey] = arrival
    }

    /// Updates indexed file URLs after a note or folder move/rename so links
    /// into unexpanded subfolders keep opening at their new path.
    func relocate(from oldURL: URL, to newURL: URL, newTitle: String? = nil) {
        let oldPath = oldURL.resolvingSymlinksInPath().path
        let newPath = newURL.resolvingSymlinksInPath().path
        guard oldPath != newPath || newTitle != nil else { return }
        // A note's own entry is found by its key; only a folder's move needs
        // the scan for every entry below it.
        let exactKey = Self.sourceKey(title: "", url: oldURL)
        if var source = sources[exactKey], source.url != nil {
            source.url = newURL
            if let newTitle, !newTitle.isEmpty { source.title = newTitle }
            sources.removeValue(forKey: exactKey)
            let newKey = Self.sourceKey(title: source.title, url: newURL)
            sources[newKey] = source
            arrivalMoved(from: exactKey, to: newKey, at: newURL)
            derivedStale = true
            return
        }
        var updates: [RelocatedEntry] = []
        for (key, var source) in sources {
            guard let srcURL = source.url else { continue }
            let srcPath = srcURL.resolvingSymlinksInPath().path
            if srcPath == oldPath {
                source.url = newURL
                if let newTitle, !newTitle.isEmpty {
                    source.title = newTitle
                }
                updates.append(
                    RelocatedEntry(oldKey: key, newKey: Self.sourceKey(title: source.title, url: newURL), source: source))
            } else if srcPath.hasPrefix(oldPath + "/") {
                let relocated = URL(fileURLWithPath: newPath + srcPath.dropFirst(oldPath.count))
                source.url = relocated
                updates.append(
                    RelocatedEntry(oldKey: key, newKey: Self.sourceKey(title: source.title, url: relocated), source: source))
            }
        }
        guard !updates.isEmpty else { return }
        for item in updates {
            sources.removeValue(forKey: item.oldKey)
        }
        for item in updates {
            sources[item.newKey] = item.source
            if let url = item.source.url { arrivalMoved(from: item.oldKey, to: item.newKey, at: url) }
        }
        derivedStale = true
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

    nonisolated static func scanOrphanAttachments(
        folders: [URL], referenced: Set<String>, changedBefore cutoff: Date, copyingInto busy: Set<String> = []
    ) -> [URL] {
        var orphaned = [URL]()
        let manager = FileManager.default
        let canonical = Set(referenced.map { ($0 as NSString).resolvingSymlinksInPath })

        for folderURL in folders {
            let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .creationDateKey, .contentModificationDateKey]
            guard
                let enumerator = manager.enumerator(
                    at: folderURL, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants])
            else {
                continue
            }

            for case let fileURL as URL in enumerator {
                // A link to a folder (`i/shared -> ~/Pictures/x`) is a folder too:
                // the enumerator does not follow it, so its pictures are never
                // checked, and offering the link would break every one of them.
                let real = fileURL.resolvingSymlinksInPath()
                if let values = try? real.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]),
                    values.isDirectory == true, values.isPackage != true
                {
                    continue
                }
                let name = fileURL.lastPathComponent
                if name.hasPrefix(".") || name.hasSuffix(".icloud") {
                    continue
                }
                if lastAttachmentChange(of: fileURL) >= cutoff {
                    continue
                }
                let path = fileURL.standardizedFileURL.path
                if !referenced.contains(path), !referenced.contains(fileURL.path),
                    !canonical.contains((path as NSString).resolvingSymlinksInPath)
                {
                    orphaned.append(fileURL)
                }
            }

            guard !busy.contains(folderURL.resolvingSymlinksInPath().path) else { continue }
            let hidden = (try? manager.contentsOfDirectory(at: folderURL, includingPropertiesForKeys: keys, options: [])) ?? []
            for fileURL in hidden where ImagesProcessor.isPartialCopyName(fileURL.lastPathComponent) {
                if lastAttachmentChange(of: fileURL) < cutoff { orphaned.append(fileURL) }
            }
        }
        return orphaned
    }

    /// A partial copy in a folder a copy is writing into now is skipped,
    /// neither removed nor failed: the scan read the busy folders once before
    /// the confirmation, and a file dropped while it was up would lose its
    /// copy to the Trash.
    public func removeAttachments(urls: [URL]) -> (removed: [URL], failed: [URL]) {
        var removed = [URL]()
        var failed = [URL]()
        let manager = FileManager.default
        let busy = ImagesProcessor.foldersWithCopiesUnderWay

        for url in urls {
            if ImagesProcessor.isPartialCopyName(url.lastPathComponent),
                busy.contains(url.deletingLastPathComponent().resolvingSymlinksInPath().path)
            {
                continue
            }
            do {
                var resultingItemUrl: NSURL?
                try manager.trashItem(at: url, resultingItemURL: &resultingItemUrl)
                removed.append(url)
            } catch {
                // No permanent-delete fallback: a volume without a Trash keeps
                // the file and reports it, so cleanup stays recoverable.
                failed.append(url)
                AppDelegate.trackError(error, context: "Storage.cleanOrphanAttachments")
            }
        }

        return (removed, failed)
    }

    nonisolated private static func lastAttachmentChange(of url: URL) -> Date {
        let dates = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
        return [dates?.creationDate, dates?.contentModificationDate].compactMap { $0 }.max() ?? .distantFuture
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
        // A note only in iCloud is downloaded by the editor, off the main thread.
        if !NoteText.isOnlineOnly(url) { note.load() }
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
        let trashPaths = Set(getProjects().filter(\.isTrash).map { $0.url.resolvingSymlinksInPath().path })
        // The title first: resolving every listed note's links before
        // comparing titles cost a large library a noticeable pause. Indexed
        // notes in unexpanded subfolders count too, since clicking a link
        // opens them (`WikilinkIndex.notes(titled:in:)`).
        let siblingStillHasOldTitle =
            hasOtherListedNote(titled: oldClean, excludingResolvedPath: excludedPath)
            || AppEnvironment.current.wikilinkIndex.hasOtherIndexedNote(
                titled: oldClean, excludingResolvedPath: excludedPath, trashPaths: trashPaths)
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
        let initialHandledPaths = handledPaths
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
                // unless another note has taken the old title since and the
                // links now mean it.
                if let self {
                    let currentTrash = Set(self.getProjects().filter(\.isTrash).map { $0.url.resolvingSymlinksInPath().path })
                    let takenSince =
                        self.hasOtherListedNote(titled: oldClean, excludingResolvedPath: excludedPath)
                        || AppEnvironment.current.wikilinkIndex.hasOtherIndexedNote(
                            titled: oldClean, excludingResolvedPath: excludedPath, trashPaths: currentTrash)
                    if !takenSince {
                        self.rewriteLoadedNotes(
                            from: oldClean, to: newClean, excluding: excludedPath,
                            titleKeys: Set(self.noteList.map { $0.title.lowercased() }).union(AppEnvironment.current.wikilinkIndex.indexedTitleKeys),
                            editors: Self.activeEditors())
                    }
                }
            }
            let outcome = await Task.detached(priority: .userInitiated) {
                Storage.rewriteUnloadedWikilinks(scan, from: oldClean, to: newClean, titleKeys: titleKeys)
            }.value
            for (error, context) in outcome.errors {
                AppDelegate.trackError(error, context: context)
            }
            guard let self else { return }
            let editors = Self.activeEditors()
            self.adoptRewrittenNotes(
                outcome.rewritten,
                beforeDigests: outcome.beforeDigests,
                from: oldClean,
                to: newClean,
                titleKeys: titleKeys,
                editors: editors)
            // Notes opened while the background pass ran were skipped on disk
            // (`residentPaths`); rewrite them in memory now if not yet handled.
            let rewrittenPaths = Set(outcome.rewritten.map { $0.0.resolvingSymlinksInPath().path })
            for note in self.noteList where note.isContentLoaded && !note.isTrash() && !note.project.isExternal && !note.loadFailed {
                let resolved = note.url.resolvingSymlinksInPath().path
                if !initialHandledPaths.contains(resolved), !rewrittenPaths.contains(resolved) {
                    self.applyRenamedLinks(to: note, from: oldClean, to: newClean, titleKeys: titleKeys, editors: editors)
                }
            }
            if self.wikilinkRewriteGeneration == generation {
                self.pendingWikilinkRewrite = nil
                self.pendingWikilinkRenames = []
            }
        }
        return true
    }

    @MainActor
    private func hasOtherListedNote(titled target: String, excludingResolvedPath excludedPath: String) -> Bool {
        noteList.contains {
            $0.title.caseInsensitiveCompare(target) == .orderedSame
                && !$0.isTrash() && !$0.project.isExternal
                && $0.url.resolvingSymlinksInPath().path != excludedPath
        }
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
        _ rewritten: [(URL, String)],
        beforeDigests: [URL: Int] = [:],
        from oldTitle: String,
        to newTitle: String,
        titleKeys: Set<String>,
        editors: [EditTextView]
    ) {
        let index = AppEnvironment.current.wikilinkIndex
        for (url, text) in rewritten {
            guard let listed = getBy(url: url) else { continue }
            // Advance diskState only when the pass rewrote the exact version
            // this note already knew: if another device synced new text before
            // the pass rewrote its link, leaving diskState on the older digest
            // lets the next save back that synced version up instead of
            // overwriting it (`I-121`).
            let stamp = Note.stamp(at: url)
            if listed.isContentLoaded, let bytes = try? Data(contentsOf: url), bytes == Data(text.utf8) {
                let matchesKnownPreWrite: Bool
                if let beforeDigest = beforeDigests[url] {
                    matchesKnownPreWrite = listed.diskState == nil || listed.diskState?.digest == beforeDigest
                } else {
                    matchesKnownPreWrite = true
                }
                if matchesKnownPreWrite {
                    listed.recordDiskState(of: bytes, stamp: stamp)
                }
            }
            if listed.isContentLoaded, !listed.loadFailed {
                applyRenamedLinks(to: listed, from: oldTitle, to: newTitle, titleKeys: titleKeys, editors: editors)
            }
            listed.loadModifiedLocalAt()
            index.updateNote(title: listed.title, content: listed.isContentLoaded ? listed.content.string : text, url: listed.url)
        }
    }

    /// The editors that can hold a note.
    @MainActor
    static func activeEditors() -> [EditTextView] {
        var editors: [EditTextView] = []
        if let vcEditor = (NSApp.delegate as? AppDelegate)?.appContext.viewController?.editArea {
            editors.append(vcEditor)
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

    /// After the list was rebuilt for another folder: the notes of the last
    /// one are let go, and a path left behind made the rename pass skip its
    /// note, whose links then kept the old title.
    @MainActor
    func resetResidentNotePaths() {
        residentNotePaths.replace(with: Set(noteList.filter(\.isContentLoaded).map { $0.url.resolvingSymlinksInPath().path }))
    }

    /// Whether `url` is itself a symbolic link, its target there or not.
    nonisolated static func isLink(_ url: URL) -> Bool {
        (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil
    }

    /// After a linked folder's link moved: the notes keep their paths, which
    /// run through the folder it points to, and so do their pins and history.
    @MainActor
    func relocateLink(of project: Project, to newURL: URL) {
        let oldURL = project.listedURL
        project.linkURL = newURL
        project.label = newURL.lastPathComponent
        FolderOrderSync.moved(from: oldURL, to: newURL)
        AppEnvironment.current.wikilinkIndex.relocate(from: oldURL, to: newURL)
    }

    /// Lists the notes an import wrote without reading their text: the link
    /// index reads it off the main thread, and opening a note reads it anyway.
    @MainActor
    func addImportedNotes(_ urls: [URL]) {
        var listed = Set(noteList.map(\.url.path))
        var folders: [String: Project] = [:]
        for url in urls {
            let url = Self.resolvingFolder(of: url)
            let folder = url.deletingLastPathComponent().path
            guard listed.insert(url.path).inserted, let project = folders[folder] ?? getProjectBy(url: url) else { continue }
            folders[folder] = project
            let note = Note(url: url, with: project)
            note.loadMetadataFromDisk()
            if note.isPinned { pinned += 1 }
            noteList.append(note)
        }
    }

    /// `list`, already in order, with `arrivals` put in their places, and the
    /// rows they took. One pass, however many arrive.
    @MainActor
    func inserting(_ arrivals: [Note], into list: [Note], filter: String) -> (list: [Note], rows: IndexSet) {
        let precedes = noteOrder(filter: filter)
        var waiting = arrivals.sorted(by: precedes)[...]
        var merged: [Note] = []
        merged.reserveCapacity(list.count + arrivals.count)
        var rows = IndexSet()
        for note in list {
            while let next = waiting.first, precedes(next, note) {
                rows.insert(merged.count)
                merged.append(next)
                waiting = waiting.dropFirst()
            }
            merged.append(note)
        }
        rows.insert(integersIn: merged.count..<(merged.count + waiting.count))
        return (merged + waiting, rows)
    }

    /// Thread-safe set of resolved note paths currently loaded in memory on
    /// `@MainActor`, so a background rename pass skips notes opened since it
    /// began instead of racing their in-memory edits or saves.
    final class ResidentPathSet: @unchecked Sendable {
        private let lock = NSLock()
        private var paths: Set<String>

        nonisolated init(_ initial: Set<String> = []) {
            self.paths = initial
        }

        nonisolated func replace(with paths: Set<String>) {
            lock.lock()
            self.paths = paths
            lock.unlock()
        }

        nonisolated func insert(_ path: String) {
            lock.lock()
            paths.insert(path)
            lock.unlock()
        }

        nonisolated func remove(_ path: String) {
            lock.lock()
            paths.remove(path)
            lock.unlock()
        }

        nonisolated func contains(_ path: String) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            return paths.contains(path)
        }
    }

    /// What the background pass walks, gathered on the main actor.
    struct UnloadedWikilinkScan: Sendable {
        let listedURLs: [URL]
        let roots: [URL]
        let trashPaths: Set<String>
        let extensions: [String]
        let seen: Set<String>
        var residentPaths = ResidentPathSet()
    }

    struct UnloadedWikilinkOutcome: Sendable {
        var rewritten: [(URL, String)] = []
        var beforeDigests: [URL: Int] = [:]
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
        let loadedNow = Set(
            noteList
                .filter { $0.isContentLoaded && !$0.isTrash() && !$0.project.isExternal }
                .map { $0.url.resolvingSymlinksInPath().path })
        for path in loadedNow {
            residentNotePaths.insert(path)
        }
        return UnloadedWikilinkScan(
            listedURLs: listed,
            roots: libraryNoteScanRoots(),
            trashPaths: Set(getProjects().filter(\.isTrash).map { $0.url.resolvingSymlinksInPath().path }),
            extensions: allowedExtensions,
            seen: initialSeen,
            residentPaths: residentNotePaths)
    }

    nonisolated static func rewriteUnloadedWikilinks(
        _ scan: UnloadedWikilinkScan, from oldTitle: String, to newTitle: String, titleKeys: Set<String> = [],
        cloudStatus: (URL) -> URLUbiquitousItemDownloadingStatus? = { Storage.cloudStatus($0) }
    ) -> UnloadedWikilinkOutcome {
        var outcome = UnloadedWikilinkOutcome()
        let exists: (String) -> Bool = { titleKeys.contains($0.lowercased()) }
        for url in unloadedWikilinkCandidates(scan) {
            let resolvedCandidate = url.resolvingSymlinksInPath().path
            if scan.residentPaths.contains(resolvedCandidate) {
                continue
            }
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
            // coordinated writers (iCloud) out. If the user opened or saved the
            // note on @MainActor meanwhile, skip on disk so the post-pass main
            // actor step rewrites its live buffer cleanly without clobbering.
            var coordinatorError: NSError?
            NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &coordinatorError) { dst in
                let real = dst.resolvingSymlinksInPath()
                guard !scan.residentPaths.contains(real.path) else { return }
                let stampBeforeRead = Note.stamp(at: real)
                guard let attrs = try? FileManager.default.attributesOfItem(atPath: real.path),
                    let data = try? Data(contentsOf: dst),
                    let text = String(data: data, encoding: .utf8),
                    let rewritten = WikilinkEditing.rewriteRenamedTarget(in: text, from: oldTitle, to: newTitle, titleExists: exists)
                else { return }
                guard !scan.residentPaths.contains(real.path), Note.stamp(at: real) == stampBeforeRead else { return }
                do {
                    let wrapper = FileWrapper(regularFileWithContents: Data(rewritten.utf8))
                    try Note.writeReplacingExistingFile(wrapper, at: dst, originalContentsURL: dst)
                    try? FileManager.default.setAttributes(Note.restorableAttributes(attrs), ofItemAtPath: real.path)
                    outcome.rewritten.append((url, rewritten))
                    outcome.beforeDigests[url] = Note.digest(data)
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

    /// Whether `url` lies inside an `i/` or `files/` folder *below* `base`
    /// (never matching an ancestor directory above the library/folder root
    /// such as `/Users/i/...` or `/Volumes/files/...`).
    nonisolated static func isInAttachmentFolder(_ url: URL, below base: URL? = nil) -> Bool {
        let dirPath = url.deletingLastPathComponent().standardizedFileURL.path
        if let base {
            let basePath = base.standardizedFileURL.path
            let resolvedDir = url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path
            let resolvedBase = base.resolvingSymlinksInPath().standardizedFileURL.path
            let relative: String?
            if dirPath == basePath {
                relative = ""
            } else if dirPath.hasPrefix(basePath + "/") {
                relative = String(dirPath.dropFirst(basePath.count + 1))
            } else if resolvedDir == resolvedBase {
                relative = ""
            } else if resolvedDir.hasPrefix(resolvedBase + "/") {
                relative = String(resolvedDir.dropFirst(resolvedBase.count + 1))
            } else {
                relative = nil
            }
            if let relative {
                return relative.split(separator: "/").contains { $0 == "i" || $0 == "files" }
            }
        }
        return url.deletingLastPathComponent().pathComponents.contains { $0 == "i" || $0 == "files" }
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
