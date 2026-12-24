import Cocoa
import MiaoYanCore

@MainActor
class EditorMenuManager {
    private weak var textView: EditTextView?

    init(textView: EditTextView) {
        self.textView = textView
    }

    /// The window's editor. Replaced in tests.
    static var windowEditor: () -> EditTextView? = { ViewController.shared()?.editArea }

    /// The editor a command acts on. The storyboard's Format menu targets a
    /// stand-in EditTextView in the Application scene, which sits in no window
    /// and never has focus, so its commands go to the window's editor.
    private var editor: EditTextView? {
        guard let textView else { return nil }
        if textView.window == nil, let windowEditor = Self.windowEditor() {
            return windowEditor
        }
        return textView
    }

    func performFormattingAction(_ action: FormattingAction) {
        guard let editArea = editor,
            let note = editArea.storageNote ?? EditTextView.note,
            editArea.hasFocus(), editArea.isEditable, !editArea.hasMarkedText()
        else { return }
        if let vc = ViewController.shared(),
            vc.sessionPreviewMode || vc.sessionPresentationMode || vc.sessionMagicPPTMode
        {
            return
        }

        let formatter = TextFormatter(textView: editArea, note: note, shouldScanMarkdown: action.shouldScanMarkdown)

        switch action {
        case .mark(let mark):
            formatter.toggle(mark)
        case .line(let kind):
            formatter.toggle(kind)
        case .link:
            formatter.link()
        case .todo:
            formatter.toggleTodo()
        case .codeBlock:
            formatter.codeBlock()
        case .divider:
            formatter.divider()
        }
    }

    func insertFileOrImage() {
        guard let note = EditTextView.note else { return }

        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.canCreateDirectories = true

        panel.begin { result in
            if result == NSApplication.ModalResponse.OK {
                self.handleFileSelection(urls: panel.urls, note: note)
            }
        }
    }

    private func handleFileSelection(urls: [URL], note: Note) {
        guard let textView = editor else { return }

        let clipboardManager = ClipboardManager(textView: textView)
        let last = urls.last

        for url in urls {
            if clipboardManager.saveFile(url: url, in: note) {
                if last != url {
                    textView.insertNewline(nil)
                    if let vc = ViewController.shared() {
                        vc.notesTableView.reloadRow(note: note)
                    }
                }
            }

            if url != urls.last {
                textView.insertNewline(nil)
            }
        }
    }

    func togglePreview() {
        guard let vc = ViewController.shared() else { return }
        vc.togglePreview()
    }

    func formatText() {
        guard let vc = ViewController.shared() else { return }
        vc.formatText()
    }

    func cleanTypography() {
        guard let vc = ViewController.shared() else { return }
        vc.cleanTypography(nil)
    }

    func togglePresentation() {
        guard let vc = ViewController.shared() else { return }
        vc.togglePresentation()
    }

    func toggleTOC() {
        guard let vc = ViewController.shared() else { return }
        vc.toggleTOC(self)
    }
}

enum FormattingAction {
    case mark(InlineMark)
    case line(LineEdits.LineKind)
    case link
    case todo
    case codeBlock
    case divider

    var shouldScanMarkdown: Bool {
        switch self {
        case .todo:
            return false
        default:
            return true
        }
    }
}

// MARK: - Line Menu Actions

/// Format > Heading 1 to Divider, by the edits the iPhone's bar makes. They
/// go to the first responder, as the Table menu's do.
extension EditTextView {
    @IBAction func headingMenu(_ sender: NSMenuItem) { formatLines(.line(.heading(sender.tag))) }
    @IBAction func bulletedListMenu(_ sender: Any) { formatLines(.line(.bullet)) }
    @IBAction func numberedListMenu(_ sender: Any) { formatLines(.line(.numbered)) }
    @IBAction func quoteMenu(_ sender: Any) { formatLines(.line(.quote)) }
    @IBAction func dividerMenu(_ sender: Any) { formatLines(.divider) }

    private func formatLines(_ action: FormattingAction) {
        EditorMenuManager(textView: self).performFormattingAction(action)
    }
}

// MARK: - Table Menu Actions

/// Format > Table. The items go to the first responder, so they reach the
/// editor that has the focus in either window and are off anywhere else.
extension EditTextView {
    @IBAction func insertTableRowAbove(_ sender: Any) { runTableCommand(.insertRowAbove) }
    @IBAction func insertTableRowBelow(_ sender: Any) { runTableCommand(.insertRowBelow) }
    @IBAction func insertTableColumnLeft(_ sender: Any) { runTableCommand(.insertColumnLeft) }
    @IBAction func insertTableColumnRight(_ sender: Any) { runTableCommand(.insertColumnRight) }
    @IBAction func deleteTableRow(_ sender: Any) { runTableCommand(.deleteRow) }
    @IBAction func deleteTableColumn(_ sender: Any) { runTableCommand(.deleteColumn) }
    @IBAction func alignTableColumnLeft(_ sender: Any) { runTableCommand(.align(.left)) }
    @IBAction func alignTableColumnCenter(_ sender: Any) { runTableCommand(.align(.center)) }
    @IBAction func alignTableColumnRight(_ sender: Any) { runTableCommand(.align(.right)) }

    /// The Table menu's commands, each on only where it has something to
    /// act on: the caret in a table, and for Delete Row a row under the
    /// header, for Delete Column a second column.
    static let tableCommands: [Selector: TableEditing.Command] = [
        #selector(insertTableRowAbove(_:)): .insertRowAbove,
        #selector(insertTableRowBelow(_:)): .insertRowBelow,
        #selector(insertTableColumnLeft(_:)): .insertColumnLeft,
        #selector(insertTableColumnRight(_:)): .insertColumnRight,
        #selector(deleteTableRow(_:)): .deleteRow,
        #selector(deleteTableColumn(_:)): .deleteColumn,
        #selector(alignTableColumnLeft(_:)): .align(.left),
        #selector(alignTableColumnCenter(_:)): .align(.center),
        #selector(alignTableColumnRight(_:)): .align(.right),
    ]

    fileprivate func runTableCommand(_ command: TableEditing.Command) {
        guard isEditable, !hasMarkedText(), let note = storageNote ?? EditTextView.note else { return }
        breakUndoCoalescing()
        if TextFormatter(textView: self, note: note, shouldScanMarkdown: false).tableEdit(command) {
            saveCursorPosition()
        }
    }

    override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if let action = menuItem.action, let command = EditTextView.tableCommands[action] {
            guard isEditable, !hasMarkedText(), let storage = textStorage else { return false }
            return TableEditing.edit(command, in: storage.mutableString, selection: selectedRange(), codeLines: storage.codeLines) != nil
        }
        return super.validateMenuItem(menuItem)
    }
}

// MARK: - Window Undo

extension EditTextView {
    /// The undo manager Edit > Undo reaches through the window. Another text field keeps the list's,
    /// and so does the list or the sidebar (`inList`) while the list holds a
    /// delete to put back. Anywhere else, the split preview or the toolbar,
    /// Command-Z undoes the typing of the note on screen: it went to the
    /// list's and did nothing, so a click on the preview left the note's undo
    /// out of reach (2026-11-22).
    static func windowUndoManager(firstResponder: NSResponder?, inList: Bool, editor: EditTextView?, list: UndoManager) -> UndoManager {
        if let text = firstResponder as? NSTextView, !(text is EditTextView) { return list }
        if inList, list.canUndo || list.canRedo { return list }
        guard let editor, editor.isEditable, let note = editor.storageNote, editor.window != nil,
            !editor.isHiddenOrHasHiddenAncestor, editor.visibleRect.width > 1, editor.visibleRect.height > 1
        else { return list }
        return note.undoManager
    }

    /// Edit > Undo and Redo for a responder that sends them to `manager`
    /// itself: enabled when there is something to undo, titled as the
    /// manager names it. Nil for any other item.
    static func validateUndo(_ item: NSValidatedUserInterfaceItem, undo: Selector, redo: Selector, manager: UndoManager?) -> Bool? {
        let isUndo = item.action == undo
        guard isUndo || item.action == redo else { return nil }
        guard let manager else { return false }
        (item as? NSMenuItem)?.title = isUndo ? manager.undoMenuItemTitle : manager.redoMenuItemTitle
        return isUndo ? manager.canUndo : manager.canRedo
    }
}
