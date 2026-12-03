import MiaoYanCore
import XCTest

@testable import MiaoYan

/// Conflict backups live in a hidden folder inside the storage root, where
/// the file watcher sees them; it must skip them rather than report each one
/// as a missing note.
final class ConflictBackupPathTests: XCTestCase {
    @MainActor
    func testRecognizesBackupsAndLeavesNotesAlone() {
        let root = URL(fileURLWithPath: "/Users/me/Notes")
        XCTAssertTrue(FileSystemEventManager.isConflictBackup(root.appendingPathComponent(".miaoyan-conflicts/Work-Plan-2026-10-11T15-05-39Z.md")))
        XCTAssertFalse(FileSystemEventManager.isConflictBackup(root.appendingPathComponent("Work/Plan.md")))
        XCTAssertFalse(FileSystemEventManager.isConflictBackup(root.appendingPathComponent("Work/miaoyan-conflicts.md")))
    }

    @MainActor
    func testConflictSnapshotRecordsVersionForVisualDiff() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ConflictSnapshotTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let noteURL = dir.appendingPathComponent("SyncNote.md")
        try "# Sync\nRemote line".write(to: noteURL, atomically: true, encoding: .utf8)
        let project = Project(url: dir)
        let note = Note(url: noteURL, with: project)

        AppEnvironment.current.versionManager.saveConflictSnapshot(
            for: noteURL, text: "# Sync\nMy unsaved typing"
        )
        AppEnvironment.current.versionManager.waitForPendingWork()

        let versions = AppEnvironment.current.versionManager.versions(for: note)
        XCTAssertEqual(versions.count, 1)
        let savedText = try String(contentsOf: versions[0].url, encoding: .utf8)
        XCTAssertEqual(savedText, "# Sync\nMy unsaved typing")
        let diff = try XCTUnwrap(
            VersionChanges.between(older: savedText, newer: "# Sync\nRemote line")
        )
        XCTAssertEqual(diff.added, 1)
        XCTAssertEqual(diff.removed, 1)
    }

    @MainActor
    func testMacHandoffCoordinatorEncodesRelativePathAndTitle() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacHandoffTests-\(UUID().uuidString)", isDirectory: true)
        let folder = root.appendingPathComponent("Journal", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let noteURL = folder.appendingPathComponent("Morning.md")
        try "# Morning".write(to: noteURL, atomically: true, encoding: .utf8)
        let project = Project(url: folder)
        let note = Note(url: noteURL, with: project)

        let activity = try XCTUnwrap(
            MacHandoffCoordinator.shared.makeActivity(
                for: note, storageRoot: root, bodyLine: 12, isEditing: true
            )
        )
        XCTAssertEqual(activity.activityType, HandoffPayload.activityType)
        XCTAssertTrue(activity.isEligibleForHandoff)
        let decoded = try XCTUnwrap(HandoffPayload(userInfo: activity.userInfo))
        XCTAssertEqual(decoded.relativePath, "Journal/Morning.md")
        XCTAssertEqual(decoded.title, "Morning")
        XCTAssertEqual(decoded.bodyLine, 12)
        XCTAssertTrue(decoded.isEditing)

        // A note in another library folder has no path the other device can
        // follow; the bare file name opened whichever `Morning.md` sat at
        // the other device's library root.
        let elsewhere = FileManager.default.temporaryDirectory.appendingPathComponent("HandoffElsewhere-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: elsewhere) }
        let other = Note(url: elsewhere.appendingPathComponent("Morning.md"), with: Project(url: elsewhere, isRoot: true))
        XCTAssertNil(MacHandoffCoordinator.shared.makeActivity(for: other, storageRoot: root))
    }

    /// A Handoff for a file the list has not loaded opened the first listed
    /// note of the same title, which can be another note; it opens the file,
    /// and a title alone picks a note only when one note has it.
    @MainActor
    func testAHandoffOpensItsOwnFileAndAnAmbiguousTitleNone() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("HandoffMatch-\(UUID().uuidString)", isDirectory: true)
        let folderA = root.appendingPathComponent("A", isDirectory: true)
        let folderB = root.appendingPathComponent("B", isDirectory: true)
        try FileManager.default.createDirectory(at: folderA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folderB, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let urlA = folderA.appendingPathComponent("Weekly.md")
        let urlB = folderB.appendingPathComponent("Weekly.md")
        try "First".write(to: urlA, atomically: true, encoding: .utf8)
        try "Second".write(to: urlB, atomically: true, encoding: .utf8)
        let listed = Note(url: urlA, with: Project(url: folderA))
        let unlisted = Note(url: urlB, with: Project(url: folderB))

        let opened = AppDelegate.handoffNote(title: "Weekly", at: urlB, in: [listed]) { $0 == urlB ? unlisted : nil }
        XCTAssertTrue(opened === unlisted, "the file itself, not the listed note of its title")
        XCTAssertTrue(AppDelegate.handoffNote(title: "Weekly", at: urlA, in: [listed]) { _ in nil } === listed)
        XCTAssertTrue(AppDelegate.handoffNote(title: "weekly", at: nil, in: [listed]) { _ in nil } === listed, "one note has the title")
        XCTAssertNil(AppDelegate.handoffNote(title: "Weekly", at: nil, in: [listed, unlisted]) { _ in nil }, "two notes share it")
    }

    @MainActor
    func testHandoffResolvesNestedFolderRowAndPreservesPayloadAcrossWillSave() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("HandoffFolder-\(UUID().uuidString)", isDirectory: true)
        let work = root.appendingPathComponent("Work", isDirectory: true)
        let year = work.appendingPathComponent("2026", isDirectory: true)
        try FileManager.default.createDirectory(at: year, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let noteURL = year.appendingPathComponent("OKR.md")
        try "# OKR\nBody".write(to: noteURL, atomically: true, encoding: .utf8)
        let workProject = Project(url: work, label: "Work")
        let yearProject = Project(url: year, label: "2026", parent: workProject)
        let nestedNote = Note(url: noteURL, with: yearProject)

        let outlineView = SidebarProjectView(frame: NSRect(x: 0, y: 0, width: 200, height: 300))
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("sidebar"))
        outlineView.addTableColumn(column)
        outlineView.outlineTableColumn = column
        outlineView.dataSource = outlineView
        outlineView.sidebarItems = [
            SidebarItem(name: "MiaoYan", type: .Brand),
            SidebarItem(name: "All Notes", type: .All),
            SidebarItem(name: "Work", project: workProject, type: .Category),
        ]
        outlineView.reloadData()

        let resolvedRow = try XCTUnwrap(AppDelegate.resolveSidebarRow(for: nestedNote, in: outlineView))
        let selectedItem = try XCTUnwrap(outlineView.item(atRow: resolvedRow) as? SidebarItem)
        XCTAssertEqual(selectedItem.project?.url.path, yearProject.url.path)

        let rootProject = Project(url: root, label: "Root", isRoot: true)
        let rootNoteURL = root.appendingPathComponent("Welcome.md")
        try "# Welcome".write(to: rootNoteURL, atomically: true, encoding: .utf8)
        let rootNote = Note(url: rootNoteURL, with: rootProject)
        let rootRow = try XCTUnwrap(AppDelegate.resolveSidebarRow(for: rootNote, in: outlineView))
        let rootItem = try XCTUnwrap(outlineView.item(atRow: rootRow) as? SidebarItem)
        XCTAssertEqual(rootItem.type, .All)

        let activity = try XCTUnwrap(
            MacHandoffCoordinator.shared.makeActivity(for: nestedNote, storageRoot: root, bodyLine: 5, isEditing: false)
        )
        XCTAssertEqual(HandoffPayload(userInfo: activity.userInfo)?.relativePath, "Work/2026/OKR.md")
        activity.userInfo = [:]
        MacHandoffCoordinator.shared.userActivityWillSave(activity)
        let restored = try XCTUnwrap(HandoffPayload(userInfo: activity.userInfo))
        XCTAssertEqual(restored.relativePath, "Work/2026/OKR.md")
        XCTAssertEqual(restored.bodyLine, 5)

        let repoRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let storyboard = try String(
            contentsOf: repoRoot.appendingPathComponent("Resources/Localization/Base.lproj/Main.storyboard"),
            encoding: .utf8
        )
        XCTAssertTrue(storyboard.contains("visibleAtLaunch=\"NO\" frameAutosaveName=\"MainWindow\""))
    }
}
