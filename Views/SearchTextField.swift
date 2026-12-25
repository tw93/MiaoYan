import Carbon.HIToolbox
import Cocoa

class SearchFieldCell: NSSearchFieldCell {
    static let height: CGFloat = 30
    static let padding: CGFloat = 12
    private static let lineHeight: CGFloat = 17.0
    /// The placeholder and field editor sat slightly high; nudge the text rect
    /// down. The control is flipped (y grows downward) so a positive value
    /// moves the text down on screen.
    private static let verticalNudge: CGFloat = 2.0

    override var cellSize: NSSize {
        var size = super.cellSize
        size.height = Self.height
        return size
    }

    override func draw(withFrame cellFrame: NSRect, in controlView: NSView) {
        let insetFrame = cellFrame.insetBy(dx: 0.5, dy: 0.5)
        drawBackground(in: insetFrame)
        drawBorder(in: insetFrame, appearance: controlView.effectiveAppearance)
        drawInterior(withFrame: cellFrame, in: controlView)
    }

    private func drawBackground(in frame: NSRect) {
        let path = NSBezierPath(roundedRect: frame, xRadius: Self.height / 2, yRadius: Self.height / 2)
        (NSColor(named: "mainBackground") ?? NSColor.controlBackgroundColor).setFill()
        path.fill()
    }

    private func drawBorder(in frame: NSRect, appearance: NSAppearance?) {
        // One quiet hairline border in every state. Focus is shown by the text
        // cursor, not by an accent ring, so the field stays calm when active.
        let path = NSBezierPath(roundedRect: frame, xRadius: Self.height / 2, yRadius: Self.height / 2)
        Theme.hairlineColor.resolvedColor(for: appearance).setStroke()
        path.lineWidth = 1.0
        path.stroke()
    }

    override func searchTextRect(forBounds rect: NSRect) -> NSRect {
        return NSRect(
            x: rect.origin.x + Self.padding,
            y: rect.origin.y + (rect.height - Self.lineHeight) / 2 + Self.verticalNudge,
            width: rect.width - Self.padding * 2,
            height: Self.lineHeight
        )
    }

    override func drawingRect(forBounds rect: NSRect) -> NSRect {
        // Same as searchTextRect for placeholder
        return searchTextRect(forBounds: rect)
    }
}

class SearchTextField: NSSearchField, NSSearchFieldDelegate {
    public var vcDelegate: ViewController!

    private var filterQueue = OperationQueue()
    private var searchTimer = Timer()

    public var selectedRange = NSRange()

    public var timestamp: Int64?
    private var lastQueryLength: Int = 0

    /// The library's tags, offered while the field is empty or holds a tag.
    let tagStrip = TagStripView(frame: .zero)
    private let libraryTags = LibraryTags()
    private var rankedTags: [String] = []
    /// Put away by Escape or by a choice, until the text changes.
    private var isTagStripDismissed = false

    override var intrinsicContentSize: NSSize {
        var size = super.intrinsicContentSize
        size.height = SearchFieldCell.height
        return size
    }

    override func setFrameSize(_ newSize: NSSize) {
        var adjustedSize = newSize
        adjustedSize.height = SearchFieldCell.height
        super.setFrameSize(adjustedSize)
    }

    override func awakeFromNib() {
        super.awakeFromNib()
        MainActor.assumeIsolated {
            configureSearchField()
        }
    }

    override func becomeFirstResponder() -> Bool {
        let result = super.becomeFirstResponder()
        needsDisplay = true
        if result {
            isTagStripDismissed = false
            readTags()
            // The field editor takes over once this returns.
            DispatchQueue.main.async { [weak self] in self?.refreshTagStrip() }
        }
        return result
    }

    override func textDidEndEditing(_ notification: Notification) {
        super.textDidEndEditing(notification)
        // Putting the tags away moves the list up. After a click that waits
        // until a second one could no longer come, or it would land on
        // another note than the first.
        guard NSEvent.pressedMouseButtons != 0 else { return tagStrip.show([]) }
        DispatchQueue.main.asyncAfter(deadline: .now() + NSEvent.doubleClickInterval) { [weak self] in self?.refreshTagStrip() }
    }

    // MARK: - Tags

    /// Reads the notes changed since the last time, off the main thread.
    private func readTags() {
        let files = AppEnvironment.current.storage.noteList
            .filter { !$0.isTrash() && $0.project.showInCommon && !$0.project.isExternal }
            .map { LibraryTags.File(url: $0.url, modified: $0.modifiedLocalAt) }
        Task { @MainActor [weak self, libraryTags] in
            let ranked = await libraryTags.ranked(files)
            guard let self else { return }
            self.rankedTags = ranked
            self.refreshTagStrip()
        }
    }

    func refreshTagStrip() {
        // Letters being composed are not yet a tag's.
        guard (currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
        guard hasFocus(), !isTagStripDismissed, !vcDelegate.sessionPresentationMode, !UserDefaultsManagement.magicPPT else {
            return tagStrip.show([])
        }
        tagStrip.show(LibraryTags.matching(stringValue, in: rankedTags) ?? [])
    }

    /// Puts the tags away until the field is typed in again.
    func hideTags() {
        isTagStripDismissed = true
        tagStrip.show([])
    }

    /// Searches the whole library for the tag, as `miaoyan://find` does: the
    /// tags offered are the library's, not the selected folder's.
    func choose(tag: String) {
        searchTimer.invalidate()
        isTagStripDismissed = true
        tagStrip.show([])
        stringValue = "#" + tag
        currentEditor()?.selectedRange = NSRange(location: (stringValue as NSString).length, length: 0)
        AppEnvironment.current.userData.searchTrigger = true
        vcDelegate.updateTable(search: true, searchText: stringValue)
    }

    override func resignFirstResponder() -> Bool {
        let result = super.resignFirstResponder()
        needsDisplay = true
        return result
    }

    @MainActor private func configureSearchField() {
        // Use the app's interface font for both the typed text
        // and the placeholder so the search field matches the rest of the UI
        // instead of falling back to the system font. The placeholder must be
        // set as an attributed string carrying this font: NSSearchFieldCell
        // snapshots a plain `placeholderString` with whatever font is current,
        // so it would otherwise render in the wrong typeface/size.
        let searchFont = UserDefaultsManagement.searchFont ?? NSFont.systemFont(ofSize: CGFloat(UserDefaultsManagement.searchFontSize))
        font = searchFont

        if let searchFieldCell = self.cell as? NSSearchFieldCell {
            searchFieldCell.searchButtonCell = nil
            searchFieldCell.cancelButtonCell = nil
            searchFieldCell.placeholderAttributedString = NSAttributedString(
                string: I18n.str("Search"),
                attributes: [
                    .font: searchFont,
                    .foregroundColor: NSColor.placeholderTextColor,
                ]
            )
        }

        sendsWholeSearchString = false
        sendsSearchStringImmediately = true
        invalidateIntrinsicContentSize()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        // Keys that pick or confirm an input method's candidate stay with it.
        // These used to act on the key-up, which cannot tell: Down, Left or
        // Return in a candidate window left the field.
        guard !textView.hasMarkedText() else { return false }
        switch commandSelector.description {
        case "moveDown:":
            let selection = textView.selectedRange()
            if selection.location > 0, selection.length > 0 {
                // Drop the title an autocompletion added after the query.
                stringValue = (textView.string as NSString).substring(to: selection.location)
            }
            vcDelegate.focusTable()
            vcDelegate.notesTableView.selectNext()
            return true
        case "moveLeft:":
            guard textView.string.isEmpty else { return false }
            vcDelegate.storageOutlineView.window?.makeFirstResponder(vcDelegate.storageOutlineView)
            vcDelegate.storageOutlineView.selectRowIndexes([1], byExtendingSelection: false)
            return true
        case "cancelOperation:":
            isTagStripDismissed = true
            refreshTagStrip()
            stringValue = ""
            vcDelegate.cleanSearchAndRestoreSelection()
            return true
        case "deleteBackward:":
            textView.deleteBackward(self)
            return true
        case "deleteToBeginningOfLine:", "deleteToBeginningOfParagraph:":
            textView.selectAll(nil)
            textView.delete(nil)
            stringValue = ""
            vcDelegate.cleanSearchAndRestoreSelection()
            return true
        case "insertNewline:", "insertNewlineIgnoringFieldEditor:":
            vcDelegate.focusEditArea()
            searchTimer.invalidate()
            return true
        case "insertTab:":
            vcDelegate.focusEditArea()
            vcDelegate.editArea.scrollToCursor()
            return true
        case "deleteWordBackward:":
            textView.deleteWordBackward(self)
            return true
        case "noop:":
            if let event = NSApp.currentEvent,
                event.modifierFlags.contains(.command),
                event.keyCode == kVK_Return
            {
                vcDelegate.makeNote(self)
                return true
            }
            return false
        default:
            return false
        }
    }

    public func hasFocus() -> Bool {
        guard let window = window,
            let firstResponder = window.firstResponder as? NSTextView,
            window.fieldEditor(false, for: nil) != nil,
            isEqual(to: firstResponder.delegate)
        else {
            return false
        }
        return true
    }

    func controlTextDidChange(_ obj: Notification) {
        if UserDefaultsManagement.magicPPT {
            return
        }

        searchTimer.invalidate()
        isTagStripDismissed = false
        refreshTagStrip()

        if stringValue.isEmpty {
            vcDelegate.cleanSearchAndRestoreSelection()
        } else {
            searchTimer = Timer.scheduledTimer(timeInterval: 0.3, target: self, selector: #selector(search), userInfo: nil, repeats: false)
        }
    }

    public func suggestAutocomplete(_ note: Note, filter: String) {
        guard note.title != filter.lowercased(),
            !filter.isEmpty,
            let editor = currentEditor() as? NSTextView,
            note.title.lowercased().starts(with: filter.lowercased())
        else { return }

        let suffix = note.title.suffix(note.title.count - filter.count)
        stringValue = filter + suffix
        editor.selectedRange = NSRange(filter.utf16.count..<note.title.utf16.count)
    }

    @objc private func search() {
        let text = stringValue

        guard !text.isEmpty else {
            vcDelegate.cleanSearchAndRestoreSelection()
            return
        }

        performSearch(with: text)
        updatePasteboard(with: text)
    }

    private func performSearch(with text: String) {
        AppEnvironment.current.userData.searchTrigger = true
        lastQueryLength = text.count

        filterQueue.cancelAllOperations()
        filterQueue.addOperation { [weak delegate = vcDelegate] in
            guard let delegate else { return }
            Task { @MainActor [weak delegate] in
                guard let delegate else { return }

                let projects = delegate.storageOutlineView.getSidebarProjects()
                let sidebarItem = projects == nil ? delegate.getSidebarItem() : nil

                delegate.updateTable(
                    search: true,
                    searchText: text,
                    sidebarItem: sidebarItem,
                    projects: projects
                ) {}
            }
        }
    }

    private func updatePasteboard(with text: String) {
        let pb = NSPasteboard(name: NSPasteboard.Name.find)
        pb.declareTypes([.textFinderOptions, .string], owner: nil)
        pb.setString(text, forType: NSPasteboard.PasteboardType.string)
    }
}
