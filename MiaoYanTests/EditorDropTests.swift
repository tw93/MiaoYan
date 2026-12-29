import AppKit
import XCTest

@testable import MiaoYan

/// Files dropped on the editor or pasted into it, and their upload.
final class EditorDropTests: XCTestCase {
    private var tempDir: URL!

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("MiaoYanEditorDropTests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
        super.tearDown()
    }

    @MainActor
    private func makeLoadedNote(_ name: String, body: String) -> Note {
        let url = tempDir.appendingPathComponent(name)
        try? body.write(to: url, atomically: true, encoding: .utf8)
        let project = Project(url: tempDir, label: "test", isRoot: true)
        let note = Note(url: url, with: project)
        note.content = NSMutableAttributedString(string: body)
        note.markContentAsLoaded()
        note.loadModifiedLocalAt()
        return note
    }

    /// A file dragged in from Finder became an inline attachment NSTextView
    /// never saved (the drop handling went in a73f4585). It now takes the
    /// paste path: the file is copied to `i/` and its link goes in on its
    /// own line after the drop point's line. A text drag is still NSTextView's.
    @MainActor
    func testDroppedFileIsCopiedAndLinkedAtTheDropPoint() throws {
        let previousNote = EditTextView.note
        defer { EditTextView.note = previousNote }
        EditTextView.note = nil
        let previousUpload = UserDefaultsManagement.defaultPicUpload
        defer { UserDefaultsManagement.defaultPicUpload = previousUpload }
        UserDefaultsManagement.defaultPicUpload = "None"
        let note = makeLoadedNote("drop.md", body: "before after")
        defer { note.discardPendingSave() }
        let controller = EditorHost()
        controller.show(note)

        let source = FileManager.default.temporaryDirectory.appendingPathComponent("MiaoYanDrop-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: source) }
        let image = NSImage(size: NSSize(width: 4, height: 4))
        image.lockFocus()
        NSColor.red.drawSwatch(in: NSRect(x: 0, y: 0, width: 4, height: 4))
        image.unlockFocus()
        let png = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation))?.representation(using: .png, properties: [:]))
        let file = source.appendingPathComponent("dropped.png")
        try png.write(to: file)

        // The editor's own ClipboardManager is private; this one is built the same way.
        let drop = ClipboardManager(textView: controller.textView)
        let board = NSPasteboard(name: NSPasteboard.Name("miaoyan-drop-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        board.clearContents()
        board.setString("plain text", forType: .string)
        XCTAssertNil(drop.dropFiles(from: board, at: 0), "a text drag is NSTextView's")

        // A note dragged from the list arrives as its file URL; it is
        // not copied into the note as an attachment.
        let library = Storage(loadsLibrary: false)
        let listed = makeLoadedNote("listed.md", body: "listed")
        library.add(listed)
        board.clearContents()
        board.writeObjects([listed.url as NSURL])
        XCTAssertEqual(drop.dropFiles(from: board, at: 7, storage: library), false, "a library note is refused")
        XCTAssertEqual(controller.textView.string, "before after")

        board.clearContents()
        board.writeObjects([file as NSURL, listed.url as NSURL])
        XCTAssertEqual(drop.dropFiles(from: board, at: 7, storage: library), true)

        XCTAssertFalse(controller.textView.textStorage?.containsAttachments ?? true)
        let text = controller.textView.string
        let match = try XCTUnwrap(text.range(of: "^before after\n!\\[\\]\\((/i/[^)]+\\.png)\\)$", options: .regularExpression), text)
        let link = String(text[match].dropFirst("before after\n![](".count).dropLast(")".count))
        XCTAssertTrue(FileManager.default.fileExists(atPath: tempDir.path + link), "copied to \(link)")
        XCTAssertEqual(note.content.string, text)
    }

    /// A PDF dragged in went to `files/` linked as an image, `![](/files/x.pdf)`,
    /// which the preview drew as an image that never loads. It is a link
    /// named as it was dropped, the Markdown the iPhone writes too.
    @MainActor
    func testADroppedPDFIsALinkNamedAsTheFile() async throws {
        let previousNote = EditTextView.note
        defer { EditTextView.note = previousNote }
        EditTextView.note = nil
        let previousUpload = UserDefaultsManagement.defaultPicUpload
        defer { UserDefaultsManagement.defaultPicUpload = previousUpload }
        UserDefaultsManagement.defaultPicUpload = "None"
        let note = makeLoadedNote("drop-pdf.md", body: "before after")
        defer { note.discardPendingSave() }
        let controller = EditorHost()
        controller.show(note)

        let source = FileManager.default.temporaryDirectory.appendingPathComponent("MiaoYanDrop-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: source) }
        let file = source.appendingPathComponent("Report v2.pdf")
        try Data("%PDF-1.4".utf8).write(to: file)

        let drop = ClipboardManager(textView: controller.textView)
        let board = NSPasteboard(name: NSPasteboard.Name("miaoyan-drop-pdf-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        board.clearContents()
        board.writeObjects([file as NSURL])
        XCTAssertEqual(drop.dropFiles(from: board, at: 7), true)

        XCTAssertEqual(controller.textView.string, "before after\n[Report v2.pdf](/files/Report-v2.pdf)")
        for copy in drop.copies { await copy.value }
        XCTAssertTrue(FileManager.default.fileExists(atPath: tempDir.appendingPathComponent("files/Report-v2.pdf").path))
    }

    /// A file dropped inside a line went in at the drop point and split the
    /// line around its link. It goes after the line it was dropped on, on a
    /// line of its own (maintainer 2026-11-26); one undo takes the whole drop
    /// back, and a drop that puts nothing in leaves no line break behind.
    @MainActor
    func testADropGoesOnItsOwnLineAfterTheLineItWasDroppedOn() throws {
        let previousNote = EditTextView.note
        defer { EditTextView.note = previousNote }
        EditTextView.note = nil
        let previousUpload = UserDefaultsManagement.defaultPicUpload
        defer { UserDefaultsManagement.defaultPicUpload = previousUpload }
        UserDefaultsManagement.defaultPicUpload = "None"
        let body = "first line\n\nthird line"
        let note = makeLoadedNote("drop-line.md", body: body)
        defer { note.discardPendingSave() }
        let controller = EditorHost()
        controller.show(note)
        let editor = controller.textView
        // A text view only has an undo manager inside a window.
        let scroll = try XCTUnwrap(editor.enclosingScrollView)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 320), styleMask: [.titled], backing: .buffered, defer: true)
        window.contentView = scroll
        defer { window.contentView = nil }
        let undo = try XCTUnwrap(editor.undoManager)
        undo.groupsByEvent = false
        defer { undo.groupsByEvent = true }
        undo.removeAllActions()

        let source = FileManager.default.temporaryDirectory.appendingPathComponent("MiaoYanDropLine-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: source) }
        let file = source.appendingPathComponent("Plan.pdf")
        try Data("%PDF-1.4".utf8).write(to: file)
        let drop = ClipboardManager(textView: editor)
        let board = NSPasteboard(name: NSPasteboard.Name("miaoyan-drop-line-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        board.clearContents()
        board.writeObjects([file as NSURL])

        XCTAssertEqual(drop.dropFiles(from: board, at: 3), true)
        XCTAssertEqual(editor.string, "first line\n[Plan.pdf](/files/Plan.pdf)\n\nthird line", "after the line, which stays whole")
        undo.undo()
        XCTAssertEqual(editor.string, body, "one undo takes the drop back")

        XCTAssertEqual(drop.dropFiles(from: board, at: 11), true)
        XCTAssertTrue(editor.string.hasPrefix("first line\n\n[Plan.pdf](/files/"), "an empty line between two paragraphs keeps them apart: \(editor.string)")
        XCTAssertTrue(editor.string.hasSuffix(")\n\nthird line"), editor.string)
        undo.undo()
        XCTAssertEqual(editor.string, body)

        // A picture whose file cannot be written (a file named `i` where
        // the folder goes) inserts nothing, and the line break made for it
        // is taken back.
        let blocker = tempDir.appendingPathComponent("i")
        try Data().write(to: blocker)
        defer { try? FileManager.default.removeItem(at: blocker) }
        let picture = source.appendingPathComponent("shot.png")
        let image = NSImage(size: NSSize(width: 4, height: 4))
        image.lockFocus()
        NSColor.red.drawSwatch(in: NSRect(x: 0, y: 0, width: 4, height: 4))
        image.unlockFocus()
        try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation))?.representation(using: .png, properties: [:])).write(to: picture)
        board.clearContents()
        board.writeObjects([picture as NSURL])
        _ = drop.dropFiles(from: board, at: 3)
        XCTAssertEqual(editor.string, body, "no stray line break")
    }

    /// Command-V after copying several files in Finder put in only the first.
    @MainActor
    func testPastingSeveralFilesPutsAllOfThemInAsOneUndoStep() throws {
        let previousNote = EditTextView.note
        defer { EditTextView.note = previousNote }
        EditTextView.note = nil
        let body = "first line\r\n"
        let note = makeLoadedNote("paste-files.md", body: body)
        defer { note.discardPendingSave() }
        let controller = EditorHost()
        controller.show(note)
        let editor = controller.textView
        let scroll = try XCTUnwrap(editor.enclosingScrollView)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 320), styleMask: [.titled], backing: .buffered, defer: true)
        window.contentView = scroll
        defer { window.contentView = nil }
        let undo = try XCTUnwrap(editor.undoManager)
        undo.groupsByEvent = false
        defer { undo.groupsByEvent = true }
        undo.removeAllActions()

        let source = FileManager.default.temporaryDirectory.appendingPathComponent("MiaoYanPasteFiles-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: source) }
        let files = ["One.pdf", "Two.pdf", "Three.pdf"].map { source.appendingPathComponent($0) }
        for file in files { try Data("%PDF-1.4".utf8).write(to: file) }
        let board = NSPasteboard(name: NSPasteboard.Name("miaoyan-paste-files-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        board.clearContents()
        board.writeObjects(files.map { $0 as NSURL })

        editor.setSelectedRange(NSRange(location: (body as NSString).length, length: 0))
        XCTAssertTrue(ClipboardManager(textView: editor).handlePaste(in: note, from: board))
        XCTAssertEqual(
            editor.string,
            body + "[One.pdf](/files/One.pdf)\r\n\r\n[Two.pdf](/files/Two.pdf)\r\n\r\n[Three.pdf](/files/Three.pdf)")
        undo.undo()
        XCTAssertEqual(editor.string, body, "one undo takes the paste back")
    }

    /// A picture whose copy could not be written left its empty line behind,
    /// and the lines between dropped files were LF in a CRLF note.
    @MainActor
    func testAFileThatCannotBeKeptLeavesNoEmptyLineBetweenTheOthers() async throws {
        let previousNote = EditTextView.note
        defer { EditTextView.note = previousNote }
        EditTextView.note = nil
        let note = makeLoadedNote("drop-some-files.md", body: "first line\r\n")
        defer { note.discardPendingSave() }
        let controller = EditorHost()
        controller.show(note)
        let editor = controller.textView

        let source = FileManager.default.temporaryDirectory.appendingPathComponent("MiaoYanDropSome-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: source) }
        let files = ["a.png", "One.pdf", "b.png", "Two.pdf", "c.png"].map { source.appendingPathComponent($0) }
        for file in files { try Data("%PDF-1.4".utf8).write(to: file) }
        // A file where the pictures' folder goes: no picture can be written.
        try Data().write(to: note.project.url.appendingPathComponent("i"))
        let board = NSPasteboard(name: NSPasteboard.Name("miaoyan-drop-some-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        board.clearContents()
        board.writeObjects(files.map { $0 as NSURL })

        let drop = ClipboardManager(textView: editor)
        XCTAssertEqual(drop.dropFiles(from: board, at: 3), true)
        for copy in drop.copies { await copy.value }
        XCTAssertEqual(
            editor.string, "first line\r\n[One.pdf](/files/One.pdf)\r\n\r\n[Two.pdf](/files/Two.pdf)\r\n")
    }

    /// uPic and Picsee put an `uploading-…` placeholder in and trashed the
    /// local picture once they answered, whether or not the swap found the
    /// placeholder, so a link edited during the upload pointed at the Trash.
    /// They now share the PicGo and S3 path: the local link goes in first and
    /// the file goes only after the note points at the upload.
    @MainActor
    func testAnUploaderAppKeepsThePictureWhenTheLinkChangedMeanwhile() async throws {
        let previousNote = EditTextView.note
        let previousHost = UserDefaultsManagement.defaultPicUpload
        let previousExecutable = ClipboardManager.appUploaderExecutable
        defer {
            EditTextView.note = previousNote
            UserDefaultsManagement.defaultPicUpload = previousHost
            ClipboardManager.appUploaderExecutable = previousExecutable
        }
        EditTextView.note = nil
        let note = makeLoadedNote("upload-app.md", body: "")
        defer { note.discardPendingSave() }
        let controller = EditorHost()
        controller.show(note)
        let editor = controller.textView

        let source = FileManager.default.temporaryDirectory.appendingPathComponent("MiaoYanUploadApp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: source) }
        let uploader = source.appendingPathComponent("uPic")
        try "#!/bin/sh\nsleep 0.3\necho https://img.example.com/shot.png\n".write(to: uploader, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: uploader.path)
        ClipboardManager.appUploaderExecutable = { _ in uploader.path }
        UserDefaultsManagement.defaultPicUpload = "uPic"

        let picture = source.appendingPathComponent("shot.png")
        let image = NSImage(size: NSSize(width: 2, height: 2))
        image.lockFocus()
        NSColor.red.setFill()
        NSRect(x: 0, y: 0, width: 2, height: 2).fill()
        image.unlockFocus()
        let png = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation))?.representation(using: .png, properties: [:]))
        try png.write(to: picture)
        let board = NSPasteboard(name: NSPasteboard.Name("miaoyan-upload-app-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        board.clearContents()
        board.writeObjects([picture as NSURL])

        // Held as the editor holds its own; a freed manager drops the reply.
        let manager = ClipboardManager(textView: editor)
        XCTAssertEqual(manager.dropFiles(from: board, at: 0), true)
        let inserted = editor.string
        let link = try XCTUnwrap(inserted.range(of: #"!\[\]\(/i/[^)]+\)"#, options: .regularExpression).map { String(inserted[$0]) }, inserted)
        let local = note.project.url.path + String(link.dropFirst(4).dropLast())
        XCTAssertTrue(FileManager.default.fileExists(atPath: local), "the local link goes in first")

        // The address changed while the upload runs, so the swap misses it.
        let addressEnd = (inserted as NSString).range(of: ".png)").location
        editor.insertText("-edited", replacementRange: NSRange(location: addressEnd, length: 0))
        XCTAssertTrue(note.content.string.contains("-edited.png)"), "typing reaches the note at once")
        try await Task.sleep(nanoseconds: 1_500_000_000)
        withExtendedLifetime(manager) {}

        XCTAssertTrue(editor.string.contains("-edited.png)"), editor.string)
        XCTAssertFalse(editor.string.contains("img.example.com"), editor.string)
        XCTAssertTrue(FileManager.default.fileExists(atPath: local), "the picture stays when the note did not take the upload")
        try? FileManager.default.removeItem(atPath: local)
    }

    /// Alt text typed during the upload hid the link from the swap: the note
    /// kept the local file though the upload was there. The caret stays in
    /// the alt text, or the rest of it went in after the link.
    @MainActor
    func testAltTextTypedDuringTheUploadStaysOnTheUploadedPicture() throws {
        let previousNote = EditTextView.note
        defer { EditTextView.note = previousNote }
        EditTextView.note = nil
        let placeholder = "![](/i/shot.png)"
        let uploaded = "https://img.example.com/shot.png"
        let note = makeLoadedNote("upload-alt.md", body: placeholder + "\n")
        defer { note.discardPendingSave() }
        let controller = EditorHost()
        controller.show(note)
        let editor = controller.textView
        editor.setSelectedRange(NSRange(location: 2, length: 0))
        editor.insertText("a [red] d", replacementRange: editor.selectedRange())
        XCTAssertEqual(editor.selectedRange().location, 11)

        let manager = ClipboardManager(textView: editor)
        XCTAssertTrue(manager.replacePlaceholderWithURL(placeholder: placeholder, cloudURL: uploaded, textView: editor, note: note))
        XCTAssertEqual(editor.string, "![a [red] d](\(uploaded))\n")
        editor.insertText("ot", replacementRange: editor.selectedRange())
        XCTAssertEqual(note.content.string, "![a [red] dot](\(uploaded))\n")

        // A caret that stood in the address goes after the link.
        note.undoManager.removeAllActions()
        note.content = NSMutableAttributedString(string: placeholder + " end")
        controller.show(note)
        editor.setSelectedRange(NSRange(location: 8, length: 0))
        XCTAssertTrue(manager.replacePlaceholderWithURL(placeholder: placeholder, cloudURL: uploaded, textView: editor, note: note))
        XCTAssertEqual(editor.selectedRange().location, ("![](\(uploaded))" as NSString).length)

        // The same after the editor went on to another note.
        let other = makeLoadedNote("other.md", body: "other")
        defer { other.discardPendingSave() }
        note.content = NSMutableAttributedString(string: "![dot](/i/shot.png)")
        controller.show(other)
        XCTAssertTrue(manager.replacePlaceholderWithURL(placeholder: placeholder, cloudURL: uploaded, textView: editor, note: note))
        XCTAssertEqual(note.content.string, "![dot](\(uploaded))")
        XCTAssertEqual(editor.string, "other")
    }

    /// The local file goes once the upload is linked, so a copy of the
    /// link pasted meanwhile must point at the upload too, not at nothing.
    @MainActor
    func testEveryCopyOfTheLocalLinkGetsTheUpload() async throws {
        let previousNote = EditTextView.note
        let previousHost = UserDefaultsManagement.defaultPicUpload
        let previousExecutable = ClipboardManager.appUploaderExecutable
        defer {
            EditTextView.note = previousNote
            UserDefaultsManagement.defaultPicUpload = previousHost
            ClipboardManager.appUploaderExecutable = previousExecutable
        }
        EditTextView.note = nil
        let note = makeLoadedNote("upload-copies.md", body: "")
        defer { note.discardPendingSave() }
        let controller = EditorHost()
        controller.show(note)
        let editor = controller.textView

        let source = FileManager.default.temporaryDirectory.appendingPathComponent("MiaoYanUploadCopies-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: source) }
        let uploader = source.appendingPathComponent("uPic")
        try "#!/bin/sh\nsleep 0.3\necho https://img.example.com/copy.png\n".write(to: uploader, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: uploader.path)
        ClipboardManager.appUploaderExecutable = { _ in uploader.path }
        UserDefaultsManagement.defaultPicUpload = "uPic"

        let picture = source.appendingPathComponent("copy.png")
        let image = NSImage(size: NSSize(width: 2, height: 2))
        image.lockFocus()
        NSColor.blue.setFill()
        NSRect(x: 0, y: 0, width: 2, height: 2).fill()
        image.unlockFocus()
        let png = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation))?.representation(using: .png, properties: [:]))
        try png.write(to: picture)
        let board = NSPasteboard(name: NSPasteboard.Name("miaoyan-upload-copies-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        board.clearContents()
        board.writeObjects([picture as NSURL])

        let manager = ClipboardManager(textView: editor)
        XCTAssertEqual(manager.dropFiles(from: board, at: 0), true)
        let inserted = editor.string
        let link = try XCTUnwrap(inserted.range(of: #"!\[\]\(/i/[^)]+\)"#, options: .regularExpression).map { String(inserted[$0]) }, inserted)
        let local = note.project.url.path + String(link.dropFirst(4).dropLast())
        defer { try? FileManager.default.removeItem(atPath: local) }

        // The same link pasted again while the upload runs.
        editor.insertText("\n\n" + link, replacementRange: NSRange(location: (editor.string as NSString).length, length: 0))
        // The uploader is a new script, which macOS may look at before it runs.
        let deadline = Date().addingTimeInterval(10)
        while note.content.string.contains("](/i/"), Date() < deadline { try await Task.sleep(nanoseconds: 50_000_000) }
        withExtendedLifetime(manager) {}

        XCTAssertFalse(editor.string.contains("](/i/"), editor.string)
        XCTAssertEqual(editor.string.components(separatedBy: "![](https://img.example.com/copy.png)").count - 1, 2, editor.string)
        XCTAssertFalse(note.content.string.contains("](/i/"), note.content.string)
    }

    /// A file dropped inside a table became a row of it, and one dropped in a
    /// code block a line of the code; it goes after the whole block.
    @MainActor
    func testADropInsideATableOrCodeGoesAfterTheBlock() throws {
        let previousNote = EditTextView.note
        defer { EditTextView.note = previousNote }
        EditTextView.note = nil
        let body = "| a | b |\n| - | - |\n| 1 | 2 |\n\n```\ncode\n```\nend"
        let note = makeLoadedNote("drop-block.md", body: body)
        defer { note.discardPendingSave() }
        let controller = EditorHost()
        controller.show(note)
        let editor = controller.textView

        let source = FileManager.default.temporaryDirectory.appendingPathComponent("MiaoYanDropBlock-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: source) }
        let file = source.appendingPathComponent("Plan.pdf")
        try Data("%PDF-1.4".utf8).write(to: file)
        let drop = ClipboardManager(textView: editor)
        let board = NSPasteboard(name: NSPasteboard.Name("miaoyan-drop-block-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        board.clearContents()
        board.writeObjects([file as NSURL])

        XCTAssertEqual(drop.dropFiles(from: board, at: 2), true)
        // An empty line first: cmark-gfm takes a line right under a table for one more row.
        XCTAssertTrue(editor.string.hasPrefix("| a | b |\n| - | - |\n| 1 | 2 |\n\n[Plan.pdf](/files/Plan"), editor.string)
        editor.string = body
        XCTAssertEqual(drop.dropFiles(from: board, at: (body as NSString).range(of: "code").location), true)
        XCTAssertTrue(editor.string.contains("```\ncode\n```\n[Plan.pdf](/files/"), editor.string)
    }

    /// A CRLF note keeps one kind of line ending, and the break a drop adds
    /// at the end of a line just typed on is not folded into that typing:
    /// one undo takes the drop back and leaves the typing.
    @MainActor
    func testADropKeepsCRLFAndIsItsOwnUndoStepAfterTyping() throws {
        let previousNote = EditTextView.note
        defer { EditTextView.note = previousNote }
        EditTextView.note = nil
        let note = makeLoadedNote("drop-crlf.md", body: "first line\r\nthird line")
        defer { note.discardPendingSave() }
        let controller = EditorHost()
        controller.show(note)
        let editor = controller.textView
        let scroll = try XCTUnwrap(editor.enclosingScrollView)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 320), styleMask: [.titled], backing: .buffered, defer: true)
        window.contentView = scroll
        defer { window.contentView = nil }
        let undo = try XCTUnwrap(editor.undoManager)
        undo.groupsByEvent = false
        defer { undo.groupsByEvent = true }
        undo.removeAllActions()

        undo.beginUndoGrouping()
        editor.setSelectedRange(NSRange(location: 10, length: 0))
        editor.insertText("!", replacementRange: editor.selectedRange())
        undo.endUndoGrouping()
        let typed = "first line!\r\nthird line"
        XCTAssertEqual(editor.string, typed)

        let source = FileManager.default.temporaryDirectory.appendingPathComponent("MiaoYanDropCRLF-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: source) }
        let file = source.appendingPathComponent("Plan.pdf")
        try Data("%PDF-1.4".utf8).write(to: file)
        let drop = ClipboardManager(textView: editor)
        let board = NSPasteboard(name: NSPasteboard.Name("miaoyan-drop-crlf-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        board.clearContents()
        board.writeObjects([file as NSURL])

        XCTAssertEqual(drop.dropFiles(from: board, at: 3), true)
        XCTAssertEqual(editor.string, "first line!\r\n[Plan.pdf](/files/Plan.pdf)\r\nthird line")
        undo.undo()
        XCTAssertEqual(editor.string, typed, "one undo takes the drop back, the typing stays")
    }

    /// A dropped file whose copy fails later has its link taken out; the
    /// line break the drop made for it goes with it.
    @MainActor
    func testADropWhoseCopyFailsTakesItsLineBreakBack() async throws {
        let previousNote = EditTextView.note
        defer { EditTextView.note = previousNote }
        EditTextView.note = nil
        let body = "first line\nthird line"
        let note = makeLoadedNote("drop-copy-fails.md", body: body)
        defer { note.discardPendingSave() }
        let controller = EditorHost()
        controller.show(note)

        // `files/` that cannot be written: the name is taken, the copy fails.
        let files = tempDir.appendingPathComponent("files")
        try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: files.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: files.path) }
        let source = FileManager.default.temporaryDirectory.appendingPathComponent("MiaoYanDropFail-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: source) }
        let file = source.appendingPathComponent("Plan.pdf")
        try Data("%PDF-1.4".utf8).write(to: file)
        let drop = ClipboardManager(textView: controller.textView)
        let board = NSPasteboard(name: NSPasteboard.Name("miaoyan-drop-fail-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        board.clearContents()
        board.writeObjects([file as NSURL])

        XCTAssertEqual(drop.dropFiles(from: board, at: 3), true)
        XCTAssertEqual(controller.textView.string, "first line\n[Plan.pdf](/files/Plan.pdf)\nthird line")
        for copy in drop.copies { await copy.value }
        XCTAssertEqual(controller.textView.string, body, "the link and its line break are gone")

        // On the empty line between two paragraphs the drop writes a break
        // on each side of the link, and both go back out.
        let spaced = "first line\n\nthird line"
        controller.textView.string = spaced
        XCTAssertEqual(drop.dropFiles(from: board, at: 11), true)
        XCTAssertEqual(controller.textView.string, "first line\n\n[Plan.pdf](/files/Plan.pdf)\n\nthird line")
        for copy in drop.copies { await copy.value }
        XCTAssertEqual(controller.textView.string, spaced, "no empty line is left behind")
    }

    /// With an image host set, every dropped file went up to it whatever its
    /// kind: a PDF came back as `![](https://….pdf)` and its local file was
    /// trashed, the toast saying an image was uploading. Only `i/` images go
    /// up; a PDF stays a local link and nothing is started. Picsee is not
    /// installed on the test Macs, so the old code's attempt reached no host.
    @MainActor
    func testWithAnImageHostSetADroppedPDFStaysALocalLink() async throws {
        XCTAssertEqual(ClipboardManager.uploadHost(forAttachmentAt: "/i/shot.png", setting: "PicGo"), .http)
        XCTAssertEqual(ClipboardManager.uploadHost(forAttachmentAt: "/i/shot.png", setting: "PicList"), .http)
        XCTAssertEqual(ClipboardManager.uploadHost(forAttachmentAt: "/i/shot.png", setting: "uPic"), .app("uPic"))
        XCTAssertNil(ClipboardManager.uploadHost(forAttachmentAt: "/i/shot.png", setting: "None"))
        for host in ["PicGo", "PicList", "uPic", "Picsee"] {
            XCTAssertNil(ClipboardManager.uploadHost(forAttachmentAt: "/files/Report-v2.pdf", setting: host), host)
            XCTAssertNil(ClipboardManager.uploadHost(forAttachmentAt: "/files/clip.mov", setting: host), host)
        }

        let previousNote = EditTextView.note
        defer { EditTextView.note = previousNote }
        EditTextView.note = nil
        let previousUpload = UserDefaultsManagement.defaultPicUpload
        defer { UserDefaultsManagement.defaultPicUpload = previousUpload }
        UserDefaultsManagement.defaultPicUpload = "Picsee"
        let note = makeLoadedNote("drop-pdf-host.md", body: "before after")
        defer { note.discardPendingSave() }
        let controller = EditorHost()
        controller.show(note)

        let source = FileManager.default.temporaryDirectory.appendingPathComponent("MiaoYanDrop-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: source) }
        let file = source.appendingPathComponent("Report v2.pdf")
        try Data("%PDF-1.4".utf8).write(to: file)

        let drop = ClipboardManager(textView: controller.textView)
        let board = NSPasteboard(name: NSPasteboard.Name("miaoyan-drop-pdf-host-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        board.clearContents()
        board.writeObjects([file as NSURL])
        XCTAssertEqual(drop.dropFiles(from: board, at: 7), true)

        XCTAssertEqual(controller.textView.string, "before after\n[Report v2.pdf](/files/Report-v2.pdf)")
        for copy in drop.copies { await copy.value }
        XCTAssertTrue(FileManager.default.fileExists(atPath: tempDir.appendingPathComponent("files/Report-v2.pdf").path))
    }

    /// A large video or PDF was read whole into memory and written back on
    /// the main thread. Anything but an image is now linked at once, in drop
    /// order with the images beside it, and cloned into `files/` off the main
    /// thread; a copy that fails takes its link out again.
    @MainActor
    func testDroppedFilesAreLinkedInOrderAndCopiedOffTheMainThread() async throws {
        let previousNote = EditTextView.note
        defer { EditTextView.note = previousNote }
        EditTextView.note = nil
        let previousUpload = UserDefaultsManagement.defaultPicUpload
        defer { UserDefaultsManagement.defaultPicUpload = previousUpload }
        UserDefaultsManagement.defaultPicUpload = "None"
        let note = makeLoadedNote("drop-many.md", body: "before after")
        defer { note.discardPendingSave() }
        let controller = EditorHost()
        controller.show(note)

        let source = FileManager.default.temporaryDirectory.appendingPathComponent("MiaoYanDrop-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: source) }
        let video = Data((0..<4096).map { UInt8($0 % 251) })
        try video.write(to: source.appendingPathComponent("clip.mov"))
        let image = NSImage(size: NSSize(width: 4, height: 4))
        image.lockFocus()
        NSColor.red.drawSwatch(in: NSRect(x: 0, y: 0, width: 4, height: 4))
        image.unlockFocus()
        let png = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation))?.representation(using: .png, properties: [:]))
        try png.write(to: source.appendingPathComponent("shot.png"))
        try Data("%PDF-1.4".utf8).write(to: source.appendingPathComponent("Plan.pdf"))

        // Where each copy ran, read from inside the copy itself.
        let threads = CopyThreads()
        ImagesProcessor.willCopyAttachment = { _ in threads.record(Thread.isMainThread) }
        defer { ImagesProcessor.willCopyAttachment = nil }

        let drop = ClipboardManager(textView: controller.textView)
        let board = NSPasteboard(name: NSPasteboard.Name("miaoyan-drop-many-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        board.clearContents()
        board.writeObjects(["clip.mov", "shot.png", "Plan.pdf"].map { source.appendingPathComponent($0) as NSURL })
        XCTAssertEqual(drop.dropFiles(from: board, at: 7), true)

        XCTAssertEqual(
            controller.textView.string, "before after\n![](/files/clip.mov)\n\n![](/i/shot.png)\n\n[Plan.pdf](/files/Plan.pdf)",
            "every link is in, in drop order, before the copies finish")
        XCTAssertEqual(drop.copies.count, 2, "the video and the PDF are copied, the image is written as before")
        // The same file again, its name taken (on disk, or held while the
        // first copy runs): it gets a name of its own.
        XCTAssertTrue(drop.saveFile(url: source.appendingPathComponent("Plan.pdf"), in: note))
        let text = controller.textView.string
        let second = try XCTUnwrap(text.range(of: #"\[Plan\.pdf\]\(/files/Plan\.pdf\)\[Plan\.pdf\]\(/files/[^)]+\)$"#, options: .regularExpression), text)
        let secondName = String(text[second].dropFirst("[Plan.pdf](/files/Plan.pdf)[Plan.pdf](/files/".count).dropLast(")".count))
        XCTAssertNotEqual(secondName, "Plan.pdf")
        for copy in drop.copies { await copy.value }
        XCTAssertEqual(threads.onMainThread, [false, false, false], "the video and both PDFs were copied, none on the main thread")

        let files = tempDir.appendingPathComponent("files")
        XCTAssertEqual(try Data(contentsOf: files.appendingPathComponent("clip.mov")), video)
        XCTAssertEqual(try Data(contentsOf: files.appendingPathComponent("Plan.pdf")), Data("%PDF-1.4".utf8))
        XCTAssertEqual(try Data(contentsOf: files.appendingPathComponent(secondName)), Data("%PDF-1.4".utf8))
        XCTAssertEqual(try Data(contentsOf: tempDir.appendingPathComponent("i/shot.png")), png)
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: files.path).filter { $0.hasPrefix(".") }, [],
            "no partial copy is left beside them")
        XCTAssertEqual(note.content.string, controller.textView.string)

        // A file gone before it could be copied: its link comes back out.
        let before = controller.textView.string
        XCTAssertTrue(drop.saveFile(url: source.appendingPathComponent("gone.pdf"), in: note))
        XCTAssertNotEqual(controller.textView.string, before)
        for copy in drop.copies { await copy.value }
        XCTAssertEqual(controller.textView.string, before)
        XCTAssertFalse(FileManager.default.fileExists(atPath: files.appendingPathComponent("gone.pdf").path))
    }

    /// Moving a note while a file dropped into it was still copying found
    /// no file to carry: the copy then landed in the old folder and the moved
    /// note's link pointed nowhere. The move is refused with a toast while
    /// the copy runs, and once it has landed the move carries the file.
    @MainActor
    func testANoteIsNotMovedWhileAFileIsBeingCopiedIntoIt() async throws {
        // The failure is compared in English, whatever language the test
        // host's settings name.
        I18n.overrideBundle = Bundle.main.path(forResource: "en", ofType: "lproj").flatMap(Bundle.init(path:))
        defer { I18n.overrideBundle = nil }
        let previousNote = EditTextView.note
        defer { EditTextView.note = previousNote }
        EditTextView.note = nil
        let previousUpload = UserDefaultsManagement.defaultPicUpload
        defer { UserDefaultsManagement.defaultPicUpload = previousUpload }
        UserDefaultsManagement.defaultPicUpload = "None"
        let previousFailure = Note.showFailure
        defer { Note.showFailure = previousFailure }
        var failures: [String] = []
        Note.showFailure = { message in
            failures.append(message)
            return true
        }
        let note = makeLoadedNote("drop-move.md", body: "before after")
        defer { note.discardPendingSave() }
        let controller = EditorHost()
        controller.show(note)

        let manager = FileManager.default
        let source = manager.temporaryDirectory.appendingPathComponent("MiaoYanDrop-\(UUID().uuidString)")
        try manager.createDirectory(at: source, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: source) }
        try Data("%PDF-1.4".utf8).write(to: source.appendingPathComponent("Plan.pdf"))
        let other = Project(url: tempDir.appendingPathComponent("Other", isDirectory: true), label: "Other")
        try manager.createDirectory(at: other.url, withIntermediateDirectories: true)

        // The copy waits inside the copy until the move has been tried.
        let gate = DispatchSemaphore(value: 0)
        ImagesProcessor.willCopyAttachment = { _ in gate.wait() }
        defer { ImagesProcessor.willCopyAttachment = nil }

        let drop = ClipboardManager(textView: controller.textView)
        let board = NSPasteboard(name: NSPasteboard.Name("miaoyan-drop-move-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        board.clearContents()
        board.writeObjects([source.appendingPathComponent("Plan.pdf") as NSURL])
        XCTAssertEqual(drop.dropFiles(from: board, at: 7), true)
        let before = note.url

        note.move(toProject: other)
        XCTAssertEqual(note.url, before, "the note stays while its file copies")
        XCTAssertEqual(failures, ["A file is still being copied into this note, so it was not moved"])
        gate.signal()
        for copy in drop.copies { await copy.value }
        XCTAssertFalse(ImagesProcessor.isCopying(into: note))

        note.move(toProject: other)
        XCTAssertEqual(note.url.deletingLastPathComponent().standardizedFileURL, other.url.standardizedFileURL, "moved once the copy landed")
        XCTAssertEqual(failures.count, 1, "\(failures)")
        XCTAssertEqual(try Data(contentsOf: other.url.appendingPathComponent("files/Plan.pdf")), Data("%PDF-1.4".utf8), "the file went with it")
        let text = try String(contentsOf: other.url.appendingPathComponent("drop-move.md"), encoding: .utf8)
        XCTAssertTrue(text.contains("[Plan.pdf](/files/Plan.pdf)"), text)
    }

    /// Picture data dragged with no file beside it, as from a browser, was
    /// left to NSTextView and became an inline attachment never written to
    /// the note's folder (#578). It is saved and linked like a paste; a text
    /// selection that carries a picture stays text.
    @MainActor
    func testDroppedPictureDataIsSavedAndLinkedAtTheDropPoint() throws {
        let previousNote = EditTextView.note
        defer { EditTextView.note = previousNote }
        let previousUpload = UserDefaultsManagement.defaultPicUpload
        defer { UserDefaultsManagement.defaultPicUpload = previousUpload }
        UserDefaultsManagement.defaultPicUpload = "None"
        let note = makeLoadedNote("drop-data.md", body: "before after")
        defer { note.discardPendingSave() }
        let controller = EditorHost()
        controller.show(note)

        let image = NSImage(size: NSSize(width: 4, height: 4))
        image.lockFocus()
        NSColor.red.drawSwatch(in: NSRect(x: 0, y: 0, width: 4, height: 4))
        image.unlockFocus()
        let png = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation))?.representation(using: .png, properties: [:]))
        let drop = ClipboardManager(textView: controller.textView)
        let board = NSPasteboard(name: NSPasteboard.Name("miaoyan-drop-data-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }

        board.clearContents()
        board.setData(png, forType: .png)
        board.setString("a picture in a sentence", forType: .string)
        XCTAssertNil(drop.dropFiles(from: board, at: 7), "a text selection with a picture stays NSTextView's")

        board.clearContents()
        board.setData(png, forType: .png)
        XCTAssertEqual(drop.dropFiles(from: board, at: 7), true)

        XCTAssertFalse(controller.textView.textStorage?.containsAttachments ?? true)
        let text = controller.textView.string
        let match = try XCTUnwrap(text.range(of: "^before after\n!\\[\\]\\((/i/[^)]+\\.png)\\)$", options: .regularExpression), text)
        let link = String(text[match].dropFirst("before after\n![](".count).dropLast(")".count))
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: tempDir.path + link)), png, "written to \(link) as it was dragged")
        XCTAssertEqual(note.content.string, text)
    }

    /// A photo dragged from Photos or Mail is a promise of a file; the editor
    /// refused it, so nothing happened (#578).
    @MainActor
    func testTheEditorAcceptsPromisedFiles() {
        let editor = EditTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        let accepted = Set(editor.acceptableDragTypes.map(\.rawValue))
        XCTAssertTrue(Set(NSFilePromiseReceiver.readableDraggedTypes).isSubset(of: accepted))
        let plain = NSTextView(frame: editor.frame)
        plain.isRichText = editor.isRichText
        plain.importsGraphics = editor.importsGraphics
        XCTAssertTrue(Set(plain.acceptableDragTypes.map(\.rawValue)).isSubset(of: accepted), "Finder files and text still")
    }

    /// AppKit hands each promised file over on the receiver's operation queue.
    /// The reader once belonged to the main actor and the app crashed there on
    /// the first photo dropped; the files still come back in drag order.
    @MainActor
    func testPromisedFilesArriveFromABackgroundQueueInDragOrder() async {
        let done = expectation(description: "all promises answered")
        var received: [URL] = []
        let arrivals = PromiseArrivals(count: 3) { files in
            XCTAssertTrue(Thread.isMainThread)
            received = files
            done.fulfill()
        }
        let first = URL(fileURLWithPath: "/tmp/first.png"), third = URL(fileURLWithPath: "/tmp/third.png")
        let queue = OperationQueue()
        queue.addOperation { PromiseArrivals.reader(for: arrivals, at: 2)(third, nil) }
        queue.addOperation { PromiseArrivals.reader(for: arrivals, at: 1)(URL(fileURLWithPath: "/tmp/failed.png"), CocoaError(.fileWriteUnknown)) }
        queue.addOperation { PromiseArrivals.reader(for: arrivals, at: 0)(first, nil) }

        await fulfillment(of: [done], timeout: 5)
        XCTAssertEqual(received, [first, third], "the failed one is left out")
    }

    /// The drop reaches `ClipboardManager.dropFiles` through
    /// `EditTextView.performDragOperation`, with the caret taken from the drag
    /// location; a text drag stays NSTextView's.
    @MainActor
    func testPerformDragOperationRoutesFilesToDropFilesOnTheDragLine() throws {
        let previousNote = EditTextView.note
        defer { EditTextView.note = previousNote }
        EditTextView.note = nil
        let previousUpload = UserDefaultsManagement.defaultPicUpload
        defer { UserDefaultsManagement.defaultPicUpload = previousUpload }
        UserDefaultsManagement.defaultPicUpload = "None"
        // Two lines, the drop on the second: on one line every drop point gives the same text.
        let note = makeLoadedNote("drag.md", body: "first\nbefore after")
        defer { note.discardPendingSave() }
        let controller = EditorHost()
        controller.show(note)
        let editor = controller.textView
        // In a window, so the drag's window coordinates convert as they do in the app.
        let scroll = try XCTUnwrap(editor.enclosingScrollView)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 320), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = scroll
        defer { window.contentView = nil }
        scroll.frame = NSRect(x: 0, y: 0, width: 480, height: 320)
        scroll.layoutSubtreeIfNeeded()

        let source = FileManager.default.temporaryDirectory.appendingPathComponent("MiaoYanDrag-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: source) }
        let image = NSImage(size: NSSize(width: 4, height: 4))
        image.lockFocus()
        NSColor.red.drawSwatch(in: NSRect(x: 0, y: 0, width: 4, height: 4))
        image.unlockFocus()
        let png = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation))?.representation(using: .png, properties: [:]))
        let file = source.appendingPathComponent("dragged.png")
        try png.write(to: file)

        let board = NSPasteboard(name: NSPasteboard.Name("miaoyan-drag-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        board.clearContents()
        board.writeObjects([file as NSURL])

        // The caret index performDragOperation will compute from this point.
        editor.layoutManager?.ensureLayout(for: editor.textContainer!)
        let glyphRect = try XCTUnwrap(editor.layoutManager?.boundingRect(forGlyphRange: NSRange(location: 6, length: 12), in: editor.textContainer!))
        let origin = editor.textContainerOrigin
        let inView = NSPoint(x: origin.x + glyphRect.minX + glyphRect.width * 7 / 12, y: origin.y + glyphRect.midY)
        let point = editor.convert(inView, to: nil)
        let expected = editor.characterIndexForInsertion(at: inView)
        XCTAssertTrue((7..<17).contains(expected), "the drop point is inside the second line: \(expected)")

        let handled = editor.performDragOperation(StubDraggingInfo(pasteboard: board, location: point))
        XCTAssertTrue(handled)
        let text = editor.string
        let match = try XCTUnwrap(text.range(of: "^first\nbefore after\n!\\[\\]\\((/i/[^)]+\\.png)\\)$", options: .regularExpression), text)
        XCTAssertFalse(editor.textStorage?.containsAttachments ?? true)
        let link = String(text[text.range(of: "(/i/")!.lowerBound...].dropFirst().prefix(while: { $0 != ")" }))
        XCTAssertTrue(FileManager.default.fileExists(atPath: tempDir.path + link), "copied to \(link) (\(match))")
        XCTAssertEqual(note.content.string, text)

        // A text drag is left to NSTextView: no file is copied and no link is added.
        let before = editor.string
        board.clearContents()
        board.setString("plain text", forType: .string)
        _ = editor.performDragOperation(StubDraggingInfo(pasteboard: board, location: point))
        XCTAssertEqual(editor.string.components(separatedBy: "![](").count, before.components(separatedBy: "![](").count)
    }

}

/// A drag the test controls: a private pasteboard and a point in the view.
@MainActor
private final class StubDraggingInfo: NSObject, @preconcurrency NSDraggingInfo {
    private let board: NSPasteboard
    private let location: NSPoint
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }

    init(pasteboard: NSPasteboard, location: NSPoint) {
        board = pasteboard
        self.location = location
    }

    var draggingDestinationWindow: NSWindow? { nil }
    var draggingSourceOperationMask: NSDragOperation { .copy }
    var draggingLocation: NSPoint { location }
    var draggedImageLocation: NSPoint { location }
    var draggedImage: NSImage? { nil }
    var draggingPasteboard: NSPasteboard { board }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }

    func slideDraggedImage(to screenPoint: NSPoint) {}
    func enumerateDraggingItems(
        options enumOpts: NSDraggingItemEnumerationOptions, for view: NSView?, classes classArray: [AnyClass],
        searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: @escaping (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
    ) {}
    func resetSpringLoading() {}
}

/// The threads `ImagesProcessor.willCopyAttachment` reports, from whichever
/// thread each copy ran on.
private final class CopyThreads: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Bool] = []

    func record(_ onMainThread: Bool) {
        lock.lock()
        values.append(onMainThread)
        lock.unlock()
    }

    var onMainThread: [Bool] {
        lock.lock()
        defer { lock.unlock() }
        return values
    }
}
