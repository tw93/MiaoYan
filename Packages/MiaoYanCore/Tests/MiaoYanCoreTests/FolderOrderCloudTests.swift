import XCTest

@testable import MiaoYanCore

final class FolderOrderCloudTests: XCTestCase {
    private final class MemoryStore: PinCloudStore {
        var values: [String: Any] = [:]
        func array(forKey key: String) -> [Any]? { values[key] as? [Any] }
        func set(_ value: Any?, forKey key: String) { values[key] = value }
        func synchronize() -> Bool { true }
    }

    private var suites: [String] = []

    override func tearDown() {
        for suite in suites { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        super.tearDown()
    }

    private let macRoot = URL(fileURLWithPath: "/Users/me/Library/Mobile Documents/iCloud~com~tw93~miaoyan/Documents", isDirectory: true)
    private let phoneRoot = URL(fileURLWithPath: "/private/var/mobile/Library/Mobile Documents/iCloud~com~tw93~miaoyan/Documents", isDirectory: true)

    private func makeCloud(store: PinCloudStore?, cloudRoot: URL? = nil) -> FolderOrderCloud {
        let suite = "FolderOrderCloudTests-\(UUID().uuidString)"
        suites.append(suite)
        let cloud = FolderOrderCloud(store: store, defaults: UserDefaults(suiteName: suite)!, localKey: "folderOrder")
        cloud.setCloudLibrary(cloudRoot)
        return cloud
    }

    private func folder(_ root: URL, _ name: String) -> URL {
        root.appendingPathComponent(name, isDirectory: true)
    }

    func testDefaultsToNaturalNumericOrderWhenNoCustomOrderExists() {
        let cloud = makeCloud(store: nil)
        let urls = ["10 Archive", "2 Daily", "1 Inbox", "03 Notes"].map { folder(macRoot, $0) }

        let ordered = cloud.ordered(urls, in: macRoot, url: { $0 }, name: { $0.lastPathComponent })

        XCTAssertEqual(ordered.map(\.lastPathComponent), ["1 Inbox", "2 Daily", "03 Notes", "10 Archive"])
    }

    func testCustomOrderSyncsAcrossMacAndPhonePaths() {
        let store = MemoryStore()
        let macCloud = makeCloud(store: store, cloudRoot: macRoot)
        let phoneCloud = makeCloud(store: store, cloudRoot: phoneRoot)

        macCloud.saveOrder([folder(macRoot, "Work"), folder(macRoot, "日记"), folder(macRoot, "Inbox")], in: macRoot)

        let phoneFolders = ["Inbox", "Work", "日记", "NewFolder"].map { folder(phoneRoot, $0) }
        let orderedOnPhone = phoneCloud.ordered(phoneFolders, in: phoneRoot, url: { $0 }, name: { $0.lastPathComponent })

        XCTAssertEqual(orderedOnPhone.map(\.lastPathComponent), ["Work", "日记", "Inbox", "NewFolder"])

        // Drag on iPhone reaches Mac.
        phoneCloud.saveOrder([folder(phoneRoot, "日记"), folder(phoneRoot, "Inbox"), folder(phoneRoot, "Work")], in: phoneRoot)
        XCTAssertTrue(macCloud.changedExternally(reason: PinCloud.serverChange))

        let macFolders = ["Inbox", "Work", "日记"].map { folder(macRoot, $0) }
        let orderedOnMac = macCloud.ordered(macFolders, in: macRoot, url: { $0 }, name: { $0.lastPathComponent })
        XCTAssertEqual(orderedOnMac.map(\.lastPathComponent), ["日记", "Inbox", "Work"])
    }

    func testRenamingAFolderKeepsItsSlotAndDeletingDropsIt() {
        let store = MemoryStore()
        let cloud = makeCloud(store: store, cloudRoot: macRoot)
        cloud.saveOrder([folder(macRoot, "Work"), folder(macRoot, "Daily"), folder(macRoot, "Archive")], in: macRoot)

        cloud.moved(from: folder(macRoot, "Daily"), to: folder(macRoot, "Journal"))
        XCTAssertEqual(store.array(forKey: FolderOrderCloud.storeKey) as? [String], ["Work", "Journal", "Archive"])

        // Moving inside another folder removes it from top-level order.
        cloud.moved(from: folder(macRoot, "Journal"), to: folder(macRoot, "Archive/Journal"))
        XCTAssertEqual(store.array(forKey: FolderOrderCloud.storeKey) as? [String], ["Work", "Archive"])

        // Deleting removes its slot.
        cloud.removed(folder(macRoot, "Work"))
        XCTAssertEqual(store.array(forKey: FolderOrderCloud.storeKey) as? [String], ["Archive"])
    }

    func testLegacyMacAbsolutePathsMigrateOnceWithoutOverwritingExistingCloudOrder() {
        let store = MemoryStore()
        let macCloud = makeCloud(store: store, cloudRoot: macRoot)
        let legacy = [
            folder(macRoot, "Projects").path,
            folder(macRoot, "Notes").path,
            "/tmp/UnrelatedFolder",
        ]

        macCloud.mergeLegacyAbsoluteOrderIfNeeded(legacy, in: macRoot)
        XCTAssertEqual(store.array(forKey: FolderOrderCloud.storeKey) as? [String], ["Projects", "Notes"])

        // Second device with a different legacy list does not overwrite the synced order.
        let secondMac = makeCloud(store: store, cloudRoot: macRoot)
        secondMac.mergeLegacyAbsoluteOrderIfNeeded([folder(macRoot, "Notes").path, folder(macRoot, "Projects").path], in: macRoot)
        XCTAssertEqual(store.array(forKey: FolderOrderCloud.storeKey) as? [String], ["Projects", "Notes"])
    }

    func testExternalLibraryUsesLocalFallbackWithoutPollutingICloudStore() {
        let store = MemoryStore()
        let cloud = makeCloud(store: store, cloudRoot: macRoot)
        let external = URL(fileURLWithPath: "/Users/me/Dropbox/MyNotes", isDirectory: true)

        cloud.saveOrder([folder(external, "Beta"), folder(external, "Alpha")], in: external)

        XCTAssertNil(store.array(forKey: FolderOrderCloud.storeKey), "external libraries never write into iCloud KVS")
        let ordered = cloud.ordered([folder(external, "Alpha"), folder(external, "Beta")], in: external, url: { $0 }, name: { $0.lastPathComponent })
        XCTAssertEqual(ordered.map(\.lastPathComponent), ["Beta", "Alpha"])
    }

    func testInitialSyncPushesLocalOrderWhenServerIsEmpty() {
        let store = MemoryStore()
        let cloud = makeCloud(store: store, cloudRoot: macRoot)
        // Simulate local order written before iCloud initial sync arrived.
        cloud.saveOrder([folder(macRoot, "Zeta"), folder(macRoot, "Alpha")], in: macRoot)
        store.values.removeAll()

        XCTAssertFalse(cloud.changedExternally(reason: PinCloud.initialSyncChange))
        XCTAssertEqual(store.array(forKey: FolderOrderCloud.storeKey) as? [String], ["Zeta", "Alpha"])
    }
}
