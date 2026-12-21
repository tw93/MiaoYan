import XCTest

@testable import MiaoYan

/// A disk change to a note outside the listed folder must leave the list
/// alone: reloading the whole table for it dropped the selection every time
/// iCloud touched a note in another folder.
final class NotesTableReloadTests: XCTestCase {
    private final class CountingTable: NotesTableView {
        var fullReloads = 0
        override func reloadData() {
            fullReloads += 1
            super.reloadData()
        }
    }

    @MainActor
    func testReloadingAnUnlistedNoteLeavesTheTableAlone() {
        let base = URL(fileURLWithPath: "/tmp/miaoyan-reload-\(UUID().uuidString)")
        let project = Project(url: base, label: "reload", isRoot: true)
        let listed = Note(url: base.appendingPathComponent("listed.md"), with: project)
        let elsewhere = Note(url: base.appendingPathComponent("elsewhere.md"), with: project)
        let table = CountingTable(frame: .zero)
        table.noteList = [listed]
        table.fullReloads = 0

        table.reloadRow(note: elsewhere)

        XCTAssertEqual(table.fullReloads, 0)
    }

    @MainActor
    func testTitleSortUsesNaturalNumericOrderAndResortsImmediatelyOnRenameAndInsert() {
        let originalSort = UserDefaultsManagement.sort
        let originalDirection = UserDefaultsManagement.sortDirection
        defer {
            UserDefaultsManagement.sort = originalSort
            UserDefaultsManagement.sortDirection = originalDirection
        }
        UserDefaultsManagement.sort = .title
        UserDefaultsManagement.sortDirection = false  // ascending

        let base = URL(fileURLWithPath: "/tmp/miaoyan-title-sort-\(UUID().uuidString)")
        let project = Project(url: base, label: "sort", isRoot: true)
        let n1 = Note(url: base.appendingPathComponent("1 Intro.md"), with: project)
        let n2 = Note(url: base.appendingPathComponent("2 Plan.md"), with: project)
        let n10 = Note(url: base.appendingPathComponent("10 Wrap.md"), with: project)
        let untitled = Note(url: base.appendingPathComponent("Untitled.md"), with: project)

        let storage = Storage(loadsLibrary: false)
        storage.noteList = storage.sortNotes(noteList: [n10, n2, n1, untitled], filter: "")
        XCTAssertEqual(
            storage.noteList.map(\.title),
            ["1 Intro", "2 Plan", "10 Wrap", "Untitled"],
            "natural numeric sort places 2 before 10"
        )

        let table = CountingTable(frame: .zero)
        table.noteList = storage.noteList

        // Renaming Untitled -> "3 Draft" must immediately move it between "2 Plan" and "10 Wrap".
        untitled.url = base.appendingPathComponent("3 Draft.md")
        untitled.title = "3 Draft"
        table.refreshRowAfterTitleChange(note: untitled, storage: storage, filter: "")
        XCTAssertEqual(table.noteList.map(\.title), ["1 Intro", "2 Plan", "3 Draft", "10 Wrap"])
        XCTAssertEqual(storage.noteList.map(\.title), ["1 Intro", "2 Plan", "3 Draft", "10 Wrap"])

        // Inserting a new note "02b Extra" must compute its sorted slot, not index 0.
        let inserted = Note(url: base.appendingPathComponent("2b Extra.md"), with: project)
        let insertionIndex = table.sortedInsertionIndex(for: inserted, in: table.noteList, storage: storage, filter: "")
        XCTAssertEqual(insertionIndex, 2)
    }
}
