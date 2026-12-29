import AppKit
import XCTest

@testable import MiaoYan

final class TagStripTests: XCTestCase {
    private func write(_ text: String, to name: String, in folder: URL, modified: Date) throws -> LibraryTags.File {
        let url = folder.appendingPathComponent(name + ".md")
        try text.write(to: url, atomically: true, encoding: .utf8)
        return LibraryTags.File(url: url, modified: modified)
    }

    /// Every focus asks again, so a note is read only when it changed, and
    /// one that is only online is never read and keeps what it had.
    func testANoteIsReadAgainOnlyWhenItChanged() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("TagStripTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let old = Date(timeIntervalSinceNow: -100)
        let first = try write("---\ntags: [work]\n---\nwords #plan", to: "One", in: folder, modified: old)
        let second = try write("#work", to: "Two", in: folder, modified: old)
        let tags = LibraryTags()
        var ranked = await tags.ranked([first, second])
        XCTAssertEqual(ranked, ["work", "plan"], "the most used first")
        ranked = await tags.ranked([first, second])
        var reads = await tags.reads
        XCTAssertEqual(reads, 2)

        let changed = try write("#home", to: "Two", in: folder, modified: Date())
        ranked = await tags.ranked([first, changed], isOnlineOnly: { _ in true })
        reads = await tags.reads
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(ranked, ["work", "plan"])
        ranked = await tags.ranked([first, changed])
        XCTAssertEqual(ranked, ["home", "plan", "work"])
    }

    func testTheTextDecidesWhichTagsAreOffered() {
        let all = ["work", "travel", "food/ramen", "旅行"]
        XCTAssertEqual(LibraryTags.matching("", in: all), all)
        XCTAssertEqual(LibraryTags.matching("#", in: all), all)
        XCTAssertEqual(LibraryTags.matching("#T", in: all), ["travel"])
        XCTAssertEqual(LibraryTags.matching("#ra", in: all), ["food/ramen"])
        XCTAssertEqual(LibraryTags.matching("#旅", in: all), ["旅行"])
        XCTAssertEqual(LibraryTags.matching("#work", in: all), [], "already written")
        XCTAssertNil(LibraryTags.matching("work", in: all))
        XCTAssertNil(LibraryTags.matching("#work plan", in: all))
    }

    /// Two rows at most, nothing past the edge, and the list starts under
    /// them, or the first result would be hidden while a tag is typed.
    @MainActor
    func testTheStripKeepsToTwoRowsAndTheListStartsUnderIt() throws {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 250, height: 400))
        let field = NSView()
        let list = NSView()
        for view in [field, list] {
            view.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(view)
        }
        NSLayoutConstraint.activate([
            field.topAnchor.constraint(equalTo: container.topAnchor), field.heightAnchor.constraint(equalToConstant: 30),
            field.leadingAnchor.constraint(equalTo: container.leadingAnchor), field.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            list.topAnchor.constraint(equalTo: field.bottomAnchor), list.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            list.leadingAnchor.constraint(equalTo: container.leadingAnchor), list.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        ])
        let strip = TagStripView(frame: .zero)
        strip.install(under: field, above: list)
        func settle() {
            for _ in 0..<3 { container.layoutSubtreeIfNeeded() }
        }
        settle()
        XCTAssertEqual(list.frame.height, 370)

        strip.show(["a-remarkably-long-tag-name-that-cannot-fit-in-the-narrow-column"] + (1...20).map { "tag\($0)" })
        settle()
        let shown = strip.subviews.filter { !$0.isHidden }
        XCTAssertEqual(Set(shown.map(\.frame.minY)).count, 2)
        XCTAssertLessThan(strip.shownTags.count, 21)
        for chip in shown { XCTAssertLessThanOrEqual(chip.frame.maxX, 237) }
        XCTAssertGreaterThan(strip.frame.height, 60)
        XCTAssertEqual(list.frame.maxY, strip.frame.minY, accuracy: 0.5)

        strip.show([])
        settle()
        XCTAssertTrue(strip.isHidden)
        XCTAssertEqual(list.frame.height, 370)
    }

    @MainActor
    func testTheWindowsFieldHoldsTheStrip() throws {
        let controller = try XCTUnwrap(AppContext.shared.viewController)
        let search = try XCTUnwrap(controller.search)
        XCTAssertNotNil(search.tagStrip.superview)
        XCTAssertTrue(search.tagStrip.isHidden || search.hasFocus())
        XCTAssertNotNil(search.tagStrip.onChoose)
    }

    /// Inside a folder a chosen tag found every note with it and the same tag
    /// typed only the folder's, as did a chosen one once the list refreshed.
    @MainActor
    func testATagTypedInAFolderFindsWhatAChosenOneDoes() async throws {
        let controller = try XCTUnwrap(AppContext.shared.viewController)
        let sidebar = try XCTUnwrap(controller.storageOutlineView)
        let search = try XCTUnwrap(controller.search)
        let storage = controller.storage
        let root = try XCTUnwrap(storage.getRootProject())
        let selected = sidebar.selectedRowIndexes
        var folders: [Project] = []
        var notes: [Note] = []
        for name in ["TagHere", "TagThere"] {
            let url = root.url.appendingPathComponent("\(name)-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            let folder = Project(url: url, label: name, parent: root)
            _ = storage.add(project: folder)
            folders.append(folder)
            let file = url.appendingPathComponent("\(name).md")
            try "words #strandtag".write(to: file, atomically: true, encoding: .utf8)
            let note = Note(url: file, with: folder)
            note.load()
            storage.add(note)
            notes.append(note)
        }
        sidebar.reloadSidebar()
        defer {
            search.stringValue = ""
            for note in notes { storage.removeBy(note: note) }
            for folder in folders {
                storage.removeBy(project: folder)
                try? FileManager.default.removeItem(at: folder.url)
            }
            sidebar.reloadSidebar()
            sidebar.selectRowIndexes(selected, byExtendingSelection: false)
        }
        let row = try XCTUnwrap(sidebar.rowForSidebarSelection(type: .Category, projectURL: folders[0].url, name: nil))
        sidebar.selectRowIndexes([row], byExtendingSelection: false)

        @MainActor func listed(_ count: Int, _ step: String) async throws {
            let deadline = Date().addingTimeInterval(3)
            func titles() -> [String] { controller.notesTableView.noteList.map(\.title).sorted() }
            while Date() < deadline, titles().count != count { try await Task.sleep(nanoseconds: 25_000_000) }
            try await Task.sleep(nanoseconds: 100_000_000)
            XCTAssertEqual(titles(), Array(["TagHere", "TagThere"].prefix(count)), step)
        }
        @MainActor func type(_ text: String) {
            search.stringValue = text
            search.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: search))
        }
        try await listed(1, "the folder's own")
        type("#strandtag")
        try await listed(2, "typed")
        XCTAssertTrue(controller.isFit(note: notes[1], shouldLoadMain: true), "one moved to another folder stays listed")
        type("words")
        try await listed(1, "other words stay in the folder")
        search.choose(tag: "strandtag")
        try await listed(2, "chosen")
        controller.updateTable()
        try await listed(2, "after a refresh")
        XCTAssertEqual(controller.getSidebarProject()?.url, folders[0].url, "the folder stays selected")
        type("")
        try await listed(1, "the folder again")
    }

    /// A tag typed while the Trash is open is about what was thrown away.
    @MainActor
    func testATagTypedInTheTrashStaysInTheTrash() async throws {
        let controller = try XCTUnwrap(AppContext.shared.viewController)
        let sidebar = try XCTUnwrap(controller.storageOutlineView)
        let search = try XCTUnwrap(controller.search)
        let storage = controller.storage
        let root = try XCTUnwrap(storage.getRootProject())
        let trash = try XCTUnwrap(storage.getDefaultTrash())
        let selected = sidebar.selectedRowIndexes
        let notes = try [(root, "TagKept"), (trash, "TagThrown")].map { project, name in
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(name)-\(UUID().uuidString).md")
            try "words #strandtrash".write(to: file, atomically: true, encoding: .utf8)
            let note = Note(url: file, with: project)
            note.load()
            storage.add(note)
            return note
        }
        sidebar.reloadSidebar()
        defer {
            search.stringValue = ""
            for note in notes {
                storage.removeBy(note: note)
                try? FileManager.default.removeItem(at: note.url)
            }
            sidebar.reloadSidebar()
            sidebar.selectRowIndexes(selected, byExtendingSelection: false)
        }
        let row = try XCTUnwrap((0..<sidebar.numberOfRows).first { (sidebar.item(atRow: $0) as? SidebarItem)?.type == .Trash })
        sidebar.selectRowIndexes([row], byExtendingSelection: false)
        @MainActor func listed(_ step: String) async throws {
            let deadline = Date().addingTimeInterval(3)
            while Date() < deadline, controller.notesTableView.noteList != [notes[1]] { try await Task.sleep(nanoseconds: 25_000_000) }
            try await Task.sleep(nanoseconds: 100_000_000)
            XCTAssertEqual(controller.notesTableView.noteList, [notes[1]], step)
        }
        search.stringValue = "#strandtrash"
        search.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: search))
        try await listed("typed")
        XCTAssertFalse(controller.isFit(note: notes[0], shouldLoadMain: true), "a note of the library is not in the Trash")
        controller.updateTable()
        try await listed("after a refresh")
    }
}
