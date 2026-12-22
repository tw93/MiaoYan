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

    /// A rename or a row refresh used to mark the open note's body unread, so
    /// the next load put the file over text typed since and saved it back.
    @MainActor
    func testRefreshingARowKeepsTheTextTypedAfterwards() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("MiaoYanRow-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let project = Project(url: base, label: "row", isRoot: true)
        for refresh in ["row", "title", "folder"] {
            let url = base.appendingPathComponent("\(refresh).md")
            try "old".write(to: url, atomically: true, encoding: .utf8)
            let note = Note(url: url, with: project)
            note.load()
            let table = CountingTable(frame: .zero)
            table.noteList = [note]

            switch refresh {
            case "row": table.reloadRow(note: note)
            case "title": table.refreshRowAfterTitleChange(note: note, storage: Storage(loadsLibrary: false), filter: "")
            default: note.invalidateCache()
            }
            if refresh != "folder" { XCTAssertTrue(note.isContentLoaded, refresh) }
            note.save(attributed: NSAttributedString(string: "old and new"))
            await note.loadAsync()
            note.load()
            XCTAssertEqual(note.content.string, "old and new", refresh)
            XCTAssertTrue(note.flushPendingSave(globalStorage: false))
            XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "old and new", refresh)
        }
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

    private final class CountingStorage: Storage {
        var sorts = 0
        override func sortNotes(noteList: [Note], filter: String, project: Project? = nil, operation: Operation? = nil) -> [Note] {
            sorts += 1
            return super.sortNotes(noteList: noteList, filter: filter, project: project, operation: operation)
        }
    }

    /// A rename sorted the whole library once per list it is in, and every
    /// arriving file sorted the shown list again to find one row.
    @MainActor
    func testARenameSortsOnceAndArrivalsTakeTheirPlacesInOnePass() {
        let original = (UserDefaultsManagement.sort, UserDefaultsManagement.sortDirection)
        defer { (UserDefaultsManagement.sort, UserDefaultsManagement.sortDirection) = original }
        UserDefaultsManagement.sort = .title
        UserDefaultsManagement.sortDirection = false
        let base = URL(fileURLWithPath: "/tmp/miaoyan-one-sort-\(UUID().uuidString)")
        let project = Project(url: base, label: "sort", isRoot: true)
        func note(_ title: String) -> Note { Note(url: base.appendingPathComponent("\(title).md"), with: project) }
        let storage = CountingStorage(loadsLibrary: false)
        let renamed = note("Zoo")
        storage.noteList = ["Ant", "Bee", "Cat", "Dog"].map(note) + [renamed]
        let table = CountingTable(frame: .zero)
        table.noteList = storage.noteList

        renamed.url = base.appendingPathComponent("Bird.md")
        renamed.title = "Bird"
        table.refreshRowAfterTitleChange(note: renamed, storage: storage)
        XCTAssertEqual(storage.sorts, 1)
        for list in [table.noteList, storage.noteList] {
            XCTAssertEqual(list.map(\.title), ["Ant", "Bee", "Bird", "Cat", "Dog"])
        }

        let pinned = note("Yak")
        pinned.isPinned = true
        let arrivals = ["Eel", "Bee", "Aardvark"].map(note) + [pinned]
        let inserted = storage.inserting(arrivals, into: table.noteList, filter: "")
        XCTAssertEqual(storage.sorts, 1)
        XCTAssertEqual(inserted.list.map(\.title), ["Yak", "Aardvark", "Ant", "Bee", "Bee", "Bird", "Cat", "Dog", "Eel"])
        XCTAssertEqual(inserted.rows, IndexSet([0, 1, 4, 8]))
        XCTAssertTrue(inserted.list[4] === arrivals[1], "equals keep the order they came in")
        XCTAssertEqual(inserted.list.map(\.title), storage.sortNotes(noteList: table.noteList + arrivals, filter: "").map(\.title))
        XCTAssertEqual(storage.inserting([note("Fox")], into: [], filter: "").rows, [0])
    }
}
