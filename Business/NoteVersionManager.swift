import Foundation
import MiaoYanCore

final class NoteVersionManager: @unchecked Sendable {
    static let shared = NoteVersionManager()

    /// The app's own folder, a temporary one in unit tests.
    let supportFolder: URL
    private let versionsRoot: URL
    private let minInterval: TimeInterval = 300
    private var lastSaved: [String: Date] = [:]
    /// The history's size as of the last walk plus what was written since,
    /// never under the real size: the ceiling walks every version folder,
    /// so it runs once per launch and again only when this passes it.
    private var historySize: Int64?
    private let queue = DispatchQueue(label: "com.tw93.miaoyan.versions")

    private init() {
        // Unit tests run inside the app and used to file their fixture notes
        // into the user's real history, hundreds of directories over time.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil || Self.isScripted {
            supportFolder = FileManager.default.temporaryDirectory.appendingPathComponent("MiaoYanTestVersions-\(ProcessInfo.processInfo.processIdentifier)")
            versionsRoot = supportFolder
        } else {
            supportFolder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("com.tw93.miaoyan", isDirectory: true)
            versionsRoot = supportFolder.appendingPathComponent("Versions")
        }
        try? FileManager.default.createDirectory(at: versionsRoot, withIntermediateDirectories: true)
    }

    @MainActor
    func saveVersionIfNeeded(
        for note: Note, force: Bool = false, exact: Bool = false, completion: (@MainActor @Sendable () -> Void)? = nil
    ) {
        let key = versionKey(for: note.url)
        let text = note.content.string
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            completion?()
            return
        }
        saveVersion(key: key, text: text, force: force, exact: exact, completion: completion)
    }

    @MainActor
    func saveConflictSnapshot(
        for url: URL, text: String, completion: (@MainActor @Sendable () -> Void)? = nil
    ) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            completion?()
            return
        }
        saveVersion(key: versionKey(for: url), text: text, force: true, exact: true, completion: completion)
    }

    private func saveVersion(
        key: String, text: String, force: Bool, exact: Bool = false, completion: (@MainActor @Sendable () -> Void)? = nil
    ) {
        queue.async { [weak self] in
            defer { DispatchQueue.main.async { completion?() } }
            guard let self else { return }
            if !force, let last = self.lastSaved[key], Date().timeIntervalSince(last) < self.minInterval {
                return
            }

            do {
                _ = try self.write(text, key: key, exact: exact)
            } catch {
                // Not marked as saved, so the next save tries again instead of
                // skipping the whole interval without a snapshot.
                DispatchQueue.main.async { AppDelegate.trackError(error, context: "NoteVersionManager.saveVersion") }
            }
        }
    }

    /// On `queue`. The same text as the newest version writes nothing and
    /// returns false.
    private func write(_ text: String, key: String, exact: Bool) throws -> Bool {
        guard try NoteVersionFiles.save(text, in: versionsRoot.appendingPathComponent(key), exact: exact) != nil else { return false }
        lastSaved[key] = Date()
        let size = Int64(text.utf8.count)
        if let history = historySize, history + size <= NoteVersionFiles.budget {
            historySize = history + size
        } else {
            historySize = NoteVersionFiles.keepWithinBudget(root: versionsRoot, budget: NoteVersionFiles.budget)
        }
        return true
    }

    /// A version iCloud set aside when two devices wrote one note.
    struct ConflictVersion {
        /// Which save it is: the device's name and the save's date.
        let id: String
        /// Nil when it cannot be read now, such as offline.
        let text: () -> String?
    }

    /// The unresolved versions copied so far, by note key and `id`: they stay
    /// unresolved, for the iPhone to offer, and every open finds them again.
    private static let copiedConflictsKey = "ConflictVersionsCopied"

    private func copiedConflicts(_ key: String) -> [String] {
        (UserDefaults.standard.dictionary(forKey: Self.copiedConflictsKey)?[key] as? [String]) ?? []
    }

    private func setCopiedConflicts(_ ids: [String]?, for key: String) {
        var all = UserDefaults.standard.dictionary(forKey: Self.copiedConflictsKey) ?? [:]
        guard ids != nil || all[key] != nil else { return }
        all[key] = ids
        UserDefaults.standard.set(all, forKey: Self.copiedConflictsKey)
    }

    /// Copies each unresolved conflict version of the note at `url` into its
    /// history once and returns how many it added. The versions themselves are
    /// neither resolved nor removed.
    func keepConflictVersions(
        of url: URL, list: @escaping @Sendable (URL) -> [ConflictVersion] = NoteVersionManager.unresolvedVersions
    ) async -> Int {
        let key = versionKey(for: url)
        let copied = copiedConflicts(key)
        // Read outside `queue`: a version still online would hold every save.
        let (current, unread) = await Task.detached(priority: .utility) {
            let versions = list(url)
            return (
                versions.map(\.id),
                versions.filter { !copied.contains($0.id) }.compactMap { version in version.text().map { (id: version.id, text: $0) } }
            )
        }.value
        guard !unread.isEmpty else { return 0 }
        return await withCheckedContinuation { continuation in
            queue.async { [self] in
                // Another open may have copied them meanwhile; ones resolved
                // since are forgotten.
                var done = copiedConflicts(key)
                var added = 0
                for version in unread where !done.contains(version.id) {
                    do {
                        let isBlank = version.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        if !isBlank, try write(version.text, key: key, exact: true) { added += 1 }
                        done.append(version.id)
                    } catch {
                        DispatchQueue.main.async { AppDelegate.trackError(error, context: "NoteVersionManager.keepConflictVersions") }
                    }
                }
                setCopiedConflicts(done.filter(current.contains), for: key)
                continuation.resume(returning: added)
            }
        }
    }

    /// iCloud's own list, oldest first, as history orders versions by when
    /// they were written into it. A file outside iCloud has none.
    static func unresolvedVersions(of url: URL) -> [ConflictVersion] {
        guard FileManager.default.isUbiquitousItem(at: url) else { return [] }
        return (NSFileVersion.unresolvedConflictVersionsOfItem(at: url) ?? [])
            .sorted { ($0.modificationDate ?? .distantPast) < ($1.modificationDate ?? .distantPast) }
            .map { version in
                ConflictVersion(
                    id: "\(version.localizedNameOfSavingComputer ?? "")|\(version.modificationDate?.timeIntervalSinceReferenceDate ?? 0)",
                    text: { (try? Data(contentsOf: version.url)).flatMap(NoteText.decode) })
            }
    }

    /// A scripted run (UIScript) is a Debug or timing build typing into a
    /// scratch library, and those builds share the release app's folder.
    /// Shipped builds never take this path.
    private static var isScripted: Bool {
        #if DEBUG || MIAOYAN_SCRIPT
            return UserDefaults.standard.string(forKey: "MiaoYanScript") != nil
        #else
            return false
        #endif
    }

    @MainActor
    func versions(for note: Note) -> [(date: Date, url: URL)] {
        let dir = versionsRoot.appendingPathComponent(versionKey(for: note.url))
        return NoteVersionFiles.versions(in: dir)
    }

    @MainActor
    func hasVersions(for note: Note) -> Bool {
        let dir = versionsRoot.appendingPathComponent(versionKey(for: note.url))
        return !((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).isEmpty
    }

    @MainActor
    func removeVersions(for note: Note) {
        let dir = versionsRoot.appendingPathComponent(versionKey(for: note.url))
        let key = versionKey(for: note.url)
        queue.async { [self] in
            try? FileManager.default.removeItem(at: dir)
            setCopiedConflicts(nil, for: key)
        }
    }

    /// Versions are filed by path, so a rename, move or trip to the Trash
    /// has to carry them along: otherwise the history vanished from the UI,
    /// a new note at the old path inherited it, and deleting from the Trash
    /// looked under the Trash path and never removed the real directory.
    func moveVersions(from oldURL: URL, to newURL: URL) {
        let oldKey = versionKey(for: oldURL)
        let newKey = versionKey(for: newURL)
        guard oldKey != newKey else { return }
        let source = versionsRoot.appendingPathComponent(oldKey)
        let target = versionsRoot.appendingPathComponent(newKey)
        queue.async { [weak self] in
            if let self, case let copied = self.copiedConflicts(oldKey), !copied.isEmpty {
                self.setCopiedConflicts(copied, for: newKey)
                self.setCopiedConflicts(nil, for: oldKey)
            }
            let manager = FileManager.default
            guard manager.fileExists(atPath: source.path) else { return }
            if !manager.fileExists(atPath: target.path) {
                do {
                    try manager.moveItem(at: source, to: target)
                } catch {
                    DispatchQueue.main.async { AppDelegate.trackError(error, context: "NoteVersionManager.moveVersions") }
                }
            } else {
                // The source folder goes only once every version left it: a
                // move that failed used to be followed by deleting that
                // version. A file that is no version (`.DS_Store`) is not
                // carried and does not hold the folder back.
                var allMoved = true
                do {
                    for file in try manager.contentsOfDirectory(at: source, includingPropertiesForKeys: nil)
                    where NoteVersionFiles.isVersionFileName(file.lastPathComponent) {
                        do {
                            try NoteVersionFiles.merge(version: file, into: target)
                        } catch {
                            allMoved = false
                            DispatchQueue.main.async { AppDelegate.trackError(error, context: "NoteVersionManager.moveVersions.merge") }
                        }
                    }
                } catch {
                    allMoved = false
                    DispatchQueue.main.async { AppDelegate.trackError(error, context: "NoteVersionManager.moveVersions.list") }
                }
                // Finder's `.DS_Store` goes with it; anything else someone
                // put there keeps the folder, which is removed only empty.
                if allMoved {
                    try? manager.removeItem(at: source.appendingPathComponent(".DS_Store"))
                    if (try? manager.contentsOfDirectory(atPath: source.path))?.isEmpty == true {
                        try? manager.removeItem(at: source)
                    }
                }
                NoteVersionFiles.prune(target)
            }
            if let last = self?.lastSaved.removeValue(forKey: oldKey) {
                self?.lastSaved[newKey] = last
            }
        }
    }

    /// Returns once queued version work has run; tests use it to read the result.
    func waitForPendingWork() {
        queue.sync {}
    }

    private func versionKey(for url: URL) -> String {
        NoteVersionFiles.folderName(for: url)
    }
}
