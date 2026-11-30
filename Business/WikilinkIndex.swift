import Foundation
import MiaoYanCore

@MainActor
final class WikilinkIndex: ObservableObject {
    static let shared = WikilinkIndex()

    private var outlinks: [String: Set<String>] = [:]
    private var inlinks: [String: Set<String>] = [:]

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
        // A single opened file's folder can be anything (Downloads, home),
        // so only a library is walked.
        let roots = UserDefaultsManagement.isSingleMode ? [] : storage.getRootProjects().filter { !$0.isTrash }.map(\.url)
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
    /// file under the roots, each with the links its text holds: the regex
    /// runs here, off the main thread, which only fills the two maps. Stops adding files from disk past
    /// `maxWalkedNotes`, so a huge folder cannot keep the scan going for
    /// minutes; the listed notes are always included.
    nonisolated private static let maxWalkedNotes = 20_000

    nonisolated private static func readEntries(
        listed: [ListedNote], roots: [URL], trashPaths: Set<String>, allowedExtensions: [String]
    ) -> [(title: String, links: Set<String>)] {
        let regex = makeWikilinkRegex()
        func links(_ text: String) -> Set<String> {
            extractWikilinks(from: text, regex: regex)
        }
        func read(_ url: URL) -> String {
            (try? Data(contentsOf: url)).flatMap(NoteText.decode) ?? ""
        }
        var entries: [(title: String, links: Set<String>)] = []
        var seen = Set<String>()
        for note in listed {
            seen.insert(note.url.resolvingSymlinksInPath().path)
            entries.append((note.title, links(note.text ?? read(note.url))))
        }
        let skipFolders: Set<String> = [".cache", "i", ".Trash", "files"]
        let keys: [URLResourceKey] = [.isDirectoryKey]
        var walked = 0
        for root in roots {
            guard
                let enumerator = FileManager.default.enumerator(
                    at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants])
            else { continue }
            for case let url as URL in enumerator {
                if Task.isCancelled || walked >= maxWalkedNotes { return entries }
                if (try? url.resourceValues(forKeys: Set(keys)))?.isDirectory == true {
                    if skipFolders.contains(url.lastPathComponent)
                        || trashPaths.contains(url.resolvingSymlinksInPath().path)
                        || Storage.isHiddenAssetsFolder(url, allowedExtensions: allowedExtensions)
                    {
                        enumerator.skipDescendants()
                    }
                    continue
                }
                guard allowedExtensions.contains(url.pathExtension.lowercased()),
                    seen.insert(url.resolvingSymlinksInPath().path).inserted
                else { continue }
                walked += 1
                let title = url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: ":", with: "/")
                entries.append((title, links(read(url))))
            }
        }
        return entries
    }

    /// Titles with their text, for callers that read bodies from disk.
    func rebuild(entries: [(title: String, text: String)]) {
        apply(entries.map { ($0.title, extractWikilinks(from: $0.text)) })
    }

    private func apply(_ entries: [(title: String, links: Set<String>)]) {
        outlinks.removeAll()
        inlinks.removeAll()

        for (title, links) in entries {
            outlinks[title] = links

            for target in links {
                inlinks[target, default: []].insert(title)
            }
        }
    }

    func getBacklinks(for noteTitle: String) -> [String] {
        Array(inlinks[noteTitle] ?? []).sorted()
    }

    func getOutlinks(for noteTitle: String) -> [String] {
        Array(outlinks[noteTitle] ?? []).sorted()
    }

    var allIndexedTitles: [String] {
        Array(outlinks.keys)
    }

    nonisolated private static func makeWikilinkRegex() -> NSRegularExpression? {
        try? NSRegularExpression(pattern: #"\[\[([^\]]+)\]\]"#)
    }

    private static let wikilinkRegex: NSRegularExpression? = makeWikilinkRegex()

    private func extractWikilinks(from text: String) -> Set<String> {
        Self.extractWikilinks(from: text, regex: Self.wikilinkRegex)
    }

    nonisolated private static func extractWikilinks(from text: String, regex: NSRegularExpression?) -> Set<String> {
        guard let regex else {
            return []
        }

        let matches = regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
        var links = Set<String>()

        for match in matches {
            if let range = Range(match.range(at: 1), in: text) {
                let link = wikilinkParts(String(text[range])).target
                if !link.isEmpty { links.insert(link) }
            }
        }

        return links
    }

    func updateNote(title: String, content: String) {
        let links = extractWikilinks(from: content)

        if let oldLinks = outlinks[title] {
            for oldTarget in oldLinks where !links.contains(oldTarget) {
                inlinks[oldTarget]?.remove(title)
            }
        }

        outlinks[title] = links

        for target in links {
            inlinks[target, default: []].insert(title)
        }
    }

    /// Drops what the note links to. Links other notes still write to its
    /// title stay, so a note recreated under that title finds them again.
    func removeNote(title: String) {
        if let links = outlinks[title] {
            for target in links {
                inlinks[target]?.remove(title)
            }
        }
        outlinks.removeValue(forKey: title)
    }

    /// Moves both outlinks and incoming backlinks from `old` to `new` when a
    /// note is renamed and referencing notes are rewritten to point at `new`.
    func renameNote(from old: String, to new: String) {
        guard old != new else { return }
        if let links = outlinks.removeValue(forKey: old) {
            for target in links {
                inlinks[target]?.remove(old)
                inlinks[target, default: []].insert(new)
            }
            outlinks[new] = links
        }
        if let callers = inlinks.removeValue(forKey: old) {
            var mergedCallers = inlinks[new] ?? []
            for caller in callers {
                let effectiveCaller = caller == old ? new : caller
                mergedCallers.insert(effectiveCaller)
                if var callerLinks = outlinks[effectiveCaller] {
                    callerLinks.remove(old)
                    callerLinks.insert(new)
                    outlinks[effectiveCaller] = callerLinks
                }
            }
            inlinks[new] = mergedCallers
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
    /// Rewrites `[[oldTitle]]` and `[[oldTitle|alias]]` across every loaded and
    /// unloaded note in this library when a note is renamed, preserving aliases,
    /// fenced and inline code, creation/modification dates and extended attributes.
    @MainActor
    func rewriteIncomingWikilinks(from oldTitle: String, to newTitle: String, excluding renamedURL: URL) {
        let oldClean = oldTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let newClean = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !oldClean.isEmpty, !newClean.isEmpty, oldClean != newClean else { return }

        let excludedPath = renamedURL.resolvingSymlinksInPath().path
        var handledPaths: Set<String> = [excludedPath]

        for note in noteList where !note.isTrash() && !note.project.isExternal {
            let resolved = note.url.resolvingSymlinksInPath().path
            guard resolved != excludedPath, note.isContentLoaded else { continue }
            handledPaths.insert(resolved)
            guard !note.loadFailed,
                let rewritten = WikilinkEditing.rewriteRenamedTarget(
                    in: note.content.string, from: oldClean, to: newClean)
            else { continue }
            note.content = NSMutableAttributedString(string: rewritten)
            note.save()
        }

        let candidateURLs = collectUnloadedWikilinkCandidates(excluding: handledPaths)
        for url in candidateURLs {
            guard let data = try? Data(contentsOf: url),
                let text = String(data: data, encoding: .utf8),
                let rewritten = WikilinkEditing.rewriteRenamedTarget(in: text, from: oldClean, to: newClean)
            else { continue }
            let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
            var coordinatorError: NSError?
            NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &coordinatorError) { dst in
                do {
                    let wrapper = FileWrapper(regularFileWithContents: Data(rewritten.utf8))
                    try wrapper.write(to: dst, options: .atomic, originalContentsURL: dst)
                    if let attrs {
                        try? FileManager.default.setAttributes(Note.restorableAttributes(attrs), ofItemAtPath: dst.path)
                    }
                } catch {
                    AppDelegate.trackError(error, context: "Storage.rewriteIncomingWikilinks")
                }
            }
            if let listed = getBy(url: url) {
                listed.loadModifiedLocalAt()
                AppEnvironment.current.wikilinkIndex.updateNote(title: listed.title, content: rewritten)
            }
        }
    }

    @MainActor
    private func collectUnloadedWikilinkCandidates(excluding initialSeen: Set<String>) -> [URL] {
        let roots = UserDefaultsManagement.isSingleMode ? [] : getRootProjects().filter { !$0.isTrash }.map(\.url)
        let projectDirs = getProjects().filter { !$0.isTrash && !$0.isExternal }.map(\.url)
        let trashPaths = Set(getProjects().filter(\.isTrash).map { $0.url.resolvingSymlinksInPath().path })
        let skipFolders: Set<String> = [".cache", "i", ".Trash", "Trash", "files"]
        let extensions = allowedExtensions

        var candidateURLs: [URL] = []
        var seenPaths = initialSeen
        for note in noteList where !note.isTrash() && !note.project.isExternal && !note.isContentLoaded {
            let resolved = note.url.resolvingSymlinksInPath().path
            if seenPaths.insert(resolved).inserted {
                candidateURLs.append(note.url)
            }
        }
        for root in roots + projectDirs {
            guard
                let enumerator = FileManager.default.enumerator(
                    at: root, includingPropertiesForKeys: [.isDirectoryKey],
                    options: [.skipsHiddenFiles, .skipsPackageDescendants])
            else { continue }
            for case let url as URL in enumerator {
                if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                    if skipFolders.contains(url.lastPathComponent)
                        || trashPaths.contains(url.resolvingSymlinksInPath().path)
                        || Self.isHiddenAssetsFolder(url, allowedExtensions: extensions)
                    {
                        enumerator.skipDescendants()
                    }
                    continue
                }
                guard extensions.contains(url.pathExtension.lowercased()) else { continue }
                let resolved = url.resolvingSymlinksInPath().path
                if seenPaths.insert(resolved).inserted {
                    candidateURLs.append(url)
                }
            }
        }
        return candidateURLs
    }
}
