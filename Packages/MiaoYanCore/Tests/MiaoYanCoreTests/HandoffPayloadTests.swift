import Foundation
import MiaoYanCore
import XCTest

final class HandoffPayloadTests: XCTestCase {
    func testRoundTripsUserInfoAndClampsNegativeLine() {
        let payload = HandoffPayload(relativePath: "Work/Roadmap.md", title: "Roadmap", bodyLine: -4, isEditing: true)
        XCTAssertEqual(payload.bodyLine, 0)
        let decoded = HandoffPayload(userInfo: payload.userInfo)
        XCTAssertEqual(
            decoded,
            HandoffPayload(relativePath: "Work/Roadmap.md", title: "Roadmap", bodyLine: 0, isEditing: true)
        )
    }

    func testRejectsPathTraversalPayloads() {
        XCTAssertNil(HandoffPayload(userInfo: ["relativePath": "../Secrets.md", "title": "Secrets"]))
        XCTAssertNil(HandoffPayload(userInfo: ["relativePath": "/etc/passwd", "title": "passwd"]))
        XCTAssertFalse(HandoffPayload.isSafeRelativePath("Work/../../outside.md"))
        XCTAssertTrue(HandoffPayload.isSafeRelativePath("Work/Notes 2026/Plan.md"))
    }

    func testComputesAndResolvesRelativePathIncludingICloudPlaceholder() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("HandoffPayloadTests-\(UUID().uuidString)", isDirectory: true)
        let sub = root.appendingPathComponent("Work", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let note = sub.appendingPathComponent("Ideas.md")
        try "# Ideas".write(to: note, atomically: true, encoding: .utf8)
        XCTAssertEqual(HandoffPayload.relativePath(of: note, under: root), "Work/Ideas.md")
        XCTAssertEqual(
            HandoffPayload.resolveNoteURL(relativePath: "Work/Ideas.md", under: root)?.lastPathComponent,
            "Ideas.md"
        )

        let placeholder = sub.appendingPathComponent(".CloudOnly.md.icloud")
        try Data().write(to: placeholder)
        let logicalCloudNote = sub.appendingPathComponent("CloudOnly.md")
        XCTAssertEqual(HandoffPayload.relativePath(of: placeholder, under: root), "Work/CloudOnly.md")
        XCTAssertEqual(
            HandoffPayload.resolveNoteURL(relativePath: "Work/CloudOnly.md", under: root)?.path,
            logicalCloudNote.resolvingSymlinksInPath().standardizedFileURL.path
        )
    }
}
