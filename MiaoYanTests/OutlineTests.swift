import AppKit
import MiaoYanCore
import XCTest

@testable import MiaoYan

/// The table of contents docked beside the text (#598).
final class OutlineTests: XCTestCase {
    /// The app the tests run in, with its window at a width of the test's own.
    @MainActor
    private func withOutline(_ body: (ViewController, OutlineController, NSWindow) throws -> Void) throws {
        let controller = try XCTUnwrap(AppContext.shared.viewController)
        let window = try XCTUnwrap(controller.view.window)
        let outline = controller.outline
        let frame = window.frame
        let wasOpen = outline.isOpen
        let wasDocked = outline.prefersDocked
        defer {
            outline.close()
            UserDefaultsManagement.isOutlineOpen = wasOpen
            UserDefaultsManagement.prefersDockedOutline = wasDocked
            window.setFrame(frame, display: false)
        }
        // The last run's column may still be open.
        outline.close()
        try body(controller, outline, window)
    }

    @MainActor
    private func setEditorWidth(_ width: CGFloat, _ controller: ViewController, _ window: NSWindow) throws {
        let container = try XCTUnwrap(controller.outline.pane.superview)
        for _ in 0..<3 {
            var size = window.contentLayoutRect.size
            size.width += width - container.bounds.width
            window.setContentSize(size)
            window.layoutIfNeeded()
        }
        guard abs(container.bounds.width - width) < 1 else { throw XCTSkip("the window cannot take this width here") }
    }

    /// The column takes its width from the text, gives way before the text is
    /// too narrow to read, and comes back with the room.
    @MainActor
    func testTheColumnTakesItsOwnWidthAndGivesWay() throws {
        try withOutline { controller, outline, window in
            guard !controller.sessionPreviewMode, !controller.sessionSplitMode else { throw XCTSkip("the app opened in another mode") }
            let split = try XCTUnwrap(controller.editorContentSplitView)
            try setEditorWidth(800, controller, window)
            XCTAssertEqual(split.frame.width, 800, accuracy: 1)

            outline.toggle()
            window.layoutIfNeeded()
            XCTAssertTrue(outline.isShown)
            XCTAssertEqual(split.frame.width, 800 - OutlineController.paneWidth, accuracy: 1)
            XCTAssertEqual(outline.pane.frame.minX, split.frame.maxX, accuracy: 1, "nothing is covered")
            XCTAssertLessThanOrEqual(controller.titleBarView.frame.maxX, outline.pane.frame.minX)

            try setEditorWidth(600, controller, window)
            XCTAssertFalse(outline.isShown, "the text would have 380 points")
            XCTAssertTrue(outline.isOpen, "still wanted")
            XCTAssertEqual(split.frame.width, 600, accuracy: 1)

            try setEditorWidth(800, controller, window)
            XCTAssertTrue(outline.isShown)
            outline.toggle()
            window.layoutIfNeeded()
            XCTAssertFalse(outline.isOpen)
            XCTAssertTrue(outline.prefersDocked, "Command-5 brings back the form used last")
            XCTAssertEqual(split.frame.width, 800, accuracy: 1)
        }
    }

    /// A window zoomed or tiled takes its new width in one step, and the text
    /// kept the old one: a blank where the column had been, or the column
    /// over the text, until the window was resized again.
    @MainActor
    func testTheTextTakesItsWidthWhenTheWindowChangesInOneStep() throws {
        try withOutline { controller, outline, window in
            guard !controller.sessionPreviewMode, !controller.sessionSplitMode else { throw XCTSkip("the app opened in another mode") }
            let split = try XCTUnwrap(controller.editorContentSplitView)
            let container = try XCTUnwrap(outline.pane.superview)
            try setEditorWidth(800, controller, window)
            outline.toggle()
            for width: CGFloat in [600, 800, 600, 800] {
                var size = window.contentLayoutRect.size
                size.width += width - container.bounds.width
                window.setContentSize(size)
                window.layoutIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
                guard abs(container.bounds.width - width) < 1 else { throw XCTSkip("the window cannot take this width here") }
                XCTAssertEqual(outline.isShown, width == 800)
                XCTAssertEqual(split.frame.width, width == 800 ? 800 - OutlineController.paneWidth : 600, accuracy: 1)
            }
        }
    }

    @MainActor
    private static func page() -> MPreviewView {
        let project = Project(url: FileManager.default.temporaryDirectory, label: "Page")
        return MPreviewView(frame: .zero, note: Note(url: project.url.appendingPathComponent("page.md"), with: project), closure: {})
    }

    /// A page built while the column was open (a new note, a relaunch) did not
    /// know of it and drew the panel over the text as well.
    @MainActor
    func testAPageBuiltBesideTheColumnKnowsOfIt() throws {
        try withOutline { controller, outline, window in
            guard !controller.sessionPreviewMode, !controller.sessionSplitMode else { throw XCTSkip("the app opened in another mode") }
            try setEditorWidth(800, controller, window)
            outline.dock()
            XCTAssertTrue(outline.isShown)
            controller.editArea.markdownView?.removeFromSuperview()
            controller.editArea.markdownView = Self.page()
            controller.preparePreviewContainer(hidden: true)
            let page = try XCTUnwrap(controller.editArea.markdownView)
            XCTAssertTrue(page.isOutlineDocked)
            outline.close()
            XCTAssertFalse(page.isOutlineDocked)
        }
    }

    /// Slides have no column, and docking there opened one after they closed.
    @MainActor
    func testTheColumnIsNotDockedFromAPresentation() throws {
        try withOutline { controller, outline, window in
            guard !controller.sessionPreviewMode, !controller.sessionSplitMode else { throw XCTSkip("the app opened in another mode") }
            try setEditorWidth(800, controller, window)
            controller.editArea.markdownView = Self.page()
            controller.preparePreviewContainer(hidden: true)
            let wasPresenting = controller.sessionPresentationMode
            defer {
                controller.sessionPresentationMode = wasPresenting
                outline.refresh()
            }
            controller.sessionPresentationMode = true
            outline.refresh()
            XCTAssertEqual(controller.editArea.markdownView?.canDockOutline, false, "the button is still offered")
            outline.dock()
            XCTAssertFalse(outline.isOpen)
        }
    }

    /// Quick Open changed the page in the middle of an export, whose file was
    /// already named after the first note.
    @MainActor
    func testNoOtherNoteOpensDuringAnExport() throws {
        let controller = try XCTUnwrap(AppContext.shared.viewController)
        let delegate = try XCTUnwrap(NSApp.delegate as? AppDelegate)
        let project = Project(url: FileManager.default.temporaryDirectory, label: "Export")
        let other = Note(url: project.url.appendingPathComponent("other-\(UUID().uuidString).md"), with: project)
        let selected = UserDefaultsManagement.lastSelectedURL
        let wasExporting = controller.sessionIsExporting
        defer {
            controller.sessionIsExporting = wasExporting
            UserDefaultsManagement.lastSelectedURL = selected
        }
        controller.sessionIsExporting = true
        delegate.openLibraryNote(other, in: controller)
        XCTAssertNotEqual(UserDefaultsManagement.lastSelectedURL, other.url)
        XCTAssertFalse(EditTextView.note === other)
    }

    /// AppKit can ask a view to draw past its own bounds, and the column's
    /// paper went over the note's title and buttons beside it.
    @MainActor
    func testTheColumnDrawsOnlyInsideItself() throws {
        let pane = OutlinePaneView(frame: NSRect(x: 0, y: 0, width: 20, height: 20))
        let rep = try XCTUnwrap(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 40, pixelsHigh: 20, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        pane.draw(NSRect(x: 0, y: 0, width: 40, height: 20))
        XCTAssertEqual(rep.colorAt(x: 10, y: 10)?.alphaComponent, 1)
        XCTAssertEqual(rep.colorAt(x: 30, y: 10)?.alphaComponent, 0)
    }

    /// The page says nothing about a move it was told to make, so going to a
    /// heading has to note the place itself, or leaving the preview goes back.
    @MainActor
    func testGoingToAHeadingIsTheReadingPlace() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("OutlineTests-\(UUID().uuidString)", isDirectory: true)
        let note = Note(name: "Outline", project: Project(url: folder, label: "OutlineTests"), type: .markdown)
        let preview = MPreviewView(frame: NSRect(x: 0, y: 0, width: 400, height: 400), note: note, closure: {})
        preview.scrollToLine(42, headroom: 16)
        XCTAssertEqual(preview.currentPreviewLine, 42)
    }

    @MainActor
    func testARowKeepsItsPlaceWhenOnlyTheTextMoved() {
        let pane = OutlinePaneView(frame: NSRect(x: 0, y: 0, width: 220, height: 400))
        pane.show(NoteOutline.headings(in: "# One\n\n## Two\n"))
        pane.setCurrent(1)
        pane.show(NoteOutline.headings(in: "# One\n\nwords\n\n## Two\n"))
        XCTAssertEqual(pane.currentRow, 1)
        var chosen: Int?
        pane.onSelect = { chosen = $0 }
        pane.choose(0)
        XCTAssertEqual(chosen, 0)
        XCTAssertEqual(pane.currentRow, 0)
        pane.choose(9)
        XCTAssertEqual(chosen, 0)
    }

    /// The page hides its panel under this width, so the app must not offer it.
    @MainActor
    func testTheAppAndThePageAgreeOnTheNarrowestPanel() throws {
        let bundle = try XCTUnwrap(Bundle(for: AppDelegate.self).url(forResource: "DownView", withExtension: "bundle"))
        let script = try String(contentsOf: bundle.appendingPathComponent("js/common.js"), encoding: .utf8)
        XCTAssertTrue(script.contains("MIN_SCREEN_WIDTH: \(Int(OutlineController.minimumPageWidth)),"))
        let page = try String(contentsOf: bundle.appendingPathComponent("index.html"), encoding: .utf8)
        XCTAssertTrue(page.contains("<button class=\"toc-dock-btn\">"))
    }
}
