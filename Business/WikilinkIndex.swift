import AppKit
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
                let rawTarget = wikilinkParts(String(text[range])).target
                let link: String
                if let hash = rawTarget.firstIndex(of: "#"), hash != rawTarget.startIndex {
                    link = String(rawTarget[..<hash]).trimmingCharacters(in: .whitespaces)
                } else {
                    link = rawTarget
                }
                if !link.isEmpty { links.insert(link) }
            }
        }

        return links
    }

    func updateNote(title: String, content: String) {
        let links = extractWikilinks(from: content)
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
    }

    /// Moves both outlinks and incoming backlinks from `old` to `new` when a
    /// note is renamed and referencing notes are rewritten to point at `new`.
    func renameNote(from old: String, to new: String) {
        guard old != new else { return }
        let oldKey = old.lowercased()
        let newKey = new.lowercased()
        if let links = outlinks.removeValue(forKey: old) {
            for target in links {
                let targetKey = target.lowercased()
                inlinks[targetKey]?.remove(old)
                inlinks[targetKey, default: []].insert(new)
            }
            outlinks[new] = links
        }
        if let callers = inlinks.removeValue(forKey: oldKey) {
            var mergedCallers = inlinks[newKey] ?? []
            for caller in callers {
                let effectiveCaller = caller == old ? new : caller
                mergedCallers.insert(effectiveCaller)
                if var callerLinks = outlinks[effectiveCaller] {
                    callerLinks = Set(callerLinks.filter { $0.lowercased() != oldKey })
                    callerLinks.insert(new)
                    outlinks[effectiveCaller] = callerLinks
                }
            }
            inlinks[newKey] = mergedCallers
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

        var activeEditors: [EditTextView] = []
        if let vcEditor = (NSApp.delegate as? AppDelegate)?.appContext.viewController?.editArea {
            activeEditors.append(vcEditor)
        }
        if #available(macOS 14, *),
            let shell = (NSApp.delegate as? AppDelegate)?.shellWindowController as? ShellWindowController
        {
            activeEditors.append(shell.model.editor.textView)
        }

        for note in noteList where !note.isTrash() && !note.project.isExternal {
            let resolved = note.url.resolvingSymlinksInPath().path
            guard resolved != excludedPath, note.isContentLoaded else { continue }
            handledPaths.insert(resolved)
            guard !note.loadFailed else { continue }
            // An open note is edited in place, so its undo history and caret
            // stay; reloading it from a rewritten string cleared both.
            if let owningEditor = activeEditors.first(where: { $0.storageNote === note }),
                let ts = owningEditor.textStorage
            {
                owningEditor.applyLinkRenameEdits(
                    WikilinkEditing.renamedTargetEdits(in: ts.string, from: oldClean, to: newClean))
                continue
            }
            guard
                let rewritten = WikilinkEditing.rewriteRenamedTarget(
                    in: note.content.string, from: oldClean, to: newClean)
            else { continue }
            note.content = NSMutableAttributedString(string: rewritten)
            note.undoManager.removeAllActions()
            note.save()
        }

        // Notes not loaded are found and read from disk off the main thread: a
        // large library, or iCloud bringing a note down, held the rename there.
        let scan = unloadedWikilinkScan(excluding: handledPaths)
        let previous = pendingWikilinkRewrite
        pendingWikilinkRewrite = Task { [weak self] in
            await previous?.value
            let outcome = await Task.detached(priority: .userInitiated) {
                Storage.rewriteUnloadedWikilinks(scan, from: oldClean, to: newClean)
            }.value
            for (error, context) in outcome.errors {
                AppDelegate.trackError(error, context: context)
            }
            guard let self, !outcome.rewritten.isEmpty else { return }
            let index = AppEnvironment.current.wikilinkIndex
            for (url, text) in outcome.rewritten {
                if let listed = self.getBy(url: url) {
                    if listed.isContentLoaded, !listed.needsSave, !listed.hasPendingSave {
                        listed.content = NSMutableAttributedString(string: text)
                    }
                    listed.loadModifiedLocalAt()
                    index.updateNote(title: listed.title, content: text)
                }
            }
            // The index reads links inside code fences too, so a fenced
            // `[[old]]` the rewrite left alone came back as a backlink of the
            // old title; renaming again after the update settles it, the
            // order the rename ran in when this pass was synchronous.
            index.renameNote(from: oldClean, to: newClean)
        }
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
    private func unloadedWikilinkScan(excluding initialSeen: Set<String>) -> UnloadedWikilinkScan {
        let roots = UserDefaultsManagement.isSingleMode ? [] : getRootProjects().filter { !$0.isTrash }.map(\.url)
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
        let listed = noteList.filter { !$0.isTrash() && !$0.project.isExternal && !$0.isContentLoaded }.map(\.url)
        return UnloadedWikilinkScan(
            listedURLs: listed,
            roots: roots + extraDirs,
            trashPaths: Set(getProjects().filter(\.isTrash).map { $0.url.resolvingSymlinksInPath().path }),
            extensions: allowedExtensions,
            seen: initialSeen)
    }

    nonisolated static func rewriteUnloadedWikilinks(
        _ scan: UnloadedWikilinkScan, from oldTitle: String, to newTitle: String
    ) -> UnloadedWikilinkOutcome {
        var outcome = UnloadedWikilinkOutcome()
        for url in unloadedWikilinkCandidates(scan) {
            if (try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]))?.ubiquitousItemDownloadingStatus == .notDownloaded {
                continue
            }
            // Fast pre-check before acquiring a file-coordinator write lock:
            // nearly every note in the library has no link to `oldTitle`.
            guard let probeData = try? Data(contentsOf: url, options: .mappedIfSafe),
                let probeText = String(data: probeData, encoding: .utf8),
                WikilinkEditing.rewriteRenamedTarget(in: probeText, from: oldTitle, to: newTitle) != nil
            else { continue }

            // Re-read and swap under one coordinated write so a save landing
            // in between wins.
            var coordinatorError: NSError?
            NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &coordinatorError) { dst in
                guard let attrs = try? FileManager.default.attributesOfItem(atPath: dst.path),
                    let data = try? Data(contentsOf: dst),
                    let text = String(data: data, encoding: .utf8),
                    let rewritten = WikilinkEditing.rewriteRenamedTarget(in: text, from: oldTitle, to: newTitle)
                else { return }
                do {
                    let wrapper = FileWrapper(regularFileWithContents: Data(rewritten.utf8))
                    try Note.writeReplacingExistingFile(wrapper, at: dst, originalContentsURL: dst)
                    try? FileManager.default.setAttributes(Note.restorableAttributes(attrs), ofItemAtPath: dst.path)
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

    nonisolated private static func unloadedWikilinkCandidates(_ scan: UnloadedWikilinkScan) -> [URL] {
        let trashPaths = scan.trashPaths
        let skipFolders: Set<String> = [".cache", "i", ".Trash", "Trash", "files"]
        let extensions = scan.extensions
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey]

        var candidateURLs: [URL] = []
        var seenPaths = scan.seen
        for url in scan.listedURLs where seenPaths.insert(url.resolvingSymlinksInPath().path).inserted {
            candidateURLs.append(url)
        }
        var walkedDirs: Set<String> = []
        var pending = scan.roots
        while let directory = pending.popLast() {
            let resolvedDir = directory.resolvingSymlinksInPath().path
            guard !trashPaths.contains(resolvedDir), walkedDirs.insert(resolvedDir).inserted else { continue }
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { continue }
            for name in names where !name.hasPrefix(".") {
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
                        !Self.isHiddenAssetsFolder(item, allowedExtensions: extensions)
                    {
                        pending.append(item)
                    }
                } else if extensions.contains(item.pathExtension.lowercased()) {
                    let resolved = item.resolvingSymlinksInPath().path
                    if seenPaths.insert(resolved).inserted {
                        candidateURLs.append(item)
                    }
                }
            }
        }
        return candidateURLs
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
