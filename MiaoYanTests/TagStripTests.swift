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
}
