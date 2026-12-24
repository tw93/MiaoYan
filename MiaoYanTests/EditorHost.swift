import AppKit
import XCTest

@testable import MiaoYan

/// An editor set up as `ViewController` sets up the window's, in a scroll view
/// of its own, that saves what is typed into the note it shows. A test holds
/// on to it: the text view's delegate is weak.
@MainActor
final class EditorHost: NSObject, NSTextViewDelegate {
    private final class OneRow: NSObject, NSTableViewDataSource {
        func numberOfRows(in tableView: NSTableView) -> Int { 1 }
    }

    private let rows = OneRow()
    let scrollView = EditorScrollView(frame: NSRect(x: 0, y: 0, width: 600, height: 600))
    let textView = EditTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 600))

    override init() {
        super.init()
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.allowsUndo = true
        textView.importsGraphics = true
        textView.configureOnLoad()
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.textStorage?.delegate = textView.textStorage
        textView.followWidthForTables()
        textView.layoutManager?.defaultAttachmentScaling = .scaleProportionallyDown
        textView.defaultParagraphStyle = NSTextStorage.getParagraphStyle()
        textView.isEditable = false
        textView.delegate = self
        scrollView.hasVerticalScroller = true
        scrollView.documentView = textView
    }

    /// The list's fill of a note just selected.
    func show(_ note: Note) {
        textView.fill(note: note, options: .silent)
    }

    /// A window controller around this editor with `note` selected in its list.
    func windowController(selecting note: Note) -> ViewController {
        let controller = ViewController()
        controller.view = NSView(frame: scrollView.frame)
        controller.view.addSubview(scrollView)
        controller.editArea = textView
        controller.editAreaScroll = scrollView
        controller.titleLabel = TitleTextField(frame: .zero)
        controller.titleLabel.stringValue = note.getTitleWithoutLabel()
        controller.formatButton = NSButton(frame: .zero)
        controller.notesListCustomView = NSView()
        controller.titleBarView = TitleBarView(frame: .zero)
        controller.search = SearchTextField(frame: .zero)
        let table = NotesTableView(frame: .zero)
        table.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("note")))
        table.dataSource = rows
        table.noteList = [note]
        controller.notesTableView = table
        table.reloadData()
        table.selectRowIndexes([0], byExtendingSelection: false)
        return controller
    }

    func textDidChange(_ notification: Notification) {
        guard let note = EditTextView.note, textView.storageNote === note else { return }
        textView.saveTextStorageContent(to: note)
        note.save(content: note.content)
    }

    func undoManager(for view: NSTextView) -> UndoManager? {
        EditTextView.note?.undoManager
    }
}
