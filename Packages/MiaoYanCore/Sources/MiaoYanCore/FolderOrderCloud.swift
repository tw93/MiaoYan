import Foundation

/// Top-level folder order shared between devices through iCloud's key-value
/// store (`PinCloudStore`), with a per-library local fallback in `UserDefaults`
/// for builds without the iCloud entitlement and for folders opened outside
/// the iCloud Drive container.
///
/// Folders with no saved rank fall after ordered ones in natural numeric order
/// (`localizedStandardCompare`), so `01`, `02`, `10` sort as numbers by default
/// and newly created folders land predictably without touching any hidden file
/// inside the user's library. Thread-safe: the iPhone reads folder order off
/// the main thread when scanning a library.
public final class FolderOrderCloud: @unchecked Sendable {
    public static let storeKey = "MiaoYan.FolderOrder"

    private let lock = NSLock()
    private let store: PinCloudStore?
    private let defaults: UserDefaults
    private let localKey: String
    private var cloudRoots: [String] = []
    private var lastSeen: [String]?

    /// `store` is nil where the app has no key-value entitlement; order then
    /// lives only in `defaults` under `localKey`, keyed per library root.
    public init(store: PinCloudStore?, defaults: UserDefaults = .standard, localKey: String) {
        self.store = store
        self.defaults = defaults
        self.localKey = localKey
    }

    public var isShared: Bool { store != nil }

    /// The iCloud Drive library folder whose top-level folders sync through
    /// `store`; nil when iCloud is unavailable.
    public func setCloudLibrary(_ root: URL?) {
        lock.withLock {
            guard let root else {
                cloudRoots = []
                return
            }
            cloudRoots = Self.normalizedRoots(for: root)
        }
    }

    /// Orders `items` inside `library` by saved custom order first, then
    /// natural numeric name order (`localizedStandardCompare`) for any folder
    /// not yet ranked.
    public func ordered<T>(_ items: [T], in library: URL, url: (T) -> URL, name: (T) -> String) -> [T] {
        let saved = lock.withLock { currentOrder(for: library) }
        guard !saved.isEmpty else {
            return items.sorted { name($0).localizedStandardCompare(name($1)) == .orderedAscending }
        }
        let libraryRoots = Self.normalizedRoots(for: library)
        var rank: [String: Int] = [:]
        for (index, entry) in saved.enumerated() where rank[entry] == nil {
            rank[entry] = index
        }

        var ranked: [(Int, T)] = []
        var unranked: [T] = []
        for item in items {
            if let rel = Self.topLevelName(of: url(item), inRoots: libraryRoots), let index = rank[rel] {
                ranked.append((index, item))
            } else {
                unranked.append(item)
            }
        }
        ranked.sort { $0.0 < $1.0 }
        unranked.sort { name($0).localizedStandardCompare(name($1)) == .orderedAscending }
        return ranked.map(\.1) + unranked
    }

    /// Saves the user's top-level folder order for `library`. Only folders
    /// directly inside `library` are recorded.
    public func saveOrder(_ urls: [URL], in library: URL) {
        lock.withLock {
            let libraryRoots = Self.normalizedRoots(for: library)
            let names = Self.uniqueNames(urls.compactMap { Self.topLevelName(of: $0, inRoots: libraryRoots) })
            write(names, for: library)
        }
    }

    /// Imports an existing Mac local `"SidebarProjectOrder"` (absolute paths)
    /// once when neither the shared store nor local fallback has an order yet.
    public func mergeLegacyAbsoluteOrderIfNeeded(_ legacyPaths: [String], in library: URL) {
        guard !legacyPaths.isEmpty else { return }
        lock.withLock {
            guard currentOrder(for: library).isEmpty else { return }
            let libraryRoots = Self.normalizedRoots(for: library)
            let names = Self.uniqueNames(
                legacyPaths.compactMap { path in
                    Self.topLevelName(of: URL(fileURLWithPath: path, isDirectory: true), inRoots: libraryRoots)
                }
            )
            guard !names.isEmpty else { return }
            write(names, for: library)
        }
    }

    /// A folder was renamed or moved from `old` to `new`. A top-level rename
    /// inside the same library keeps its exact slot; a folder moved deeper or
    /// outside leaves the top-level order.
    public func moved(from old: URL, to new: URL, in library: URL? = nil) {
        lock.withLock {
            let targetRoots = library.map(Self.normalizedRoots(for:)) ?? []
            if let library, !targetRoots.isEmpty {
                applyMove(from: old, to: new, in: library, roots: targetRoots)
                return
            }
            if !cloudRoots.isEmpty, let oldName = Self.topLevelName(of: old, inRoots: cloudRoots) {
                let newName = Self.topLevelName(of: new, inRoots: cloudRoots)
                updateCloudOrder { Self.applyingMove($0, from: oldName, to: newName) }
            }
            updateAllLocalOrders { root, order in
                let roots = Self.normalizedRoots(for: URL(fileURLWithPath: root, isDirectory: true))
                guard let oldName = Self.topLevelName(of: old, inRoots: roots) else { return nil }
                let newName = Self.topLevelName(of: new, inRoots: roots)
                let next = Self.applyingMove(order, from: oldName, to: newName)
                return next == order ? nil : next
            }
        }
    }

    /// A folder was deleted; drop its entry so a future folder with the same
    /// name does not inherit an old slot.
    public func removed(_ url: URL, in library: URL? = nil) {
        lock.withLock {
            if let library {
                let roots = Self.normalizedRoots(for: library)
                guard let oldName = Self.topLevelName(of: url, inRoots: roots) else { return }
                let current = currentOrder(for: library)
                let next = Self.applyingMove(current, from: oldName, to: nil)
                if next != current { write(next, for: library) }
                return
            }
            if !cloudRoots.isEmpty, let oldName = Self.topLevelName(of: url, inRoots: cloudRoots) {
                updateCloudOrder { Self.applyingMove($0, from: oldName, to: nil) }
            }
            updateAllLocalOrders { root, order in
                let roots = Self.normalizedRoots(for: URL(fileURLWithPath: root, isDirectory: true))
                guard let oldName = Self.topLevelName(of: url, inRoots: roots) else { return nil }
                let next = Self.applyingMove(order, from: oldName, to: nil)
                return next == order ? nil : next
            }
        }
    }

    /// Handles `NSUbiquitousKeyValueStore.didChangeExternallyNotification`.
    /// Returns true when the shared folder order changed from what this device
    /// last saw, so the caller should refresh its folder list.
    @discardableResult
    public func changedExternally(reason: Int?) -> Bool {
        lock.withLock {
            guard store != nil else { return false }
            guard
                reason == PinCloud.serverChange
                    || reason == PinCloud.initialSyncChange
                    || reason == PinCloud.accountChange
                    || reason == nil
            else { return false }

            let remote = sharedOrder()
            // On first iCloud sync, if the server has no order yet while this
            // device migrated or dragged one locally before sync answered, push
            // it once so the user's existing order is not lost.
            if reason == PinCloud.initialSyncChange, remote.isEmpty, let cloudRoot = cloudRoots.first {
                let local = localMap()[cloudRoot] ?? []
                if !local.isEmpty {
                    store?.set(local, forKey: Self.storeKey)
                    store?.synchronize()
                    lastSeen = local
                    return false
                }
            }

            let changed = lastSeen != remote
            lastSeen = remote
            if !remote.isEmpty, let cloudRoot = cloudRoots.first {
                var map = localMap()
                if map[cloudRoot] != remote {
                    map[cloudRoot] = remote
                    defaults.set(map, forKey: localKey)
                }
            }
            return changed
        }
    }

    // MARK: - Under the lock

    private func matchesCloudLibrary(_ library: URL) -> Bool {
        guard !cloudRoots.isEmpty else { return false }
        let candidate = Self.normalizedRoots(for: library)
        return candidate.contains { cloudRoots.contains($0) }
    }

    private func currentOrder(for library: URL) -> [String] {
        if store != nil, matchesCloudLibrary(library) {
            let remote = sharedOrder()
            if !remote.isEmpty {
                lastSeen = remote
                return remote
            }
        }
        let map = localMap()
        for root in Self.normalizedRoots(for: library) {
            if let local = map[root], !local.isEmpty { return local }
        }
        return []
    }

    private func write(_ names: [String], for library: URL) {
        let key = Self.canonicalRoot(for: library)
        var map = localMap()
        if names.isEmpty {
            map.removeValue(forKey: key)
        } else {
            map[key] = names
        }
        defaults.set(map, forKey: localKey)

        if store != nil, matchesCloudLibrary(library) {
            store?.set(names, forKey: Self.storeKey)
            store?.synchronize()
            lastSeen = names
        }
    }

    private func applyMove(from old: URL, to new: URL, in library: URL, roots: [String]) {
        guard let oldName = Self.topLevelName(of: old, inRoots: roots) else { return }
        let newName = Self.topLevelName(of: new, inRoots: roots)
        let current = currentOrder(for: library)
        let next = Self.applyingMove(current, from: oldName, to: newName)
        if next != current { write(next, for: library) }
    }

    private func updateCloudOrder(_ transform: ([String]) -> [String]) {
        guard store != nil else { return }
        let current = sharedOrder()
        guard !current.isEmpty else { return }
        let next = transform(current)
        guard next != current else { return }
        store?.set(next, forKey: Self.storeKey)
        store?.synchronize()
        lastSeen = next
    }

    private func updateAllLocalOrders(_ transform: (String, [String]) -> [String]?) {
        var map = localMap()
        var dirty = false
        for (root, order) in map {
            if let next = transform(root, order) {
                map[root] = next
                dirty = true
            }
        }
        if dirty { defaults.set(map, forKey: localKey) }
    }

    private func sharedOrder() -> [String] {
        guard let raw = store?.array(forKey: Self.storeKey) else { return [] }
        return Self.uniqueNames(raw.compactMap { ($0 as? String)?.precomposedStringWithCanonicalMapping })
    }

    private func localMap() -> [String: [String]] {
        defaults.dictionary(forKey: localKey) as? [String: [String]] ?? [:]
    }

    private static func applyingMove(_ order: [String], from oldName: String, to newName: String?) -> [String] {
        guard let index = order.firstIndex(of: oldName) else { return order }
        var next = order
        if let newName {
            next[index] = newName
            return uniqueNames(next)
        } else {
            next.remove(at: index)
            return next
        }
    }

    private static func uniqueNames(_ names: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for name in names where !name.isEmpty && !name.contains("/") {
            let normalized = name.precomposedStringWithCanonicalMapping
            if seen.insert(normalized).inserted {
                result.append(normalized)
            }
        }
        return result
    }

    private static func canonicalRoot(for url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path.precomposedStringWithCanonicalMapping
    }

    private static func normalizedRoots(for url: URL) -> [String] {
        let standard = url.standardizedFileURL.path.precomposedStringWithCanonicalMapping
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL.path.precomposedStringWithCanonicalMapping
        return Array(Set([resolved, standard])).sorted()
    }

    private static func topLevelName(of url: URL, inRoots roots: [String]) -> String? {
        for candidate in [url, url.resolvingSymlinksInPath()] {
            for root in roots {
                guard let rel = PinCloud.relativePath(of: candidate, inLibrary: root) else { continue }
                let trimmed = rel.hasSuffix("/") ? String(rel.dropLast()) : rel
                guard !trimmed.isEmpty, !trimmed.contains("/") else { continue }
                return trimmed
            }
        }
        return nil
    }
}
