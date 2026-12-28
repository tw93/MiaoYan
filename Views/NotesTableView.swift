import Carbon
import Cocoa

@MainActor
class NotesTableView: NSTableView {
    @MainActor
    private final class Adapter: NSObject, @preconcurrency NSTableViewDataSource, NSTableViewDelegate {
        unowned let owner: NotesTableView

        init(owner: NotesTableView) {
            self.owner = owner
        }

        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            owner.makeRowView(for: row)
        }

        func numberOfRows(in tableView: NSTableView) -> Int {
            owner.noteList.count
        }

        func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
            owner.heightForRow(row)
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            owner.handleSelectionChange(notification)
        }

        func tableView(_ tableView: NSTableView, objectValueFor tableColumn: NSTableColumn?, row: Int) -> Any? {
            owner.objectValue(forRow: row)
        }

        func tableView(_ tableView: NSTableView, writeRowsWith rowIndexes: IndexSet, to pboard: NSPasteboard) -> Bool {
            owner.writeRows(rowIndexes: rowIndexes, to: pboard)
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            owner.viewForRow(row)
        }
    }

    private lazy var adapter = Adapter(owner: self)
    var noteList = [Note]()
    var defaultCell = NoteCellView()
    var pinnedCell = NoteCellView()
    var storage = Storage.sharedInstance()

    public var loadingQueue = OperationQueue()
    public var fillTimestamp: Int64?
    var suppressTableFill = false
    private var scrollSaveWorkItem: DispatchWorkItem?

    /// Attached before the first draw: a list hidden since launch never draws,
    /// so it had no rows, no selection stood for the open note, and leaving the
    /// preview of another note left the editor on the one before (2026-12-25).
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, dataSource !== adapter else { return }
        dataSource = adapter
        delegate = adapter
    }

    override func draw(_ dirtyRect: NSRect) {
        backgroundColor = Theme.paneBackgroundColor
        super.draw(dirtyRect)
    }

    /// The row menu acts on the selection, so a right-click or Control-click
    /// selects its row and the sand plate marks the target. NSTableView's own
    /// `menu(for:)` also outlined the clicked row, a square white frame around
    /// the whole padded row over that plate (maintainer, 2026-11-30), so the
    /// menu is handed back here without it.
    override func menu(for event: NSEvent) -> NSMenu? {
        let clicked = row(at: convert(event.locationInWindow, from: nil))
        if noteList.indices.contains(clicked), !selectedRowIndexes.contains(clicked) {
            selectRowIndexes(IndexSet(integer: clicked), byExtendingSelection: false)
        }
        return menu
    }

    override func tile() {
        super.tile()
        guard let clipView = superview as? NSClipView,
            let column = tableColumns.first
        else { return }
        let clipWidth = clipView.bounds.width
        if abs(frame.width - clipWidth) > 0.5 {
            setFrameSize(NSSize(width: clipWidth, height: frame.height))
        }
        // Keep the title column narrower than the clip so long note names
        // truncate with a right-side gutter instead of butting against the
        // pane edge. The selection highlight still spans the full row width
        // (it uses the row bounds, not the column).
        let contentRightInset = Theme.Metrics.noteListContentInset
        let availableWidth = max(0, clipWidth - intercellSpacing.width - contentRightInset)
        if availableWidth > 0 {
            column.maxWidth = max(column.maxWidth, availableWidth)
        }
        if abs(column.width - availableWidth) > 0.5 && availableWidth > 0 {
            column.width = availableWidth
        }
        resetHorizontalScroll(in: clipView)
    }

    override func keyUp(with event: NSEvent) {
        guard let vc = window?.contentViewController as? ViewController else {
            super.keyUp(with: event)
            return
        }

        let shouldUseEditorTextContent = vc.shouldUseEditorTextContent

        if EditTextView.note != nil, event.keyCode == kVK_Tab, !event.modifierFlags.contains(.control), shouldUseEditorTextContent {
            vc.focusEditArea()
            vc.editArea.updateTextContainerInset()
        }

        if event.keyCode == kVK_LeftArrow, !vc.sessionMagicPPTMode {
            if let fr = window?.firstResponder, fr.isKind(of: NSTextView.self) {
                super.keyUp(with: event)
                return
            }

            vc.storageOutlineView.window?.makeFirstResponder(vc.storageOutlineView)
            let index = vc.storageOutlineView.selectedRow
            vc.storageOutlineView.selectRowIndexes([index], byExtendingSelection: false)
            deselectNotes()
        }

        if event.keyCode == kVK_RightArrow, !vc.sessionMagicPPTMode {
            if let fr = window?.firstResponder, fr.isKind(of: NSTextView.self) {
                super.keyUp(with: event)
                return
            }

            if selectedRow == -1 && !noteList.isEmpty {
                selectRowIndexes([0], byExtendingSelection: false)
            }

            if EditTextView.note != nil {
                vc.focusEditArea()
                vc.editArea.updateTextContainerInset()
            }
        }

        if event.keyCode == kVK_Escape {
            if let fr = window?.firstResponder, fr === self {
                vc.storageOutlineView.window?.makeFirstResponder(vc.storageOutlineView)
                let index = vc.storageOutlineView.selectedRow
                vc.storageOutlineView.selectRowIndexes([index], byExtendingSelection: false)
                deselectNotes()
            }
        }

        super.keyUp(with: event)
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        true
    }

    func scrollRowToVisible(row: Int, animated: Bool) {
        guard animated else {
            scrollRowToVisible(row)
            return
        }

        guard let clipView = superview as? NSClipView,
            let scrollView = clipView.superview as? NSScrollView
        else {
            assertionFailure("Unexpected NSTableView view hiearchy")
            return
        }

        let visibleRect = clipView.documentVisibleRect
        let rowRect = rect(ofRow: row)

        // Already fully visible – do nothing
        if visibleRect.contains(rowRect) {
            return
        }

        var targetRect = rowRect

        if rowRect.minY < visibleRect.minY {
            targetRect.origin.y = rowRect.minY
        } else {
            targetRect.origin.y = rowRect.maxY - visibleRect.height + 8.0
        }
        targetRect.origin.x = 0

        clipView.animator().setBoundsOrigin(targetRect.origin)
        if scrollView.responds(to: #selector(NSScrollView.flashScrollers)) {
            scrollView.flashScrollers()
        }
    }

    func isRowFullyVisible(_ row: Int) -> Bool {
        guard let clipView = superview as? NSClipView else { return true }
        let visibleRect = clipView.documentVisibleRect
        let rowRect = rect(ofRow: row)
        return visibleRect.contains(rowRect)
    }

    func currentScrollOrigin() -> NSPoint? {
        guard let clipView = superview as? NSClipView else { return nil }
        return clipView.bounds.origin
    }

    func restoreScrollOrigin(_ origin: NSPoint) {
        guard let clipView = superview as? NSClipView else { return }
        clipView.setBoundsOrigin(NSPoint(x: 0, y: origin.y))
    }

    override func mouseDown(with event: NSEvent) {
        UserDataService.instance.searchTrigger = false
        super.mouseDown(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let vc = window?.contentViewController as? ViewController else { return }

        if vc.titleLabel.hasFocus() || vc.editArea.hasFocus() || vc.search.hasFocus() {
            vc.notesTableView.window?.makeFirstResponder(vc.notesTableView)
        }

        UserDataService.instance.searchTrigger = false

        let point = convert(event.locationInWindow, from: nil)
        let i = row(at: point)

        if noteList.indices.contains(i) {
            if !selectedRowIndexes.contains(i) {
                selectRowIndexes(IndexSet(integer: i), byExtendingSelection: false)
                scrollRowToVisible(i)
            }
            super.rightMouseDown(with: event)
        }
    }

    private func makeRowView(for row: Int) -> NSTableRowView? {
        NoteRowView()
    }

    private func heightForRow(_ row: Int) -> CGFloat {
        if row < noteList.count {
            let note = noteList[row]
            note.dealContent()
        }
        return CGFloat(52)
    }

    private func handleSelectionChange(_ notification: Notification) {
        let timestamp = Date().toMillis()
        fillTimestamp = timestamp

        guard let vc = window?.contentViewController as? ViewController else { return }

        // Block note switching during an export. The PDF/PNG/HTML export
        // pipelines capture the live preview's outerHTML and snapshot
        // dimensions; if the user switches notes mid-export, the output's
        // filename comes from one note and the body from another. Toast
        // and re-select the previous row so the user gets explicit
        // feedback instead of a silently-mislabeled file.
        if vc.isExportingNote {
            if let currentNote = EditTextView.note,
                let row = self.getIndex(currentNote),
                row != self.selectedRow
            {
                self.selectRowIndexes([row], byExtendingSelection: false)
            }
            vc.toast(message: I18n.str("Can't switch notes while exporting"), style: .failure)
            return
        }

        if let pendingChange = UserDataService.instance.pendingTitleChange {
            let title = pendingChange.title
            let note = pendingChange.note
            if !title.isEmpty && note.getFileName() != title {
                vc.saveTitle(title, to: note)
            }
            UserDataService.instance.pendingTitleChange = nil
        }

        if vc.editArea.isSearchBarVisible {
            vc.editArea.hideSearchBar(restoreFocus: false)
        }
        vc.editArea.markdownView?.hideSearchBar()

        if noteList.indices.contains(selectedRow) {
            let note = noteList[selectedRow]
            if let currentNote = EditTextView.note, currentNote != note, vc.shouldUseEditorTextContent {
                // Tripwire: only persist the buffer when it actually belongs to
                // the outgoing note. The pre-#543 version compared
                // EditTextView.note against itself and could never fire.
                if vc.editArea.storageNote === currentNote {
                    // Only a buffer that differs is written: an untouched note
                    // would otherwise be rewritten on every switch, re-encoding
                    // legacy files and bumping their dates for nothing.
                    if vc.editArea.string != currentNote.content.string || currentNote.needsSave {
                        vc.editArea.saveTextStorageContent(to: currentNote)
                        currentNote.save(content: currentNote.content)
                    }
                } else {
                    let mismatch = NSError(
                        domain: "com.tw93.miaoyan.race",
                        code: 2,
                        userInfo: [NSLocalizedDescriptionKey: "textStorage owner drift in tableViewSelectionDidChange"])
                    AppDelegate.trackError(mismatch, context: "NotesTableView.tableViewSelectionDidChange.ownerGuard")
                }
            }

            if !suppressSelectionSideEffects {
                saveScrollPosition()
            }

            if !suppressTableFill, !UserDataService.instance.shouldBlockEditAreaUpdate() {
                vc.editArea.fill(note: note, options: .silent)
                // A search result opens at its first match; the preview jumps
                // through MPreviewView.syncActiveListSearch. The mode flags can read
                // preview while split is on screen at launch, so the pane
                // the window shows decides. A note not read yet fills after a
                // load, so the jump waits until the editor holds it.
                if vc.editorContentSplitView?.displayMode != .previewOnly {
                    let editor = vc.editArea!
                    editor.whenHolding(note) {
                        guard editor.storageNote === note,
                            editor.scrollToFirstSearchMatchIfNeeded(search: editor.getSearchText())
                        else { return }
                        // The split preview drops an editor scroll while it
                        // loads the note, so it follows once it shows it.
                        guard vc.editorContentSplitView?.displayMode == .sideBySide else { return }
                        editor.markdownView?.runWhenShowing(note) { vc.syncPreviewToEditor() }
                    }
                }
            }
        } else {
            // UX: Auto-select first note to avoid empty editor (unified behavior).
            // suppressSelectionSideEffects guards the brief window between
            // removeAndReselect's removeByNotes and its explicit
            // selectRowIndexes(target). Without this guard the auto-select
            // fallback would race the deterministic target selection through
            // ensureNoteSelection -> selectRow(0) on a DispatchQueue.main.async,
            // producing a row-0 flash for one frame before the right row lands.
            guard !suppressSelectionSideEffects else { return }
            if !noteList.isEmpty {
                // Prefer the note that was open (lastSelectedURL follows every
                // fill). A list reload that clears the selection otherwise
                // jumped to the first row, which is how launch lost the note
                // it had just restored; a folder without that note still
                // falls back to its first row.
                vc.ensureNoteSelection(preferLastSelected: true)
            } else {
                vc.editArea.clear()
            }
        }
    }

    private func objectValue(forRow row: Int) -> Any? {
        if noteList.indices.contains(row) {
            return noteList[row]
        }
        return nil
    }

    private func writeRows(rowIndexes: IndexSet, to pboard: NSPasteboard) -> Bool {
        if let data = try? NSKeyedArchiver.archivedData(withRootObject: rowIndexes, requiringSecureCoding: false) {
            let type = NSPasteboard.PasteboardType(rawValue: "notesTable")
            pboard.declareTypes([type], owner: self)
            pboard.setData(data, forType: type)
        }

        return true
    }

    private func selectedRowSafe() -> Int {
        if Thread.isMainThread { return selectedRow }
        var value = -1
        DispatchQueue.main.sync { value = self.selectedRow }
        return value
    }

    private func selectedRowIndexesSafe() -> IndexSet {
        if Thread.isMainThread { return selectedRowIndexes }
        var value = IndexSet()
        DispatchQueue.main.sync { value = self.selectedRowIndexes }
        return value
    }

    func getNoteFromSelectedRow() -> Note? {
        var note: Note?
        let selected = selectedRowSafe()

        if selected < 0 {
            return nil
        }

        if noteList.indices.contains(selected) {
            note = noteList[selected]
        }

        return note
    }

    func getSelectedNote() -> Note? {
        var note: Note?
        let row = selectedRowSafe()
        if noteList.indices.contains(row) {
            note = noteList[row]
        }
        return note
    }

    func getSelectedNotes() -> [Note]? {
        var notes = [Note]()

        let rows = selectedRowIndexesSafe()
        for row in rows where noteList.indices.contains(row) {
            notes.append(noteList[row])
        }

        if notes.isEmpty {
            return nil
        }

        return notes
    }

    public func deselectNotes() {
        deselectAll(nil)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if [kVK_ANSI_8].contains(Int(event.keyCode)), event.modifierFlags.contains(.command) {
            return true
        }

        if event.modifierFlags.contains(.control), event.keyCode == kVK_Tab {
            return true
        }

        if event.keyCode == kVK_ANSI_M, event.modifierFlags.contains(.command), event.modifierFlags.contains(.shift) {
            return true
        }

        return false
    }

    private func viewForRow(_ row: Int) -> NSView? {
        guard noteList.indices.contains(row) else {
            return nil
        }

        let note = noteList[row]
        if note.isPinned {
            pinnedCell = makeCell(note: note)
            return pinnedCell
        }

        defaultCell = makeCell(note: note)
        return defaultCell
    }

    func makeCell(note: Note) -> NoteCellView {
        let cell = makeView(withIdentifier: NSUserInterfaceItemIdentifier(rawValue: "NoteCellView"), owner: self) as! NoteCellView

        cell.configure(note: note)
        cell.attachHeaders(note: note)

        return cell
    }

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        if clickedRow > -1, selectedRow < 0 {
            selectRowIndexes([clickedRow], byExtendingSelection: false)
        }

        if selectedRow < 0 {
            return
        }

        guard let vc = window?.contentViewController as? ViewController else {
            return
        }
        vc.loadMoveMenu()
    }

    func getIndex(_ note: Note) -> Int? {
        if let index = noteList.firstIndex(where: { $0 === note }) {
            return index
        }
        return nil
    }

    func selectNext() {
        UserDataService.instance.searchTrigger = false

        selectRow(selectedRow + 1)
    }

    func selectPrev() {
        UserDataService.instance.searchTrigger = false

        selectRow(selectedRow - 1)
    }

    private var suppressSelectionSideEffects = false

    /// The caller fills the editor itself, with its own search or handoff options.
    func selectForExplicitFill(_ index: Int) {
        guard noteList.indices.contains(index) else { return }
        let previous = suppressTableFill
        suppressTableFill = true
        defer { suppressTableFill = previous }
        selectRowIndexes([index], byExtendingSelection: false)
    }

    func selectRow(_ i: Int, ensureVisible: Bool = true, suppressSideEffects: Bool = false) {
        guard noteList.indices.contains(i) else { return }
        DispatchQueue.main.async {
            let previousSuppression = self.suppressSelectionSideEffects
            if suppressSideEffects {
                self.suppressSelectionSideEffects = true
            }
            self.selectRowIndexes([i], byExtendingSelection: false)
            if suppressSideEffects {
                self.suppressSelectionSideEffects = previousSuppression
            }
            guard ensureVisible else { return }
            if !self.isRowFullyVisible(i) {
                self.scrollRowToVisible(i)
            }
        }
    }

    func setSelected(note: Note, ensureVisible: Bool = true, suppressSideEffects: Bool = false) {
        if let i = getIndex(note) {
            selectRow(i, ensureVisible: ensureVisible, suppressSideEffects: suppressSideEffects)
        }
    }

    func removeByNotes(notes: [Note]) {
        for note in notes {
            if let i = noteList.firstIndex(where: { $0 === note }) {
                let indexSet = IndexSet(integer: i)
                noteList.remove(at: i)
                removeRows(at: indexSet, withAnimation: .slideDown)
            }
        }
    }

    /// Atomic delete-and-reselect for the active row(s).
    /// Without this helper, `removeByNotes` triggers a tableViewSelectionDidChange
    /// with selectedRow = -1, which the else-branch of handleSelectionChange
    /// turns into a synchronous `ensureNoteSelection()` -> auto-select row 0,
    /// then the caller's own `selectRow(originalRow)` jumps a second time.
    /// Two highlight flashes in two frames.
    ///
    /// We compute the deterministic next row before the removal, suppress the
    /// auto-select-first side effect for the duration of removeRows, and then
    /// commit the next row in the same synchronous stretch.
    func removeAndReselect(notes: [Note], originalRow: Int) {
        let removedAbove = noteList.prefix(max(originalRow, 0))
            .filter { n in notes.contains(where: { $0 === n }) }
            .count
        let prospective = max(originalRow - removedAbove, 0)

        // Keep suppression on for the whole sequence: removeByNotes synchronously
        // fires selectionDidChange with selectedRow=-1 between the row removal
        // and our explicit reselection below. Without this, the else branch of
        // handleSelectionChange would call ensureNoteSelection -> selectRow(0)
        // (async via DispatchQueue.main.async), producing a row-0 highlight
        // flash one frame before the deterministic target lands.
        let previousSuppression = suppressSelectionSideEffects
        suppressSelectionSideEffects = true
        defer { suppressSelectionSideEffects = previousSuppression }

        removeByNotes(notes: notes)

        guard !noteList.isEmpty else {
            return
        }

        let target = min(prospective, noteList.count - 1)
        if selectedRow != target {
            // Briefly drop suppression so the selectRowIndexes-driven
            // selectionDidChange runs the IF branch's fill(note:.silent),
            // which is exactly the editor refresh we want for the new row.
            suppressSelectionSideEffects = previousSuppression
            selectRowIndexes([target], byExtendingSelection: false)
            suppressSelectionSideEffects = true
            if !isRowFullyVisible(target) {
                scrollRowToVisible(target)
            }
        }
    }

    /// Returns how many notes could not be moved back.
    @discardableResult
    func unDelete(_ way: TrashReturn) -> Int {
        // Moved first: a failed move leaves the note where it is, listed in the Trash.
        way.perform { src, dst in
            // Deleting filed the history under the Trash path; bring it back.
            NoteVersionManager.shared.moveVersions(from: src, to: dst)
            if let note = storage.getBy(url: src) {
                storage.removeBy(note: note)
            }
        }
    }

    /// Computes where `note` belongs in `list` under the active sort order.
    func sortedInsertionIndex(for note: Note, in list: [Note], storage: Storage, filter: String) -> Int {
        storage.inserting([note], into: list, filter: filter).rows.first ?? list.count
    }

    public func insertNew(note: Note) {
        insertNew(notes: [note])
    }

    /// Puts every note of a batch in its place with one pass over the list.
    func insertNew(notes: [Note]) {
        guard let vc = window?.contentViewController as? ViewController else {
            return
        }

        let filter = vc.search.stringValue
        // A list reloaded since they arrived already holds them.
        let missing = { (list: [Note]) -> [Note] in
            let listed = Set(list.map(ObjectIdentifier.init))
            return notes.filter { !listed.contains(ObjectIdentifier($0)) }
        }
        if let filtered = vc.filteredNoteList {
            vc.filteredNoteList = vc.storage.inserting(missing(filtered), into: filtered, filter: filter).list
        }
        let inserted = vc.storage.inserting(missing(noteList), into: noteList, filter: filter)
        guard !inserted.rows.isEmpty else { return }
        noteList = inserted.list

        beginUpdates()
        insertRows(at: inserted.rows, withAnimation: .effectFade)
        reloadData(forRowIndexes: inserted.rows, columnIndexes: [0])
        endUpdates()
        // A note that arrives without being opened (undo, a file from Finder
        // or iCloud) still ends the empty state.
        vc.updateEmptyEditArea()
    }

    override func keyDown(with event: NSEvent) {
        let vc = window?.contentViewController as? ViewController
        if vc?.sessionMagicPPTMode == true {
            return
        }
        if event.modifierFlags.contains(.control),
            !event.modifierFlags.contains(.option), event.modifierFlags.contains(.shift), event.keyCode == kVK_ANSI_P
        {
            vc?.exportPdf(self)
            return
        }

        if event.modifierFlags.contains(.control), !event.modifierFlags.contains(.option), event.modifierFlags.contains(.shift), event.keyCode == kVK_ANSI_I {
            vc?.exportImage(self)
            return
        }

        if event.modifierFlags.contains(.control), !event.modifierFlags.contains(.option), event.modifierFlags.contains(.shift), event.keyCode == kVK_ANSI_W {
            vc?.exportWord(self)
            return
        }

        if event.modifierFlags.contains(.option), event.modifierFlags.contains(.control), event.modifierFlags.contains(.shift), event.keyCode == kVK_ANSI_P {
            vc?.exportMiaoYanPPT(self)
            return
        }

        // ViewController's local key monitor has already run handleKeyDown
        // for this event; running it again here fired list shortcuts twice
        // (Option-Command-I opened and closed the info popover at once).
        super.keyDown(with: event)
    }

    public func reloadRow(note: Note) {
        let storedTitle = note.title

        note.invalidateRowCache()
        if note.title.isEmpty && !storedTitle.isEmpty {
            note.title = storedTitle
        }

        // A note that is not listed has no row to refresh. Reloading the whole
        // table for it dropped the selection whenever a note in another folder
        // changed on disk.
        guard let row = noteList.firstIndex(where: { $0 === note }) else { return }

        reloadData(forRowIndexes: IndexSet(integer: row), columnIndexes: IndexSet(integer: 0))
    }

    /// Refreshes a note's row after its title changed and, when sorted by
    /// title, immediately moves the row into its new sorted position instead
    /// of waiting for a relaunch.
    public func refreshRowAfterTitleChange(note: Note, storage: Storage, filter: String = "") {
        refreshRowAndReposition(note: note, storage: storage, filter: filter, shouldReposition: UserDefaultsManagement.sort == .title)
    }

    /// Refreshes a note's row after an external / iCloud change and, when
    /// sorted by modification date, moves the row into its new sorted position
    /// without dropping the active selection.
    public func refreshRowAfterExternalChange(note: Note, storage: Storage, filter: String = "") {
        let sort = UserDefaultsManagement.sort
        let shouldReposition = sort == .modificationDate || sort == .none
        refreshRowAndReposition(note: note, storage: storage, filter: filter, shouldReposition: shouldReposition)
    }

    private func refreshRowAndReposition(note: Note, storage: Storage, filter: String, shouldReposition: Bool) {
        let storedTitle = note.title

        note.invalidateRowCache()
        if note.title.isEmpty && !storedTitle.isEmpty {
            note.title = storedTitle
        }

        guard let oldRow = noteList.firstIndex(where: { $0 === note }) else { return }

        guard shouldReposition else {
            reloadData(forRowIndexes: IndexSet(integer: oldRow), columnIndexes: IndexSet(integer: 0))
            return
        }

        // Only the shown list is sorted again; the others just move the note.
        let moved = { (list: [Note]) -> [Note] in
            guard list.contains(where: { $0 === note }) else { return list }
            return storage.inserting([note], into: list.filter { $0 !== note }, filter: filter).list
        }
        storage.noteList = moved(storage.noteList)
        if let vc = window?.contentViewController as? ViewController, let filtered = vc.filteredNoteList {
            vc.filteredNoteList = moved(filtered)
        }

        let resorted = storage.sortNotes(noteList: noteList, filter: filter)
        guard let newRow = resorted.firstIndex(where: { $0 === note }) else {
            reloadData(forRowIndexes: IndexSet(integer: oldRow), columnIndexes: IndexSet(integer: 0))
            return
        }

        if newRow == oldRow {
            noteList = resorted
            reloadData(forRowIndexes: IndexSet(integer: oldRow), columnIndexes: IndexSet(integer: 0))
            return
        }

        var singleMove = noteList
        let movedNote = singleMove.remove(at: oldRow)
        singleMove.insert(movedNote, at: newRow)
        let isSingleRowMove = zip(singleMove, resorted).allSatisfy(===)
        let wasSelected = selectedRowIndexes.contains(oldRow)
        noteList = resorted

        if isSingleRowMove, numberOfRows == resorted.count {
            beginUpdates()
            moveRow(at: oldRow, to: newRow)
            endUpdates()
            reloadData(forRowIndexes: IndexSet(integer: newRow), columnIndexes: IndexSet(integer: 0))
            if wasSelected {
                scrollRowToVisible(newRow)
            }
        } else {
            reloadData()
            if wasSelected {
                selectRowIndexes(IndexSet(integer: newRow), byExtendingSelection: false)
                scrollRowToVisible(newRow)
            }
        }
    }

    // MARK: - Scroll Position Memory
    func saveScrollPosition() {
        guard let clipView = superview as? NSClipView else { return }

        // Cancel previous pending save
        scrollSaveWorkItem?.cancel()

        let scrollPosition = clipView.bounds.origin.y
        let contextURL = currentScrollContextURL()

        let workItem = DispatchWorkItem {
            UserDefaultsManagement.setNotesTableScrollPosition(scrollPosition, for: contextURL)
        }

        scrollSaveWorkItem = workItem
        // Debounce for 0.8 seconds to avoid frequent writes during rapid scrolling
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: workItem)
    }

    @discardableResult
    func restoreScrollPosition(ensureSelectionVisible: Bool = true) -> Bool {
        let contextURL = currentScrollContextURL()
        let savedPosition = UserDefaultsManagement.notesTableScrollPosition(for: contextURL)
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let newOrigin = NSPoint(x: 0, y: savedPosition)
            self.restoreScrollOrigin(newOrigin)
            guard ensureSelectionVisible else { return }
            let selectedRow = self.selectedRowSafe()
            if selectedRow >= 0, !self.isRowFullyVisible(selectedRow) {
                self.scrollRowToVisible(row: selectedRow, animated: false)
            }
        }
        return savedPosition > 0
    }

    private func resetHorizontalScroll(in clipView: NSClipView) {
        guard clipView.bounds.origin.x != 0 else { return }
        clipView.scroll(to: NSPoint(x: 0, y: clipView.bounds.origin.y))
        (clipView.superview as? NSScrollView)?.reflectScrolledClipView(clipView)
    }

    private func currentScrollContextURL() -> URL? {
        if let vc = window?.contentViewController as? ViewController,
            let sidebar = vc.storageOutlineView
        {
            let selectedRow = sidebar.selectedRow
            if selectedRow >= 0,
                let item = sidebar.item(atRow: selectedRow) as? SidebarItem
            {
                if let project = item.project {
                    return project.url
                }
                if item.type == .All {
                    return nil
                }
            }
        }

        if let selectedNote = getSelectedNote() {
            return selectedNote.project.url
        }

        return UserDataService.instance.lastProject
    }
}
