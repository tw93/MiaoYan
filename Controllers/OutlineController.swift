import Cocoa
import MiaoYanCore

/// The table of contents, which has two forms: the panel that floats over the
/// preview (drawn by the page, `MiaoYanTOC` in common.js) and the column
/// docked beside the text (`OutlinePaneView`). Command-5 shows and hides the
/// one used last. Editing has no page to float over, so it is docked there.
@MainActor
final class OutlineController {
    static let paneWidth: CGFloat = 220
    /// The text never gets narrower than this to make room for the column.
    static func minimumTextWidth(sideBySide: Bool) -> CGFloat { sideBySide ? 640 : 420 }

    /// `TOC_CONFIG.MIN_SCREEN_WIDTH` in common.js.
    static let minimumPageWidth: CGFloat = 600

    private enum Constants {
        /// A pause in the typing, after which the headings are read again.
        static let parseDelay: TimeInterval = 0.3
        /// How far under the title bar a heading that was clicked stands.
        static let headroom: CGFloat = 16
    }

    private unowned let owner: ViewController
    let pane = OutlinePaneView(frame: .zero)
    private var paneWidthConstraint: NSLayoutConstraint?

    /// Read once and kept here; written through for the next launch.
    private(set) var isOpen = UserDefaultsManagement.isOutlineOpen {
        didSet { UserDefaultsManagement.isOutlineOpen = isOpen }
    }
    private(set) var prefersDocked = UserDefaultsManagement.prefersDockedOutline {
        didSet { UserDefaultsManagement.prefersDockedOutline = prefersDocked }
    }
    /// The column is on screen: open, with room for it, and no presentation.
    private(set) var isShown = false

    private(set) var headings: [NoteOutline.Heading] = []
    private var parseTimer: Timer?
    private var parseGeneration = 0
    private var needsParse = true
    private var isSectionUpdateScheduled = false

    init(owner: ViewController) {
        self.owner = owner
        pane.isHidden = true
        pane.onSelect = { [weak self] in self?.jump(to: $0) }
        pane.onFloat = { [weak self] in self?.float() }
        pane.onClose = { [weak self] in self?.close() }
    }

    // MARK: - Installing

    /// Puts the column at the right edge of the editor's view and gives the
    /// title bar and the text what is left. Closed, it is 0 points wide and
    /// everything stands where it stood without it.
    func install(beside content: NSView, titleBar: NSView, emptyView: NSView?, in container: NSView) {
        for constraint in container.constraints {
            let isTitleEdge = constraint.secondItem === titleBar && constraint.secondAttribute == .trailing
            let isEmptyCentre = emptyView != nil && constraint.firstItem === emptyView && constraint.firstAttribute == .centerX
            if isTitleEdge || isEmptyCentre { constraint.isActive = false }
        }
        pane.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(pane)
        let width = pane.widthAnchor.constraint(equalToConstant: 0)
        paneWidthConstraint = width
        NSLayoutConstraint.activate([
            width,
            pane.topAnchor.constraint(equalTo: container.topAnchor),
            pane.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            pane.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            content.trailingAnchor.constraint(equalTo: pane.leadingAnchor),
            // The storyboard's own 2 points between the bar and the edge.
            titleBar.trailingAnchor.constraint(equalTo: pane.leadingAnchor, constant: -2),
        ])
        emptyView?.centerXAnchor.constraint(equalTo: content.centerXAnchor).isActive = true

        let center = NotificationCenter.default
        // Before the views in it are laid out: told by the text's own layout,
        // the column changed after the text had its width for that pass, and
        // a window zoomed or tiled left a blank there, or the column over it.
        container.postsFrameChangedNotifications = true
        center.addObserver(self, selector: #selector(widthChanged), name: NSView.frameDidChangeNotification, object: container)
        let clip = owner.editAreaScroll.contentView
        clip.postsBoundsChangedNotifications = true
        center.addObserver(self, selector: #selector(textChanged), name: NSText.didChangeNotification, object: owner.editArea)
        center.addObserver(self, selector: #selector(placeChanged), name: NSTextView.didChangeSelectionNotification, object: owner.editArea)
        center.addObserver(self, selector: #selector(placeChanged), name: NSView.boundsDidChangeNotification, object: clip)
    }

    // MARK: - Showing

    private var isPresenting: Bool { owner.sessionPresentationMode || owner.sessionMagicPPTMode }
    private var isSideBySide: Bool { owner.editorContentSplitView?.displayMode == .sideBySide }
    private var fullWidth: CGFloat { pane.superview?.bounds.width ?? 0 }

    /// A page is on screen for the panel to float over, and wide enough that
    /// the page draws it.
    private var canFloat: Bool {
        guard owner.sessionPreviewMode || owner.sessionSplitMode else { return false }
        return (isSideBySide ? fullWidth / 2 : fullWidth) >= Self.minimumPageWidth
    }

    private var hasRoom: Bool {
        fullWidth - Self.paneWidth >= Self.minimumTextWidth(sideBySide: isSideBySide)
    }

    /// Command-5. A page too narrow for the one form gets the other.
    func toggle() {
        if isShown {
            close()
        } else if isPresenting || (canFloat && (!prefersDocked || !hasRoom)) {
            owner.editArea.markdownView?.toggleTOC()
        } else {
            dock()
        }
    }

    /// Without the room it says so and leaves the panel as it is.
    func dock() {
        guard !isPresenting else { return }
        guard hasRoom else { return owner.toast(message: I18n.str("Widen the window to show the table of contents")) }
        prefersDocked = true
        isOpen = true
        refresh()
    }

    func close() {
        isOpen = false
        refresh()
    }

    func float() {
        prefersDocked = false
        isOpen = false
        refresh()
        owner.editArea.markdownView?.pinTOC()
    }

    /// Called whenever the mode or the width changes. The width asked is the
    /// whole editor view's, which showing the column does not change, so the
    /// answer cannot flip back and forth.
    func refresh() {
        guard let paneWidthConstraint else { return }
        pane.setCanFloat(canFloat)
        let show = isOpen && !isPresenting && hasRoom
        let changed = show != isShown
        isShown = show
        syncPage()
        guard changed else { return }
        pane.isHidden = !show
        paneWidthConstraint.constant = show ? Self.paneWidth : 0
        if show, needsParse { parse() }
        if show { scheduleSectionUpdate() }
    }

    @objc private func widthChanged() { refresh() }

    /// A page built while the column is open would draw its own panel too.
    func syncPage() {
        owner.editArea.markdownView?.setOutline(docked: isShown, canDock: !isPresenting)
    }

    // MARK: - Headings

    /// Another note, or another text for the same one, is in the editor or
    /// the preview.
    func noteDidChange() {
        parseTimer?.invalidate()
        parse()
    }

    @objc private func textChanged() {
        needsParse = true
        parseGeneration &+= 1
        guard isShown else { return }
        parseTimer?.invalidate()
        parseTimer = Timer.scheduledTimer(withTimeInterval: Constants.parseDelay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.parse() }
        }
    }

    /// The text on screen: the editor's buffer, or the note's own in preview.
    private var currentText: String? {
        guard let note = EditTextView.note else { return nil }
        if owner.shouldUseEditorTextContent, owner.editArea.storageNote === note { return owner.editArea.string }
        return note.content.string
    }

    /// Reads the headings away from the main thread; a closed column reads
    /// nothing until it opens.
    private func parse() {
        needsParse = true
        parseGeneration &+= 1
        guard isShown else { return }
        guard let text = currentText else { return apply(nil) }
        let generation = parseGeneration
        Task { @MainActor [weak self] in
            let found = await Task.detached(priority: .userInitiated) { NoteOutline.headings(in: text) }.value
            guard let self, self.parseGeneration == generation else { return }
            self.apply(found)
        }
    }

    private func apply(_ found: [NoteOutline.Heading]?) {
        needsParse = false
        headings = found ?? []
        pane.show(found)
        scheduleSectionUpdate()
    }

    // MARK: - The section being read

    @objc private func placeChanged() {
        guard isShown, !owner.sessionPreviewMode else { return }
        scheduleSectionUpdate()
    }

    /// Once per turn of the run loop: a keystroke moves the caret and the
    /// scroll position, and each asks.
    private func scheduleSectionUpdate() {
        guard !isSectionUpdateScheduled else { return }
        isSectionUpdateScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isSectionUpdateScheduled = false
            guard self.isShown else { return }
            if self.owner.sessionPreviewMode {
                self.owner.editArea.markdownView?.readTopLine { [weak self] line in
                    guard let self, self.isShown, self.owner.sessionPreviewMode else { return }
                    self.pane.setCurrent(NoteOutline.section(atBodyLine: Int(line), in: self.headings))
                }
            } else if let offset = self.owner.editArea.outlineOffset {
                self.pane.setCurrent(NoteOutline.section(atOffset: offset, in: self.headings))
            }
        }
    }

    /// The reader scrolled the preview, or it settled on a note.
    func previewDidMove() {
        guard isShown, owner.sessionPreviewMode else { return }
        scheduleSectionUpdate()
    }

    // MARK: - Going to a heading

    func jump(to row: Int) {
        if needsParse, let text = currentText {
            // Clicked before the pause in the typing: the places are old.
            parseTimer?.invalidate()
            parseGeneration &+= 1
            apply(NoteOutline.headings(in: text))
        }
        guard headings.indices.contains(row) else { return }
        let heading = headings[row]
        if owner.sessionPreviewMode {
            owner.editArea.markdownView?.scrollToLine(CGFloat(heading.bodyLine), headroom: Constants.headroom)
            return
        }
        let editor: EditTextView = owner.editArea
        guard heading.offset <= (editor.string as NSString).length else { return }
        owner.scrollEditor(toTopPlace: (heading.line, 0), headroom: Constants.headroom)
        editor.setSelectedRange(NSRange(location: heading.offset, length: 0))
        editor.window?.makeFirstResponder(editor)
    }
}

extension EditTextView {
    /// The place the outline marks: the caret while it is in view, else the
    /// top of the view. A heading near the end of a note cannot reach the
    /// top, and with the caret on it, it is still the one marked.
    fileprivate var outlineOffset: Int? {
        guard let layout = layoutManager, let container = textContainer, let length = textStorage?.length, length > 0 else { return nil }
        let visible = visibleRect.offsetBy(dx: -textContainerOrigin.x, dy: -textContainerOrigin.y)
        guard visible.height > 0 else { return nil }
        // Only what is on screen is asked for, so nothing off screen is laid out.
        let glyphs = layout.glyphRange(forBoundingRect: visible, in: container)
        let shown = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        let caret = selectedRange().location
        if caret >= shown.location, caret <= NSMaxRange(shown) { return caret }
        // The first row may show only its lower edge.
        let top = layout.glyphIndex(for: NSPoint(x: 0, y: visible.minY + 8), in: container)
        return layout.characterIndexForGlyph(at: top)
    }
}
