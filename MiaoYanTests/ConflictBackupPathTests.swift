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
    }

    @MainActor
    func testFocusModeDimsSurroundingParagraphsViaLayoutTemporaryAttributes() throws {
        let prevFocus = UserDefaultsManagement.focusMode
        defer { UserDefaultsManagement.focusMode = prevFocus }

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("FocusModeTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let noteURL = dir.appendingPathComponent("Focus.md")
        let body = "First paragraph.\n\nSecond paragraph.\n\nThird paragraph."
        try body.write(to: noteURL, atomically: true, encoding: .utf8)
        let note = Note(url: noteURL, with: Project(url: dir))
        note.content = NSMutableAttributedString(string: body)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 320),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let editor = EditTextView(frame: NSRect(x: 0, y: 0, width: 480, height: 320))
        window.contentView = editor
        editor.publishStorage(NSAttributedString(string: body), owner: note)

        UserDefaultsManagement.focusMode = true
        let secondStart = (body as NSString).range(of: "Second").location
        editor.setSelectedRange(NSRange(location: secondStart, length: 0))
        editor.applyFocusModeTemporaryAttributes()

        let manager = try XCTUnwrap(editor.layoutManager)
        XCTAssertNotNil(manager.temporaryAttribute(.foregroundColor, atCharacterIndex: 0, effectiveRange: nil))
        XCTAssertNil(manager.temporaryAttribute(.foregroundColor, atCharacterIndex: secondStart, effectiveRange: nil))
        let thirdStart = (body as NSString).range(of: "Third").location
        XCTAssertNotNil(manager.temporaryAttribute(.foregroundColor, atCharacterIndex: thirdStart, effectiveRange: nil))
        XCTAssertEqual(editor.string, body)

        UserDefaultsManagement.focusMode = false
        editor.applyFocusModeTemporaryAttributes()
        XCTAssertNil(manager.temporaryAttribute(.foregroundColor, atCharacterIndex: 0, effectiveRange: nil))
    }

    @MainActor
    func testQuickNoteResolvesTitleAndReferenceWindowTracksNote() throws {
        defer { ReferenceNoteWindowController.closeAllForTesting() }

        XCTAssertEqual(
            QuickNoteWindowController.resolvedTitle(
                explicitTitle: "",
                markdownBody: "\n## Capture Idea: Ship V4\nDetails"
            ),
            "Capture Idea- Ship V4"
        )
        XCTAssertEqual(
            QuickNoteWindowController.resolvedTitle(
                explicitTitle: "Custom Name",
                markdownBody: "# Ignored"
            ),
            "Custom Name"
        )

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("RefWinTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let noteURL = dir.appendingPathComponent("Reference.md")
        try "---\ntags: [ref]\n---\n# Clean Body".write(to: noteURL, atomically: true, encoding: .utf8)
        let note = Note(url: noteURL, with: Project(url: dir))
        note.load()

        ReferenceNoteWindowController.open(note: note)
        XCTAssertEqual(ReferenceNoteWindowController.openCount, 1)
        ReferenceNoteWindowController.closeAllForTesting()
        XCTAssertEqual(ReferenceNoteWindowController.openCount, 0)
    }
}
