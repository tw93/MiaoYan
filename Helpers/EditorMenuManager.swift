import Cocoa
import MiaoYanCore

@MainActor
class EditorMenuManager {
    private weak var textView: EditTextView?

    init(textView: EditTextView) {
        self.textView = textView
    }

    /// The editor of the storyboard window. Replaced in tests.
    static var windowEditor: () -> EditTextView? = { ViewController.shared()?.editArea }

    /// The editor a command acts on. The storyboard's Format menu targets a
    /// stand-in EditTextView in the Application scene, which sits in no window
    /// and never has focus, so its commands go to the window's editor; the
    /// shell's editor is in a window and acts on itself.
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
            editArea.hasFocus()
        else { return }
        if !editArea.isShellHosted, let vc = ViewController.shared(),
            vc.sessionPreviewMode || vc.sessionPresentationMode || vc.sessionMagicPPTMode
        {
            return
        }

        let formatter = TextFormatter(textView: editArea, note: note, shouldScanMarkdown: action.shouldScanMarkdown)

        switch action {
        case .bold:
            formatter.bold()
        case .italic:
            formatter.italic()
        case .link:
            formatter.link()
        case .todo:
            formatter.toggleTodo()
        case .underline:
            formatter.underline()
        case .deleteline:
            formatter.deleteline()
        case .inlineCode:
            formatter.backTick()
        case .codeBlock:
            formatter.codeBlock()
        }
    }

    func insertCodeBlock() {
        guard let textView = editor else { return }

        let currentRange = textView.selectedRange()

        if currentRange.length > 0 {
            let mutable = NSMutableAttributedString(string: "```\n")
            if let substring = textView.attributedSubstring(forProposedRange: currentRange, actualRange: nil) {
                mutable.append(substring)

                if substring.string.last != Character("\n") {
                    mutable.append(NSAttributedString(string: "\n"))
                }
            }

            mutable.append(NSAttributedString(string: "```\n"))

            EditTextView.shouldForceRescan = true
            textView.insertText(mutable, replacementRange: currentRange)
            textView.setSelectedRange(NSRange(location: currentRange.location + 3, length: 0))
            return
        }

        if textView.textStorage?.length == 0 {
            EditTextView.shouldForceRescan = true
        }

        textView.insertText("```\n\n```\n", replacementRange: currentRange)
        textView.setSelectedRange(NSRange(location: currentRange.location + 3, length: 0))
    }

    func insertCodeSpan() {
        guard let textView = editor else { return }

        let currentRange = textView.selectedRange()

        if currentRange.length > 0 {
            let mutable = NSMutableAttributedString(string: "`")
            if let substring = textView.attributedSubstring(forProposedRange: currentRange, actualRange: nil) {
                mutable.append(substring)
            }

            mutable.append(NSAttributedString(string: "`"))

            EditTextView.shouldForceRescan = true
            textView.insertText(mutable, replacementRange: currentRange)
            return
        }

        textView.insertText("``", replacementRange: currentRange)
        textView.setSelectedRange(NSRange(location: currentRange.location + 1, length: 0))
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
    case bold
    case italic
    case link
    case todo
    case underline
    case deleteline
    case inlineCode
    case codeBlock

    var shouldScanMarkdown: Bool {
        switch self {
        case .todo:
            return false
        default:
            return true
        }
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
    /// The undo manager Edit > Undo reaches through the window, for both the
    /// storyboard window and the shell. Another text field keeps the list's,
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
