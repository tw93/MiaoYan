import Carbon.HIToolbox
import Cocoa
import Highlightr
import MiaoYanCore

// Configuration options for EditTextView fill operations
struct FillOptions {
    let highlight: Bool
    let saveTyping: Bool
    let force: Bool
    let needScrollToCursor: Bool
    let previewOnly: Bool
    let animatePreview: Bool
    let preserveUndo: Bool
    /// Leaves the preview page alone: the caller already updated it in place.
    let keepPreviewPage: Bool
    /// The open note changed on disk (another device, another app): the
    /// split preview patches its page in place, as typing does, instead of
    /// loading it again at the top.
    let keepPlace: Bool
    /// Moves the caret to the list search's first match, only for the note a search just selected: a refill
    /// (split toggle, reload from disk, appearance change) with a query in the field moved it under the typing.
    let jumpsToSearchMatch: Bool

    init(
        highlight: Bool,
        saveTyping: Bool,
        force: Bool,
        needScrollToCursor: Bool,
        previewOnly: Bool = false,
        animatePreview: Bool = true,
        preserveUndo: Bool = false,
        keepPreviewPage: Bool = false,
        keepPlace: Bool = false,
        jumpsToSearchMatch: Bool = false
    ) {
        self.highlight = highlight
        self.saveTyping = saveTyping
        self.force = force
        self.needScrollToCursor = needScrollToCursor
        self.previewOnly = previewOnly
        self.animatePreview = animatePreview
        self.preserveUndo = preserveUndo
        self.keepPreviewPage = keepPreviewPage
        self.keepPlace = keepPlace
        self.jumpsToSearchMatch = jumpsToSearchMatch
    }

    // Common presets
    static let `default` = FillOptions(highlight: false, saveTyping: false, force: false, needScrollToCursor: true)
    static let forced = FillOptions(highlight: true, saveTyping: false, force: true, needScrollToCursor: true)
    static let silent = FillOptions(highlight: true, saveTyping: false, force: true, needScrollToCursor: false)
    static let handoff = FillOptions(
        highlight: true, saveTyping: false, force: true, needScrollToCursor: false, animatePreview: false)
    static let searchHit = FillOptions(
        highlight: true, saveTyping: false, force: true, needScrollToCursor: true, jumpsToSearchMatch: true)
}

@MainActor
class EditTextView: NSTextView, @preconcurrency NSTextFinderClient {
    public static var note: Note? {
        didSet {  // AXDocument tells trackers such as Hina which note is open; representedURL adds a title bar icon
            let document = note?.url.absoluteString
            NSApplication.shared.windows.filter { $0.contentViewController is ViewController }
                .forEach { $0.setAccessibilityDocument(document) }
        }
    }
    /// Owner of the bytes currently in `textStorage`. In preview, presentation,
    /// and PPT modes `EditTextView.note` follows the list selection while the
    /// storage keeps the last edited note's content (fill() returns before the
    /// editor branch runs), so the two legitimately diverge. Whole-buffer
    /// persists must validate against this owner, never against
    /// `EditTextView.note` alone (#543).
    private(set) var storageNote: Note?
    public static var shouldForceRescan: Bool = false
    private(set) var isFillingNote = false
    /// The edit under way is a task ticked on the page, which has drawn it.
    var isTickedFromPage = false
    private var styledRange: NSRange?
    private var pendingVisibleStyle = false
    public static var lastRemoved: String?
    private(set) var isComposingMarkedText = false
    var isActivelyComposingIME: Bool { isComposingMarkedText || hasMarkedText() }
    public var viewDelegate: ViewController?
    nonisolated(unsafe) private var linkHighlightTimer: Timer?
    private weak var cachedViewController: ViewController?
    let storage = Storage.sharedInstance()
    let caretWidth: CGFloat = 1
    var initRange = NSRange(location: 0, length: 0)
    public var timer: Timer?
    public var markdownView: MPreviewView?
    private var imagePreviewManager: ImagePreviewManager?
    var wikilinkPopup: WikilinkCompletionPopup?
    var dismissedWikilinkOpenOffset: Int?
    var cachedWikilinkOpenOffset: Int?
    var cachedWikilinkCandidates: WikilinkEditing.Candidates?
    /// Character edits in the editors' storage (their delegate counts them).
    static var textEdits = 0
    /// The last task box the pointer was over: telling a box in code from
    /// one in prose reads the note from the top, too much for every move.
    var taskBoxHover: TaskBoxHover?
    var taskBoxHoverToggle: TaskMarker.ToggleEdit?
    nonisolated(unsafe) private var splitViewUpdateTimer: Timer?
    private var splitPreviewUpdateDelay: TimeInterval = 0.15
    private var clipboardManager: ClipboardManager?
    private var menuManager: EditorMenuManager?
    private var defaultVerticalInset: CGFloat = 0
    private var hasCapturedDefaultVerticalInset = false
    private var bottomPadding: CGFloat = 0
    private let extraTopPadding: CGFloat = 8
    public static var fontColor: NSColor { Theme.textColor }
    private var editorSearchBar: PreviewSearchBar?
    private var currentFillTask: Task<Void, Never>?
    private(set) var fillEpoch: UInt64 = 0
    /// Tracks whether the note currently loaded in the editor was actually
    /// modified during this session, so read-only browsing never pollutes
    /// Version History with redundant untouched snapshots on note switch.
    private var lastEditedNoteID: ObjectIdentifier?
    private var editorSearchBarConstraints: [NSLayoutConstraint] = []
    private var editorSearchBarHeightConstraint: NSLayoutConstraint?
    private var editorSearchRanges: [NSRange] = []
    private var editorCurrentMatchIndex: Int = 0
    private var editorLastSearchText: String = ""
    private var editorJustReplacedRanges: [NSRange] = []  // every text Replace inserted since the search text was set (cat to cats)
    private var runtimeState: EditorSessionState? {
        viewDelegate?.sessionState ?? AppContext.shared.sessionState
    }

    var isPreviewModeActive: Bool {
        runtimeState?.preview ?? UserDefaultsManagement.preview
    }

    var isPresentationModeActive: Bool {
        runtimeState?.presentation ?? UserDefaultsManagement.presentation
    }

    var isMagicPPTModeActive: Bool {
        runtimeState?.magicPPT ?? UserDefaultsManagement.magicPPT
    }

    var isSplitModeActive: Bool {
        runtimeState?.splitViewMode ?? UserDefaultsManagement.splitViewMode
    }

    public var isSearchBarVisible: Bool { editorSearchBar != nil }
    public var currentSearchQuery: String? {
        editorLastSearchText.isEmpty ? nil : editorLastSearchText
    }
    // Tracks whether the last ESC key press was consumed by the IME
    var shouldIgnoreEscapeNavigation = false
    /// Escape went down in the editor. A panel over it (Quick Open, the find
    /// bar) closes on the key down, and only the key up reaches the editor.
    private var isEscapeDown = false
    // Coalesce identical back-to-back appearance callbacks without dropping a real dark/light flip.
    private var lastAppearanceChangeTime: TimeInterval = 0
    private var lastAppliedAppearanceState: (isDark: Bool, type: AppearanceType)?
    /// Split mode's left pane, where the text is never centred.
    var isBesidePreview = false { didSet { if isBesidePreview != oldValue { updateTextContainerInset() } } }
    override var textContainerOrigin: NSPoint {
        var origin = super.textContainerOrigin
        if bottomPadding > 0 {
            origin.y -= bottomPadding
        }
        return NSPoint(x: origin.x, y: origin.y - 7)
    }

    override func awakeFromNib() {
        super.awakeFromNib()

        MainActor.assumeIsolated { [self] in
            configureOnLoad()
        }
    }

    /// What the storyboard editor sets up in `awakeFromNib`; tests run it
    /// for an editor made in code.
    func configureOnLoad() {
        imagePreviewManager = ImagePreviewManager(textView: self)
        clipboardManager = ClipboardManager(textView: self)
        menuManager = EditorMenuManager(textView: self)
        defaultVerticalInset = textContainerInset.height
        hasCapturedDefaultVerticalInset = true
        bottomPadding = 0

        isContinuousSpellCheckingEnabled = UserDefaultsManagement.checksSpelling
        isAutomaticSpellingCorrectionEnabled = UserDefaultsManagement.correctsSpelling
        isGrammarCheckingEnabled = UserDefaultsManagement.checksGrammar
    }

    override func toggleContinuousSpellChecking(_ sender: Any?) {
        super.toggleContinuousSpellChecking(sender)
        UserDefaultsManagement.checksSpelling = isContinuousSpellCheckingEnabled
    }

    override func toggleGrammarChecking(_ sender: Any?) {
        super.toggleGrammarChecking(sender)
        UserDefaultsManagement.checksGrammar = isGrammarCheckingEnabled
    }

    override func toggleAutomaticSpellingCorrection(_ sender: Any?) {
        super.toggleAutomaticSpellingCorrection(sender)
        UserDefaultsManagement.correctsSpelling = isAutomaticSpellingCorrectionEnabled
    }

    deinit {
        linkHighlightTimer?.invalidate()
        linkHighlightTimer = nil
        splitViewUpdateTimer?.invalidate()
        splitViewUpdateTimer = nil
    }

    override func drawInsertionPoint(in rect: NSRect, color: NSColor, turnedOn flag: Bool) {
        var newRect = NSRect(origin: rect.origin, size: rect.size)
        newRect.size.width = caretWidth
        var diff = 4.0
        if let range = getParagraphRange(),
            range.upperBound != textStorage?.length
                || (range.upperBound == textStorage?.length
                    && textStorage?.string.last == "\n"
                    && selectedRange().location != textStorage?.length)
        {
            diff = 6.0
        }
        newRect.size.height -= diff
        newRect.origin.y += 4.0
        super.drawInsertionPoint(in: newRect, color: EditTextView.fontColor, turnedOn: flag)
    }

    override func becomeFirstResponder() -> Bool {
        let shouldBecomeFirstResponder = super.becomeFirstResponder()
        if shouldBecomeFirstResponder, string.isEmpty {
            let paragraphStyle = NSTextStorage.getParagraphStyle()
            typingAttributes[.paragraphStyle] = paragraphStyle
            defaultParagraphStyle = paragraphStyle
            // Ensure letter spacing is applied to typing attributes
            if UserDefaultsManagement.editorLetterSpacing != 0 {
                typingAttributes[.kern] = UserDefaultsManagement.editorLetterSpacing
            }
        }
        return shouldBecomeFirstResponder
    }

    override func resignFirstResponder() -> Bool {
        hideWikilinkCompletion(dismissedByUser: false)
        return super.resignFirstResponder()
    }

    override func updateInsertionPointStateAndRestartTimer(_ restartFlag: Bool) {
        super.updateInsertionPointStateAndRestartTimer(true)
        if let range = selectedRanges[0] as? NSRange, range.length > 0, range != initRange {
            self.initRange = range
        }
    }

    override func setNeedsDisplay(_ invalidRect: NSRect) {
        var newInvalidRect = NSRect(origin: invalidRect.origin, size: invalidRect.size)
        newInvalidRect.size.width += caretWidth - 1
        super.setNeedsDisplay(newInvalidRect)
    }

    override func mouseDown(with event: NSEvent) {
        hideWikilinkCompletion(dismissedByUser: false)
        imagePreviewManager?.handleMouseClick(at: event.locationInWindow)
        guard EditTextView.note != nil else { return }
        if toggleTaskCheckboxIfClicked(with: event) { return }
        guard let container = textContainer, let manager = layoutManager else { return }
        let point = convert(event.locationInWindow, from: nil)
        let origin = textContainerOrigin
        let properPoint = NSPoint(x: point.x - origin.x, y: point.y - origin.y)
        let index = manager.characterIndex(for: properPoint, in: container, fractionOfDistanceBetweenInsertionPoints: nil)
        _ = manager.boundingRect(forGlyphRange: NSRange(location: index, length: 1), in: container)
        super.mouseDown(with: event)
        if event.clickCount == 1, !event.modifierFlags.contains(.shift) { settleCaretInTableCell() }
        saveCursorPosition()
        // A click must not make an unreadable note's placeholder buffer
        // editable; fill() keeps it read-only until a read succeeds.
        if !isPreviewModeActive {
            isEditable = storageNote.map { !$0.loadFailed } ?? false
        }
        if initRange.length > 0 {
            self.initRange = NSRange(location: 0, length: 0)
        }
    }

    /// A click in a table cell leaves the caret at the edge of the cell's
    /// words. The spaces that pad a cell are drawn as wide as its column
    /// (`TableColumnAligner`), so a click anywhere in the cell landed among
    /// them and the letter then typed was drawn at the cell's other end
    /// (reader feedback, 2026-12-27). Only a row drawn that way is touched:
    /// in a table left as typed the spaces are as wide as they look.
    func settleCaretInTableCell() {
        guard !isActivelyComposingIME, let storage = textStorage else { return }
        let caret = selectedRange()
        guard caret.length == 0, caret.location <= storage.length else { return }
        let text = storage.mutableString
        let line = text.lineRange(for: NSRange(location: caret.location, length: 0))
        var isDrawn = false
        storage.enumerateAttribute(TableColumnAligner.widenedKey, in: line, options: .longestEffectiveRangeNotRequired) { value, _, stop in
            guard value != nil else { return }
            isDrawn = true
            stop.pointee = true
        }
        guard isDrawn, let spot = TableEditing.caretSpot(at: caret.location, in: text, codeLines: storage.codeLines) else { return }
        setSelectedRange(NSRange(location: spot, length: 0))
    }

    override func mouseMoved(with event: NSEvent) {
        guard window?.contentViewController is ViewController else {
            imagePreviewManager?.hideImagePreview()
            return
        }

        // Safety: Skip hover logic when no note is loaded
        guard EditTextView.note != nil else {
            NSCursor.arrow.set()
            imagePreviewManager?.hideImagePreview()
            return
        }

        let point = convert(event.locationInWindow, from: nil)
        let origin = textContainerOrigin
        let properPoint = NSPoint(x: point.x - origin.x, y: point.y - origin.y)
        guard let container = textContainer, let manager = layoutManager else {
            imagePreviewManager?.hideImagePreview()
            return
        }
        let index = manager.characterIndex(for: properPoint, in: container, fractionOfDistanceBetweenInsertionPoints: nil)
        _ = manager.boundingRect(forGlyphRange: NSRange(location: index, length: 1), in: container)
        if isPreviewModeActive {
            imagePreviewManager?.hideImagePreview()
            return
        }

        let holdingCommand = event.modifierFlags.contains(.command)
        imagePreviewManager?.handleImageLinkHover(at: index, mousePoint: event.locationInWindow, allowPreview: holdingCommand)
        if !holdingCommand {
            imagePreviewManager?.hideImagePreview()
        }

        if holdingCommand {
            linkTextAttributes = [
                .foregroundColor: Theme.highlightColor,
                .cursor: NSCursor.pointingHand,
            ]
        } else {
            linkTextAttributes = [
                .foregroundColor: Theme.highlightColor
            ]
        }
        if isPointingAtTaskCheckbox(properPoint, index: index, manager: manager, container: container) {
            NSCursor.pointingHand.set()
            return
        }
        super.mouseMoved(with: event)
    }

    override func flagsChanged(with event: NSEvent) {
        super.flagsChanged(with: event)
        if !event.modifierFlags.contains(.command) {
            imagePreviewManager?.hideImagePreview()
        }
    }

    override func completions(forPartialWordRange charRange: NSRange, indexOfSelectedItem index: UnsafeMutablePointer<Int>) -> [String]? {
        let nsString = string as NSString
        let chars = nsString.substring(with: charRange)
        if let notes = storage.getBy(startWith: chars) {
            let titles = notes.map(\.title)
            return titles
        }
        return nil
    }

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        for menuItem in menu.items {
            if menuItem.identifier?.rawValue == "_searchWithGoogleFromMenu:"
                || menuItem.identifier?.rawValue == "__NSTextViewContextSubmenuIdentifierSubstitutions" || menuItem.identifier?.rawValue == "__NSTextViewContextSubmenuIdentifierTransformations" || menuItem.identifier?.rawValue == "_NS:290"
                || menuItem.identifier?.rawValue == "_NS:291" || menuItem.identifier?.rawValue == "_NS:328" || menuItem.identifier?.rawValue == "_NS:353"
            {
                menuItem.isHidden = true
            }
        }
    }
    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] {
        [NSPasteboard.PasteboardType.string]
    }

    override func writeSelection(to pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard let storage = textStorage else { return false }
        let range = selectedRange()
        let attributedString = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: range))
        if type == .string {
            let plainText = attributedString.unLoadImages().string
            pboard.setString(plainText, forType: .string)
            return true
        }
        if type.rawValue == "NSStringPboardType" {
            EditTextView.shouldForceRescan = true
            return super.writeSelection(to: pboard, type: type)
        }
        return false
    }

    override func cut(_ sender: Any?) {
        super.cut(sender)
        fillHighlightLinks()
    }

    override func copy(_ sender: Any?) {
        if let handled = clipboardManager?.handleCopy(), handled {
            return
        }
        super.copy(sender)
        fillHighlightLinks()
    }

    override func paste(_ sender: Any?) {
        guard let note = EditTextView.note else { return }
        if let handled = clipboardManager?.handlePaste(in: note), handled {
            return
        }
        super.paste(sender)
    }

    /// NSTextView refused promised files, so a photo dragged from Photos or Mail did nothing (#578).
    override var acceptableDragTypes: [NSPasteboard.PasteboardType] {
        super.acceptableDragTypes + NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }
    }

    override func dragOperation(for dragInfo: NSDraggingInfo, type: NSPasteboard.PasteboardType) -> NSDragOperation {
        guard NSFilePromiseReceiver.readableDraggedTypes.contains(type.rawValue) else { return super.dragOperation(for: dragInfo, type: type) }
        return isEditable ? .copy : []
    }

    /// Files, promised files and picture data take the paste path (ClipboardManager.dropFiles).
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let caret = characterIndexForInsertion(at: convert(sender.draggingLocation, from: nil))
        if let handled = clipboardManager?.dropFiles(from: sender.draggingPasteboard, at: caret) {
            return handled
        }
        return super.performDragOperation(sender)
    }

    @IBAction func boldMenu(_ sender: Any) {
        menuManager?.performFormattingAction(.mark(.bold))
    }

    @IBAction func italicMenu(_ sender: Any) {
        menuManager?.performFormattingAction(.mark(.italic))
    }

    @IBAction func linkMenu(_ sender: Any) {
        menuManager?.performFormattingAction(.link)
    }

    @IBAction func todoMenu(_ sender: Any) {
        menuManager?.performFormattingAction(.todo)
    }

    @IBAction func underlineMenu(_ sender: Any) {
        menuManager?.performFormattingAction(.mark(.underline))
    }

    @IBAction func deletelineMenu(_ sender: Any) {
        menuManager?.performFormattingAction(.mark(.strikethrough))
    }

    @IBAction func inlineCodeMenu(_ sender: Any) {
        menuManager?.performFormattingAction(.mark(.code))
    }

    @IBAction func codeBlockMenu(_ sender: Any) {
        menuManager?.performFormattingAction(.codeBlock)
    }

    @IBAction func togglePreview(_ sender: Any) {
        menuManager?.togglePreview()
    }

    @IBAction func formatText(_ sender: Any) {
        menuManager?.formatText()
    }

    @IBAction func cleanTypography(_ sender: Any) {
        menuManager?.cleanTypography()
    }

    @IBAction func togglePresentation(_ sender: Any) {
        menuManager?.togglePresentation()
    }

    @IBAction func toggleTOC(_ sender: Any) {
        menuManager?.toggleTOC()
    }

    // MARK: - Quick Input Menu Actions
    @IBAction func insertTimeShortcut(_ sender: Any) {
        insertTemplate(.time)
    }

    @IBAction func insertTableShortcut(_ sender: Any) {
        insertTemplate(.table)
    }

    @IBAction func insertImgShortcut(_ sender: Any) {
        insertTemplate(.img)
    }

    @IBAction func insertVideoShortcut(_ sender: Any) {
        insertTemplate(.video)
    }

    @IBAction func insertMarkmapShortcut(_ sender: Any) {
        insertTemplate(.markmap)
    }

    @IBAction func insertMermaidShortcut(_ sender: Any) {
        insertTemplate(.mermaid)
    }

    @IBAction func insertPlantumlShortcut(_ sender: Any) {
        insertTemplate(.plantuml)
    }

    @IBAction func insertFoldShortcut(_ sender: Any) {
        insertTemplate(.fold)
    }

    @IBAction func insertTaskShortcut(_ sender: Any) {
        insertTemplate(.task)
    }

    func getSelectedNote() -> Note? {
        return getViewController()?.notesTableView.getSelectedNote()
    }

    func getViewController() -> ViewController? {
        if let delegate = viewDelegate {
            return delegate
        }
        if let cached = cachedViewController {
            return cached
        }
        let vc = AppContext.shared.viewController
        cachedViewController = vc
        return vc
    }

    public func isEditable(note: Note) -> Bool {
        if isPreviewModeActive || note.loadFailed {
            return false
        }
        return true
    }

    // New fill method using configuration object
    func fill(note: Note, options: FillOptions = .default) {
        let viewController = getViewController()
        guard viewController != nil else {
            return
        }
        viewController?.emptyEditAreaView?.isHidden = true

        // Prevent filling during note creation to avoid content flashing
        if UserDataService.instance.shouldBlockEditAreaUpdate(forceUpdate: options.force) {
            return
        }

        // Snapshot the outgoing note only if it was actually edited in this
        // session (or has an unsaved edit pending) so read-only browsing never
        // fills Version History with untouched copies.
        if let previous = EditTextView.note, previous !== note {
            if lastEditedNoteID == ObjectIdentifier(previous) {
                NoteVersionManager.shared.saveVersionIfNeeded(for: previous, force: true)
            }
            lastEditedNoteID = nil
        }

        // Two distinct races have to be defended against here:
        //   1. Stale-task race: an older fill task resumes from its await after a
        //      newer fill has already published its content. Cancellation plus the
        //      epoch guard below makes the older task no-op on resume.
        //   2. Stale-textStorage race: while the *current* fill is suspended on
        //      ensureContentLoadedAsync, EditTextView.note already points at the
        //      new note but textStorage still holds the previous note's bytes.
        //      Any save trigger (textDidChange from a pending IME commit, a
        //      table-row click that fires another selection change, etc.) would
        //      then write the previous note's content into the new note's file.
        //      The fix is to defer the EditTextView.note assignment until the
        //      same synchronous main-actor stretch that updates textStorage, so
        //      the two are always in sync.
        // fillEpoch is the authoritative cancellation signal; the cancel call is
        // kept so long-running preview work can short-circuit cooperatively.
        fillEpoch &+= 1
        let epoch = fillEpoch
        currentFillTask?.cancel()
        guard prepareForFill(of: note) else { return }
        note.checkDiskBeforeOpening()
        if note.isContentLoaded {
            applyNoteContent(note: note, options: options, viewController: viewController)
        } else {
            currentFillTask = Task { @MainActor in
                await note.ensureContentLoadedAsync()
                guard self.fillEpoch == epoch, self.prepareForFill(of: note) else { return }
                self.applyNoteContent(note: note, options: options, viewController: viewController)
            }
        }
    }

    private func prepareForFill(of note: Note) -> Bool {
        guard isActivelyComposingIME else { return true }
        // A same-note refresh supersedes any pending open, but must not
        // replace the input method's pending candidate with the saved body.
        guard storageNote !== note else { return false }
        unmarkText()
        return true
    }

    private func applyNoteContent(note: Note, options: FillOptions, viewController: ViewController?) {
        defer { viewController?.outline.noteDidChange() }
        if !isMagicPPTModeActive, let viewController {
            viewController.titleBarView.isHidden = false
            viewController.titleLabel.isHidden = false
            viewController.titleBarView.alphaValue = 1
            viewController.titleLabel.alphaValue = 1
            viewController.editAreaScroll.alphaValue = 1
            // Restore titiebarHeight in case a PPT/Presentation exit left
            // the constraint stuck at 0. isHidden=false alone is not enough:
            // the height is enforced by the IBOutlet constraint and stays
            // at whatever value the last enable*/disable* path set it to.
            viewController.checkTitlebarTopConstraint()
        }
        UserDefaultsManagement.recordLibrarySelectedURL(note.url)
        viewController?.updateTitle(newTitle: note.getTitleWithoutLabel())
        // Each Note carries its own UndoManager (Business/Note.swift:18), so
        // simply swapping the active manager preserves the outgoing note's
        // undo history. The earlier removeAllActions(withTarget: self) ran
        // against the *outgoing* manager (the swap happens next), which
        // wiped the user's prior edits' undo stack on every note switch and
        // broke Cmd-Z after switching back. Drop it.
        if let appDelegate = NSApplication.shared.delegate as? AppDelegate,
            let md = appDelegate.mainWindowController
        {
            md.editorUndoManager = note.undoManager
        }
        isEditable = isEditable(note: note)
        if let notice = note.readOnlyNotice { window?.contentViewController?.toast(message: notice, style: .failure) }
        if !options.saveTyping {
            typingAttributes.removeAll()
            typingAttributes[.font] = UserDefaultsManagement.noteFont
            // Apply letter spacing to typing attributes
            if UserDefaultsManagement.editorLetterSpacing != 0 {
                typingAttributes[.kern] = UserDefaultsManagement.editorLetterSpacing
            }
        }
        // Render preview content in preview, PPT, presentation, or split modes
        let shouldRenderPreview =
            isPreviewModeActive
            || isMagicPPTModeActive
            || isPresentationModeActive
            || isSplitModeActive

        if shouldRenderPreview, !options.keepPreviewPage {
            EditTextView.note = note
            let frame = viewController?.previewScrollView?.bounds ?? viewController?.editAreaScroll.bounds ?? bounds
            let shouldUseIncrementalPreviewUpdate = Self.patchesPreviewInPlace(
                preview: isPreviewModeActive,
                split: isSplitModeActive,
                presentation: isPresentationModeActive || isMagicPPTModeActive,
                options: options,
                showsSameNote: markdownView?.displayedNote === note && markdownView?.pageStyleIsCurrent != false)
            let allowPreviewTransition =
                options.animatePreview
                && !isPreviewModeActive
                && !isPresentationModeActive
                && !isMagicPPTModeActive
                && !shouldUseIncrementalPreviewUpdate
            // Reading from note to note: the next one opens in the page on
            // screen, with no reload and no blank frame between them.
            let shouldShowNoteInPlace =
                isPreviewModeActive
                && !isPresentationModeActive
                && !isMagicPPTModeActive
                && !isSplitModeActive
                && markdownView?.canShowNoteInPlace == true
                && markdownView?.isHidden == false
                && markdownView?.displayedNote != nil
                && markdownView?.displayedNote !== note
            let shouldHidePreviewUntilReload =
                !shouldUseIncrementalPreviewUpdate
                && !shouldShowNoteInPlace
                && markdownView?.displayedNote !== nil
                && markdownView?.displayedNote !== note

            if markdownView == nil {
                let previewView = MPreviewView(frame: frame, note: note, closure: {})
                previewView.autoresizingMask = [.width, .height]
                markdownView = previewView
            }
            if let previewScroll = viewController?.previewScrollView,
                let previewView = markdownView
            {
                viewController?.preparePreviewContainer(hidden: false)
                let newFrame = previewScroll.bounds
                if previewView.frame.size != newFrame.size {
                    previewView.frame = newFrame
                }
                previewView.autoresizingMask = [.width, .height]
                if shouldHidePreviewUntilReload {
                    previewView.isHidden = true
                    previewView.alphaValue = 0
                }

                renderPreviewContent(
                    note: note,
                    previewView: previewView,
                    options: options,
                    allowTransition: allowPreviewTransition,
                    useIncremental: shouldUseIncrementalPreviewUpdate,
                    inPlace: shouldShowNoteInPlace
                )
            } else if let previewView = markdownView,
                let fallbackContainer = viewController?.editAreaScroll
            {
                if previewView.superview !== fallbackContainer {
                    previewView.removeFromSuperview()
                    fallbackContainer.addSubview(previewView)
                }
                let newFrame = fallbackContainer.bounds
                if previewView.frame.size != newFrame.size {
                    previewView.frame = newFrame
                }
                previewView.autoresizingMask = [.width, .height]
                if shouldHidePreviewUntilReload {
                    previewView.isHidden = true
                    previewView.alphaValue = 0
                }

                renderPreviewContent(
                    note: note,
                    previewView: previewView,
                    options: options,
                    allowTransition: allowPreviewTransition,
                    useIncremental: shouldUseIncrementalPreviewUpdate,
                    inPlace: shouldShowNoteInPlace
                )
            }
        } else if !shouldRenderPreview {
            // Ensure preview is completely hidden and doesn't block editor
            markdownView?.isHidden = true
            markdownView?.alphaValue = 0
            if markdownView?.superview != nil {
                markdownView?.removeFromSuperview()
            }
        }

        if options.previewOnly || (shouldRenderPreview && !isSplitModeActive) {
            syncPreviewOwnedBuffer(for: note, previewOnly: options.previewOnly)
            MacHandoffCoordinator.shared.advertise(
                note: note, bodyLine: currentBodyLine(in: note), isEditing: !isPreviewModeActive)
            return
        }
        guard let storage = textStorage else { return }

        installEditorBuffer(for: note, in: storage)
        if options.highlight { LinkHighlighter.markMatches(of: getSearchText(), in: self) }
        restoreCursorPosition(needScrollToCursor: options.needScrollToCursor)
        if options.jumpsToSearchMatch {
            scrollToFirstSearchMatchIfNeeded(search: getSearchText())
        }
        MacHandoffCoordinator.shared.advertise(
            note: note, bodyLine: currentBodyLine(in: note), isEditing: !isPreviewModeActive)
    }

    private func installEditorBuffer(for note: Note, in storage: NSTextStorage) {
        // Atomic publish: assign EditTextView.note and update textStorage inside
        // one synchronous main-actor stretch so textDidChange cannot observe a
        // state where note points at the new note while textStorage still holds
        // the previous note's content.
        EditTextView.note = note
        let markdown = note.isMarkdown()
        NotesTextProcessor.checkPerformanceLevel(attributedString: note.content, note: note)
        let lazyLayout = NotesTextProcessor.shouldUseSimplifiedHighlighting && NotesTextProcessor.shouldSkipCodeHighlighting
        isFillingNote = true
        if lazyLayout { layoutManager?.allowsNonContiguousLayout = true }
        // A fill styles the storage once, after publishing. The delegate still
        // invalidates its line cache, but must not style these same bytes too.
        publishStorage(note.content, owner: note)
        if !lazyLayout { layoutManager?.allowsNonContiguousLayout = false }
        EditTextView.shouldForceRescan = false
        EditTextView.lastRemoved = nil
        storage.beginEditing()
        if markdown { storage.styleMarkdown(note: note, visibleOnly: lazyLayout) }
        storage.updateParagraphStyle()
        // publishStorage took the typing attributes from the text before it
        // had a line height, so text typed or expanded (`/video`) before the
        // caret moved had none and its wrapped lines sat closer than the
        // rest of the note (2026-11-22).
        typingAttributes[.paragraphStyle] = NSTextStorage.getParagraphStyle()
        // Apply letter spacing after all formatting is complete
        storage.applyEditorLetterSpacing()
        if lazyLayout {
            styleLargeNote(around: 0)
            if UserDefaultsManagement.restoreCursorPosition, let cursor = note.getCursorPosition() {
                styleLargeNote(around: cursor)
            }
        } else {
            NotesTextProcessor(storage: storage, range: NSRange(0..<storage.length)).highlightLinks(opening: note)
            ListHangingIndent.drawStructure(of: storage, editing: true)
        }
        storage.endEditing()
        isFillingNote = false
    }

    /// Style complete paragraphs around the first visible line. Scrolling
    /// never changes attributes inside AppKit's layout or an IME transaction.
    func scheduleVisibleStyle() {
        guard styledRange != nil, !isFillingNote, !pendingVisibleStyle else { return }
        pendingVisibleStyle = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            pendingVisibleStyle = false
            guard styledRange != nil, !isActivelyComposingIME, let layout = layoutManager, let container = textContainer else { return }
            let origin = textContainerOrigin
            let top = NSPoint(x: 0, y: max(0, visibleRect.minY - origin.y))
            let index = layout.characterIndex(for: top, in: container, fractionOfDistanceBetweenInsertionPoints: nil)
            styleLargeNote(around: index)
        }
    }

    func styleLargeNote(around index: Int) {
        guard let storage = textStorage, let note = storageNote, note === EditTextView.note,
            index >= 0, index <= storage.length, !isActivelyComposingIME
        else { return }
        let padding = 8_000
        if let styledRange, styledRange.location <= index,
            styledRange.upperBound >= min(index + padding, storage.length)
        {
            return
        }
        let start = max(0, index - padding)
        let end = min(storage.length, index + padding * 2)
        let range = storage.mutableString.paragraphRange(for: NSRange(location: start, length: end - start))
        styledRange = range
        guard range.length <= NotesTextProcessor.singleParagraphCeiling else { return }
        storage.beginEditing()
        if note.isMarkdown() {
            NotesTextProcessor.highlightBasicMarkdown(attributedString: storage, range: range, note: note)
        } else {
            LinkHighlighter.highlightLinks(in: storage, range: range, note: note)
        }
        ListHangingIndent.apply(in: range, of: storage)
        storage.endEditing()
    }

    public func clear() {
        currentFillTask?.cancel()
        currentFillTask = nil
        hideSearchBar()
        markdownView?.hideSearchBar()
        hideWikilinkCompletion(dismissedByUser: false)
        splitViewUpdateTimer?.invalidate()
        splitViewUpdateTimer = nil
        publishStorage(NSAttributedString(), owner: nil)
        cachedWikilinkOpenOffset = nil
        cachedWikilinkCandidates = nil
        MacHandoffCoordinator.shared.advertise(note: nil)
        markdownView?.pauseAllMedia()
        markdownView?.isHidden = true
        imagePreviewManager?.hideImagePreview()
        isEditable = false
        let appDelegate = NSApplication.shared.delegate as! AppDelegate
        window?.title = appDelegate.appTitle
        // Keep the title bar visible with an empty label rather than hiding
        // it. Hiding here used to cause a one-frame "no title bar" flash
        // whenever clear() was followed by fill() (now eliminated in the
        // sidebar-switch and delete paths). The truly-empty no-note state
        // shows an empty title bar, which is consistent with Bear/Notion
        // and avoids vertical layout jitter.
        if let viewController = window?.contentViewController as? ViewController {
            viewController.updateTitle(newTitle: "")
        }
        EditTextView.note = nil
        (window?.contentViewController as? ViewController)?.updateEmptyEditArea()
        (window?.contentViewController as? ViewController)?.outline.noteDidChange()
    }

    // MARK: - Editor Utility Helpers
    func getParagraphRange() -> NSRange? {
        guard let storage = textStorage else { return nil }
        return storage.mutableString.paragraphRange(for: selectedRange())
    }

    override func shouldChangeText(in affectedCharRange: NSRange, replacementString: String?) -> Bool {
        updateSplitPreviewDelay(for: replacementString)

        guard let note = EditTextView.note else {
            return super.shouldChangeText(in: affectedCharRange, replacementString: replacementString)
        }
        if replacementString == "", let storage = textStorage {
            let lastChar = storage.attributedSubstring(from: affectedCharRange).string
            if lastChar.count == 1 {
                EditTextView.lastRemoved = lastChar
            }
        }
        if note.isMarkdown() {
            if textStorage?.length == 0 {
                typingAttributes[.foregroundColor] = Theme.textColor
            }
        }
        return super.shouldChangeText(in: affectedCharRange, replacementString: replacementString)
    }

    override func didChangeText() {
        super.didChangeText()
        if let current = storageNote ?? EditTextView.note {
            lastEditedNoteID = ObjectIdentifier(current)
        }
        editorJustReplacedRanges = []
        refreshWikilinkCompletion()
        if editorSearchBar != nil, !editorLastSearchText.isEmpty {
            handleSearchInput(editorLastSearchText, jumpToFirstMatch: false)
        }

        // Update preview in split mode with adaptive debounce.
        // Skip update when IME is composing to avoid interrupting Chinese/Japanese input.
        if isSplitModeActive, EditTextView.note != nil {
            splitViewUpdateTimer?.invalidate()
            let eventDrivenDelay = window?.currentEvent == nil ? 0 : splitPreviewUpdateDelay
            splitViewUpdateTimer = Timer.scheduledTimer(withTimeInterval: eventDrivenDelay, repeats: false) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self = self else { return }
                    // Skip if IME is still composing (marked text present)
                    if self.hasMarkedText() { return }
                    if let note = EditTextView.note {
                        self.markdownView?.updateContent(note: note)
                    }
                }
            }
            splitPreviewUpdateDelay = 0.15
        }
    }

    private func updateSplitPreviewDelay(for replacementString: String?) {
        guard isSplitModeActive else { return }
        splitPreviewUpdateDelay = Self.splitPreviewDelay(for: replacementString)
    }

    /// A new line or a paste re-renders at once; single keys wait a beat.
    static func splitPreviewDelay(for replacementString: String?) -> TimeInterval {
        guard let replacementString else { return 0.15 }
        return replacementString.contains("\n") || replacementString.count > 1 ? 0 : 0.15
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        isComposingMarkedText = true
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        let active = hasMarkedText()
        isComposingMarkedText = active
        if active {
            wikilinkPopup?.hide()
        } else {
            finishMarkedText()
        }
    }

    override func unmarkText() {
        let wasComposing = isComposingMarkedText || hasMarkedText()
        isComposingMarkedText = false
        super.unmarkText()
        if wasComposing { finishMarkedText() }
    }

    private func finishMarkedText() {
        guard !isActivelyComposingIME, let storage = textStorage, storageNote === EditTextView.note else { return }
        if storage.length > 0 {
            let clamped = min(max(selectedRange().location, 0), storage.length)
            let par = storage.mutableString.paragraphRange(for: NSRange(location: clamped, length: 0))
            storage.rescanAfterMarkedTextCommit(in: par)
        }
        (delegate as? ViewController)?.commitMarkedTextIfNeeded(from: self)
    }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        let wasComposing = isActivelyComposingIME
        isComposingMarkedText = false
        super.insertText(string, replacementRange: replacementRange)
        if wasComposing { (delegate as? ViewController)?.commitMarkedTextIfNeeded(from: self) }
    }

    override func setSelectedRanges(
        _ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting stillSelectingFlag: Bool
    ) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelectingFlag)
        if !stillSelectingFlag, isWikilinkCompletionVisible {
            refreshWikilinkCompletion()
        }
    }

    override func scrollWheel(with event: NSEvent) {
        if isWikilinkCompletionVisible {
            hideWikilinkCompletion(dismissedByUser: false)
        }
        super.scrollWheel(with: event)
    }

    override func insertCompletion(_ word: String, forPartialWordRange charRange: NSRange, movement: Int, isFinal flag: Bool) {
        var final = flag
        if let event = window?.currentEvent, event.type == .keyDown, ["_", "/"].contains(event.characters) {
            final = false
        }
        super.insertCompletion(word, forPartialWordRange: charRange, movement: movement, isFinal: final)
    }

    /// Called on every key and click, arrow keys included, so the xattr write
    /// (and the file-event pause it needs) waits until the cursor rests.
    func saveCursorPosition() {
        guard let note = EditTextView.note, let range = selectedRanges.first as? NSRange, UserDefaultsManagement.restoreCursorPosition else {
            return
        }
        let url = note.url
        let location = range.lowerBound
        cursorSaveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.viewDelegate?.blockFSUpdates()
            var length = location
            let data = Data(bytes: &length, count: MemoryLayout.size(ofValue: length))
            try? url.setExtendedAttribute(data: data, forName: AppIdentifier.cursorKey)
            if let self, EditTextView.note === note {
                MacHandoffCoordinator.shared.advertise(
                    note: note, bodyLine: self.currentBodyLine(in: note), isEditing: !self.isPreviewModeActive)
            }
        }
        cursorSaveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }
    private var cursorSaveWork: DispatchWorkItem?

    // MARK: - Link Highlighting Performance Optimization
    private func shouldTriggerLinkHighlight(for event: NSEvent) -> Bool {
        switch Int(event.keyCode) {
        case kVK_Space, kVK_Return, kVK_Tab:
            return true
        case kVK_Delete, kVK_ForwardDelete:
            return true
        default:
            if let characters = event.characters {
                return characters.contains(where: { "]).>:\"'".contains($0) })
            }
            return false
        }
    }

    /// The caret's paragraph and the one before it: Return splits a line in
    /// two and a link can end up in either half. Marking the whole note on
    /// every Return was the one key that did.
    func paragraphsAroundCaret() -> NSRange? {
        guard let storage = textStorage else { return nil }
        let text = storage.mutableString
        let current = text.paragraphRange(for: NSRange(location: min(selectedRange().location, storage.length), length: 0))
        guard current.location > 0 else { return current }
        return NSUnionRange(text.paragraphRange(for: NSRange(location: current.location - 1, length: 0)), current)
    }

    private func shouldHighlightLinks(in paragraphRange: NSRange) -> Bool {
        guard let storage = textStorage,
            paragraphRange.location >= 0,
            paragraphRange.upperBound <= storage.length
        else {
            return false
        }

        let paragraph = storage.mutableString.substring(with: paragraphRange)
        let candidates = ["://", "www.", "miaoyan://", "/i/", "/files/", "[[", "]("]
        return candidates.contains(where: { paragraph.contains($0) })
    }

    private func scheduleLinkHighlight(range: NSRange? = nil, immediate: Bool = false) {
        linkHighlightTimer?.invalidate()

        let delay: TimeInterval = immediate ? 0 : 0.05
        let targetRange = range

        linkHighlightTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.isActivelyComposingIME, let storage = self.textStorage else { return }

                let safeRange: NSRange
                if let targetRange {
                    let location = min(max(0, targetRange.location), storage.length)
                    let upperBound = min(storage.length, targetRange.location + targetRange.length)
                    let length = max(upperBound - location, 0)
                    safeRange = NSRange(location: location, length: length)
                } else {
                    safeRange = NSRange(0..<storage.length)
                }

                guard safeRange.upperBound <= storage.length else { return }
                let processor = NotesTextProcessor(storage: storage, range: safeRange)
                processor.highlightLinks()
            }
        }
    }

    func restoreCursorPosition(needScrollToCursor: Bool = true) {
        guard let storage = textStorage else { return }
        guard UserDefaultsManagement.restoreCursorPosition else {
            setSelectedRange(NSRange(location: 0, length: 0))
            return
        }
        if let position = EditTextView.note?.getCursorPosition(),
            position >= 0 && position <= storage.length
        {
            setSelectedRange(NSRange(location: position, length: 0))
            if needScrollToCursor {
                scrollToCursor()
            }
        }
    }

    /// Single point that replaces the storage bytes wholesale and records
    /// which note they belong to. Every full-storage assignment must go
    /// through here so `storageNote` can never drift from the actual bytes.
    func publishStorage(_ content: NSAttributedString, owner: Note?) {
        hideWikilinkCompletion(dismissedByUser: false)
        linkHighlightTimer?.invalidate()
        styledRange = nil
        textStorage?.setAttributedString(content)
        storageNote = owner
    }

    func saveTextStorageContent(to note: Note) {
        guard !isActivelyComposingIME, let storage = textStorage else { return }
        // Refuse cross-note writes: when the buffer belongs to a different
        // note than the requested target (preview-family modes after a list
        // switch, see `storageNote` doc), copying it over would replace the
        // target note's entire content with another file's text (#543).
        guard let owner = storageNote, owner.isEqualURL(url: note.url) else {
            let mismatch = NSError(
                domain: "com.tw93.miaoyan.race",
                code: 3,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "textStorage owner (\(storageNote?.url.lastPathComponent ?? "nil")) != save target (\(note.url.lastPathComponent))"
                ])
            AppDelegate.trackError(mismatch, context: "EditTextView.saveTextStorageContent.ownerGuard")
            return
        }
        // Runs on every keystroke. Avoid cloning tens of thousands of syntax
        // attribute runs. Attachments still have to become Markdown first.
        if storage.containsAttachments(in: NSRange(0..<storage.length)) {
            note.content = storage.unLoadImages()
        } else {
            note.content = NSMutableAttributedString(string: storage.string)
        }
    }

    func getSearchText() -> String {
        guard let search = getViewController()?.search else { return "" }
        if let editor = search.currentEditor(), editor.selectedRange.length > 0 {
            let searchNS = search.stringValue as NSString
            let endIndex = min(max(0, editor.selectedRange.location), searchNS.length)
            return searchNS.substring(to: endIndex)
        }
        return search.stringValue
    }

    public func scrollToCursor(animated: Bool = false) {
        let cursorRange = NSRange(location: selectedRange().location, length: 0)
        guard !animated else {
            scrollRangeToVisible(cursorRange)
            return
        }

        NSAnimationContext.beginGrouping()
        NSAnimationContext.current.duration = 0
        NSAnimationContext.current.allowsImplicitAnimation = false
        scrollRangeToVisible(cursorRange)
        NSAnimationContext.endGrouping()
    }

    public func hasFocus() -> Bool {
        if let fr = window?.firstResponder, fr.isKind(of: EditTextView.self) {
            return true
        }
        return false
    }

    @IBAction func shiftLeft(_ sender: Any) {
        guard let note = EditTextView.note else { return }
        let f = TextFormatter(textView: self, note: note, shouldScanMarkdown: true)
        EditTextView.shouldForceRescan = true
        f.unTab()
    }

    @IBAction func shiftRight(_ sender: Any) {
        guard let note = EditTextView.note else { return }
        let f = TextFormatter(textView: self, note: note, shouldScanMarkdown: true)
        EditTextView.shouldForceRescan = true
        f.tab()
    }

    @IBAction func insertFileOrImage(_ sender: Any) {
        menuManager?.insertFileOrImage()
    }

    override func clicked(onLink link: Any, at charIndex: Int) {
        let range = NSRange(location: charIndex, length: 1)
        let char = attributedSubstring(forProposedRange: range, actualRange: nil)
        if char?.attribute(.attachment, at: 0, effectiveRange: nil) == nil {
            if !NSEvent.modifierFlags.contains(.command) {
                setSelectedRange(NSRange(location: charIndex, length: 0))
                saveCursorPosition()
                return
            }
            // A wikilink carries its text as written (`miaoyan://goto/My
            // Note#Setup|shown`), which macOS 12 and 13 cannot make a URL of
            // when it has a space, so the click did nothing there; it opens
            // in this app directly.
            let gotoPrefix = "miaoyan://goto/"
            if let text = link as? String, text.hasPrefix(gotoPrefix), let app = NSApp.delegate as? AppDelegate {
                app.openGotoTarget(wikilinkParts(String(text.dropFirst(gotoPrefix.count))).target)
                return
            }
            if let url = (link as? URL) ?? (link as? String).flatMap({ URL(string: $0) }) {
                if AppDelegate.openGuideLinkInProcess(url) { return }
                if url.isFileURL {
                    AppDelegate.openAttachment(url)
                    return
                }
                let config = NSWorkspace.OpenConfiguration()
                config.activates = false
                NSWorkspace.shared.open(url, configuration: config)
                return
            }
            super.clicked(onLink: link, at: charIndex)
            return
        }
        guard let linkString = link as? String else { return }
        AppDelegate.openAttachment(URL(fileURLWithPath: linkString))
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applySystemAppearance()
    }

    public func applySystemAppearance(force: Bool = false) {
        let appearanceType = UserDefaultsManagement.appearanceType
        let resolvedDark: Bool
        switch appearanceType {
        case .Light:
            resolvedDark = false
        case .Dark:
            resolvedDark = true
        case .System:
            resolvedDark = effectiveAppearance.isDark
        }

        if appearanceType == .System {
            AppEnvironment.current.userData.isDark = resolvedDark
        }

        guard let note = EditTextView.note else { return }
        guard getViewController() != nil else { return }

        // Only coalesce identical back-to-back callbacks; never drop a real
        // dark/light flip or explicit Settings change.
        let now = Date().timeIntervalSince1970
        let sameState =
            lastAppliedAppearanceState?.isDark == resolvedDark
            && lastAppliedAppearanceState?.type == appearanceType
        if !force, sameState, now - lastAppearanceChangeTime < 0.3 {
            return
        }
        lastAppearanceChangeTime = now
        lastAppliedAppearanceState = (resolvedDark, appearanceType)

        NotesTextProcessor.hl = nil
        NotesTextProcessor.highlight(note: note)

        if viewDelegate?.updatePreviewAppearanceInPlace(for: note) == true { return }

        // Don't toggle preview mode on theme change - just refresh the preview content
        if isPreviewModeActive && appearanceType == .System {
            viewDelegate?.refillEditArea(previewOnly: true, force: true)
        } else {
            viewDelegate?.refillEditArea()
        }
    }

    public func fillHighlightLinks(range: NSRange? = nil) {
        scheduleLinkHighlight(range: range, immediate: true)
    }

    /// Format's whole-buffer rewrite, highlighted in the same edit. It goes
    /// through shouldChangeText and didChangeText so it is one undo step of its own: written straight into the storage it was
    /// not on the stack, and Command-Z then replayed earlier typing at stale
    /// ranges in the reformatted text. Returns false when the editor refuses
    /// the edit (a read-only note).
    @discardableResult
    func replaceWholeBuffer(with newContent: String, note: Note) -> Bool {
        guard let storage = textStorage else {
            string = newContent
            return true
        }
        let fullRange = NSRange(location: 0, length: storage.length)
        breakUndoCoalescing()
        guard shouldChangeText(in: fullRange, replacementString: newContent) else { return false }
        storage.beginEditing()
        storage.replaceCharacters(in: fullRange, with: newContent)
        NotesTextProcessor.checkPerformanceLevel(attributedString: storage, note: note)
        if NotesTextProcessor.shouldUseSimplifiedHighlighting {
            NotesTextProcessor.highlightBasicMarkdown(attributedString: storage, note: note)
        } else {
            NotesTextProcessor.highlightMarkdown(attributedString: storage, note: note)
            NotesTextProcessor.highlightFencedAndIndentCodeBlocks(attributedString: storage)
        }
        storage.updateParagraphStyle()
        NotesTextProcessor(storage: storage, range: NSRange(location: 0, length: storage.length)).highlightLinks()
        storage.applyEditorLetterSpacing()
        ListHangingIndent.drawStructure(of: storage, editing: true)
        storage.endEditing()
        didChangeText()
        breakUndoCoalescing()
        return true
    }

    public func updateTextContainerInset() {
        let margin = CGFloat(UserDefaultsManagement.marginSize)
        let width = frame.width

        // Restore the original vertical inset baseline before applying bottom padding
        if !hasCapturedDefaultVerticalInset {
            defaultVerticalInset = max(0, textContainerInset.height - bottomPadding - extraTopPadding)
            hasCapturedDefaultVerticalInset = true
        }
        textContainerInset.height = defaultVerticalInset
        if let clipView = enclosingScrollView?.contentView, clipView.contentInsets.bottom != 0 {
            clipView.contentInsets.bottom = 0
        }

        // Set bottom padding for comfortable editing (4 lines of space)
        let lineHeight: CGFloat = 24
        let bottomPadding = lineHeight * 4
        self.bottomPadding = bottomPadding
        // Not added to: a frame change above may already have run this whole update.
        textContainerInset.height = defaultVerticalInset + extraTopPadding + bottomPadding

        // Full width, so wide windows never hit an invisible wrap wall mid-pane;
        // centred text takes the preview's column, the room shared by both sides.
        // Measured on the pane, as the title and the page are, not on the text
        // view, which is narrower where scroll bars always show.
        let paneWidth = enclosingScrollView?.frame.width ?? width
        let inset = margin + (isBesidePreview ? 0 : UserDefaultsManagement.centeredTextShift(in: paneWidth))
        let oldWidth = textContainer?.size.width ?? 0
        textContainerInset.width = inset
        guard let container = textContainer, width > 0 else { return }
        let textWidth = max(0, width - inset * 2)
        if !container.widthTracksTextView { container.widthTracksTextView = true }
        if abs(container.size.width - textWidth) > 0.5 {
            container.containerSize = NSSize(width: textWidth, height: CGFloat.greatestFiniteMagnitude)
        }
        if abs(oldWidth - textWidth) > 0.5, let storage = textStorage { TableColumnAligner.widthChanged(of: storage) }
    }

    override func makeTouchBar() -> NSTouchBar? {
        let touchBar = NSTouchBar()
        touchBar.delegate = self
        touchBar.defaultItemIdentifiers = []
        return touchBar
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event)
        let editTitle = I18n.str("Edit Link…")
        if let editLink = menu?.item(withTitle: editTitle) {
            menu?.removeItem(editLink)
        }
        let removeTitle = I18n.str("Remove Link")
        if let removeLink = menu?.item(withTitle: removeTitle) {
            menu?.removeItem(removeLink)
        }
        return menu
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        imagePreviewManager?.hideImagePreview()
    }

    override func mouseDragged(with event: NSEvent) {
        imagePreviewManager?.hideImagePreview()
        super.mouseDragged(with: event)
    }

    override func keyDown(with event: NSEvent) {
        imagePreviewManager?.hideImagePreview()
        guard
            !(event.modifierFlags.contains(.shift)
                && [
                    kVK_UpArrow,
                    kVK_DownArrow,
                    kVK_LeftArrow,
                    kVK_RightArrow,
                ].contains(Int(event.keyCode)))
        else {
            super.keyDown(with: event)
            return
        }

        if handleWikilinkCompletionKeyDown(event) { return }

        if event.keyCode == kVK_Escape {
            isEscapeDown = true
            if hasMarkedText() {
                shouldIgnoreEscapeNavigation = true
                super.keyDown(with: event)
                return
            }
            shouldIgnoreEscapeNavigation = false

            if isSearchBarVisible {
                hideSearchBar()
                return
            }
            if markdownView?.isSearchBarVisible == true {
                markdownView?.hideSearchBar()
                return
            }
        }

        guard let note = EditTextView.note else { return }
        if event.keyCode == kVK_Tab, !hasMarkedText() {
            breakUndoCoalescing()

            let formatter = TextFormatter(textView: self, note: note)
            if formatter.tableEdit(event.modifierFlags.contains(.shift) ? .previousCell : .nextCell) {
                // In a table Tab moves between cells and never expands templates.
            } else if !event.modifierFlags.contains(.shift), handleShortcutExpansion() {
                saveCursorPosition()
                return
            } else if event.modifierFlags.contains(.shift) {
                formatter.unTab()
            } else {
                formatter.tab()
            }
            saveCursorPosition()
            return
        }
        if event.keyCode == kVK_Return, !hasMarkedText() {
            breakUndoCoalescing()
            let formatter = TextFormatter(textView: self, note: note, shouldScanMarkdown: false)
            if event.modifierFlags.contains(.shift) {
                insertNewline(nil)
            } else if !formatter.tableEdit(.nextRow) {
                formatter.newLine()
            }
            fillHighlightLinks(range: paragraphsAroundCaret())
            saveCursorPosition()
            return
        }
        if event.keyCode == kVK_Delete, event.modifierFlags.contains(.option), !hasMarkedText() {
            deleteWordBackward(nil)
            return
        }

        super.keyDown(with: event)
        if shouldTriggerLinkHighlight(for: event) {
            if let paragraphRange = getParagraphRange() {
                if shouldHighlightLinks(in: paragraphRange) {
                    scheduleLinkHighlight(range: paragraphRange)
                }
            } else {
                scheduleLinkHighlight()
            }
        }
        saveCursorPosition()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard let characters = event.charactersIgnoringModifiers else {
            return super.performKeyEquivalent(with: event)
        }

        let parsedModifiers = parseModifiers(from: event)

        if parsedModifiers.option || parsedModifiers.control {
            return false
        }

        if parsedModifiers.commandOnly {
            if handleFindCommands(characters: characters, isShiftPressed: parsedModifiers.shiftPressed) {
                return true
            }
        }

        if shouldSkipKeyEquivalent(characters: characters, commandPressed: parsedModifiers.command) {
            return super.performKeyEquivalent(with: event)
        }

        let handled = super.performKeyEquivalent(with: event)
        ensureSearchBarVisibleAfterAppKit(handled: handled, characters: characters, modifiers: parsedModifiers)
        return handled
    }

    private struct KeyModifiers {
        let command: Bool
        let option: Bool
        let control: Bool
        let shiftPressed: Bool
        var commandOnly: Bool { command && !option && !control }
    }

    private func parseModifiers(from event: NSEvent) -> KeyModifiers {
        let baseFlags = event.modifierFlags.intersection([.command, .option, .control, .shift, .capsLock])
        let normalized = baseFlags.subtracting(.capsLock)
        return KeyModifiers(
            command: normalized.contains(.command),
            option: normalized.contains(.option),
            control: normalized.contains(.control),
            shiftPressed: event.modifierFlags.contains(.shift)
        )
    }

    private func handleFindCommands(characters: String, isShiftPressed: Bool) -> Bool {
        if shouldRouteFindToPreview(), let web = markdownView {
            return handlePreviewFindCommands(characters: characters, isShiftPressed: isShiftPressed, webView: web)
        } else {
            return handleEditorFindCommands(characters: characters, isShiftPressed: isShiftPressed)
        }
    }

    private func handlePreviewFindCommands(characters: String, isShiftPressed: Bool, webView: MPreviewView) -> Bool {
        switch characters.lowercased() {
        case "f":
            webView.showSearchBar()
            return true
        case "g":
            isShiftPressed ? webView.findPrevious() : webView.findNext()
            return true
        default:
            return false
        }
    }

    private func handleEditorFindCommands(characters: String, isShiftPressed: Bool) -> Bool {
        switch characters.lowercased() {
        case "f":
            showSearchBar()
            return true
        case "g":
            if editorSearchBar == nil {
                showSearchBar(prefilledText: editorLastSearchText.isEmpty ? nil : editorLastSearchText)
            }
            isShiftPressed ? findPrevious() : findNext()
            return true
        default:
            return false
        }
    }

    private func shouldSkipKeyEquivalent(characters: String, commandPressed: Bool) -> Bool {
        return characters == "\u{1f}\u{a}" || (characters == "\u{0}" && commandPressed)
    }

    private func ensureSearchBarVisibleAfterAppKit(handled: Bool, characters: String, modifiers: KeyModifiers) {
        guard handled && modifiers.commandOnly else { return }
        switch characters.lowercased() {
        case "f":
            if !isSearchBarVisible {
                showSearchBar()
            }
        case "g":
            if !isSearchBarVisible {
                showSearchBar(prefilledText: editorLastSearchText.isEmpty ? nil : editorLastSearchText)
            }
        default:
            break
        }
    }

    override func keyUp(with event: NSEvent) {
        if event.keyCode == kVK_Escape {
            let beganHere = isEscapeDown
            isEscapeDown = false
            if shouldIgnoreEscapeNavigation || !beganHere {
                shouldIgnoreEscapeNavigation = false
                super.keyUp(with: event)
                return
            }

            guard let vc = window?.contentViewController as? ViewController else {
                super.keyUp(with: event)
                return
            }
            // Skip navigation when the user is cancelling an active IME composition.
            vc.notesTableView.window?.makeFirstResponder(vc.notesTableView)
            if let selectedNote = EditTextView.note,
                let noteIndex = vc.notesTableView.getIndex(selectedNote)
            {
                vc.notesTableView.selectRowIndexes([noteIndex], byExtendingSelection: false)
                vc.notesTableView.scrollRowToVisible(noteIndex)
            }
            return
        }
        super.keyUp(with: event)
    }

    // MARK: - Editor Search

    func showSearchBar(prefilledText: String? = nil, mode: PreviewSearchBar.Mode = .find) {
        let vc = getViewController()
        guard
            let scrollView = enclosingScrollView ?? vc?.editAreaScroll,
            let containerView = vc?.view
        else {
            return
        }

        if let note = EditTextView.note {
            note.ensureContentLoaded()
            if let storage = textStorage, storage.length == 0, note.content.length > 0 {
                publishStorage(note.content, owner: note)
            }
        }
        let barAlreadyVisible = editorSearchBar != nil

        if editorSearchBar == nil {
            let bar = PreviewSearchBar(frame: .zero)
            bar.translatesAutoresizingMaskIntoConstraints = false
            bar.configureAppearance(baseColor: editorSearchBaseColor())
            bar.onSearch = { [weak self] text in
                self?.handleSearchInput(text, jumpToFirstMatch: true)
            }
            bar.onNext = { [weak self] in self?.findNext() }
            bar.onPrevious = { [weak self] in self?.findPrevious() }
            bar.onReplace = { [weak self] replaceText in
                self?.replaceNext(with: replaceText)
            }
            bar.onReplaceAll = { [weak self] replaceText in
                self?.replaceAll(with: replaceText)
            }
            bar.onClose = { [weak self] in
                self?.hideSearchBar()
            }
            if containerView.subviews.contains(where: { $0 === bar }) == false {
                containerView.addSubview(bar, positioned: .above, relativeTo: scrollView)
            }
            bar.setContentHuggingPriority(.defaultLow, for: .horizontal)
            bar.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
            let barHeight: CGFloat = (mode == .replace) ? 76 : 40
            let heightConstraint = bar.heightAnchor.constraint(greaterThanOrEqualToConstant: barHeight)
            editorSearchBarHeightConstraint = heightConstraint
            editorSearchBarConstraints = bar.constraints(in: scrollView, trailing: 24) + [heightConstraint]
            NSLayoutConstraint.activate(editorSearchBarConstraints)
            editorSearchBar = bar
        } else {
            let newHeight: CGFloat = (mode == .replace) ? 76 : 40
            editorSearchBarHeightConstraint?.constant = newHeight
        }

        editorSearchBar?.setMode(mode)

        if prefilledText != nil || !barAlreadyVisible {
            let seed = prefilledText ?? selectionSearchSeed()
            if let seed, !seed.isEmpty {
                editorSearchBar?.setSearchText(seed)
                handleSearchInput(seed, jumpToFirstMatch: true)
            } else {
                editorSearchBar?.setSearchText("")
                handleSearchInput("", jumpToFirstMatch: true)
            }
        }

        containerView.layoutSubtreeIfNeeded()
        editorSearchBar?.focusSearchField()
    }

    func hideSearchBar(restoreFocus: Bool = true) {
        let hadBar = editorSearchBar != nil || !editorSearchRanges.isEmpty
        // Closed by Escape in the find field: its keyUp then reaches this view
        // and would move focus to the note list, where the next key typed
        // selected a note instead of editing.
        if hadBar, let event = NSApp.currentEvent, event.type == .keyDown, event.keyCode == kVK_Escape {
            shouldIgnoreEscapeNavigation = true
        }
        clearEditorSearchHighlights()
        editorSearchRanges.removeAll()
        editorCurrentMatchIndex = 0
        editorLastSearchText = ""
        if let bar = editorSearchBar {
            bar.removeFromSuperview()
            editorSearchBar = nil
        }
        if !editorSearchBarConstraints.isEmpty {
            NSLayoutConstraint.deactivate(editorSearchBarConstraints)
            editorSearchBarConstraints.removeAll()
        }
        editorSearchBarHeightConstraint = nil
        if hadBar, restoreFocus {
            window?.makeFirstResponder(self)
        }
    }

    func findNext() {
        guard !editorSearchRanges.isEmpty else { return }
        editorCurrentMatchIndex = (editorCurrentMatchIndex + 1) % editorSearchRanges.count
        focusSearchResult(at: editorCurrentMatchIndex)
        editorSearchBar?.updateMatchInfo(current: editorCurrentMatchIndex + 1, total: editorSearchRanges.count)
    }

    func findPrevious() {
        guard !editorSearchRanges.isEmpty else { return }
        editorCurrentMatchIndex = (editorCurrentMatchIndex - 1 + editorSearchRanges.count) % editorSearchRanges.count
        focusSearchResult(at: editorCurrentMatchIndex)
        editorSearchBar?.updateMatchInfo(current: editorCurrentMatchIndex + 1, total: editorSearchRanges.count)
    }

    func replaceNext(with replaceText: String) {
        guard editorSearchRanges.indices.contains(editorCurrentMatchIndex), let storage = textStorage else { return }

        let currentRange = editorSearchRanges[editorCurrentMatchIndex]
        if editorJustReplacedRanges.contains(where: { NSIntersectionRange($0, currentRange).length == currentRange.length }) { return }
        guard shouldChangeText(in: currentRange, replacementString: replaceText) else { return }
        // Ranges after this match move by the length change; didChangeText clears the list, so keep it aside.
        let inserted = NSRange(location: currentRange.location, length: (replaceText as NSString).length)
        let delta = inserted.length - currentRange.length
        var done = editorJustReplacedRanges.map { $0.location >= NSMaxRange(currentRange) ? NSRange(location: $0.location + delta, length: $0.length) : $0 }
        done.append(inserted)
        storage.replaceCharacters(in: currentRange, with: replaceText)
        didChangeText()  // searches again, so the ranges below belong to the new text
        editorJustReplacedRanges = done
        if !editorSearchRanges.isEmpty {
            // Go on after the replacement, skipping every match inside text Replace wrote, or each Replace rewrites it.
            let outside: (NSRange) -> Bool = { match in done.allSatisfy { NSIntersectionRange($0, match).length == 0 } }
            editorCurrentMatchIndex =
                editorSearchRanges.firstIndex { $0.location >= NSMaxRange(inserted) && outside($0) }
                ?? editorSearchRanges.firstIndex(where: outside) ?? 0
            focusSearchResult(at: editorCurrentMatchIndex)
            editorSearchBar?.updateMatchInfo(current: editorCurrentMatchIndex + 1, total: editorSearchRanges.count)
        }
    }

    func replaceAll(with replaceText: String) {
        guard !editorSearchRanges.isEmpty, let storage = textStorage else { return }

        let sortedRanges = editorSearchRanges.sorted { $0.location > $1.location }

        undoManager?.beginUndoGrouping()
        for range in sortedRanges where shouldChangeText(in: range, replacementString: replaceText) {
            storage.replaceCharacters(in: range, with: replaceText)
        }
        didChangeText()
        undoManager?.endUndoGrouping()
    }

    private func handleSearchInput(_ text: String, jumpToFirstMatch: Bool) {
        if text != editorLastSearchText { editorJustReplacedRanges = [] }
        editorLastSearchText = text
        clearEditorSearchHighlights()
        guard let storage = textStorage, !text.isEmpty else {
            editorSearchRanges.removeAll()
            editorCurrentMatchIndex = 0
            editorSearchBar?.updateMatchInfo(current: 0, total: 0)
            return
        }

        let nsString = storage.string as NSString
        var ranges: [NSRange] = []
        var searchRange = NSRange(location: 0, length: nsString.length)

        while searchRange.length > 0 {
            let found = nsString.range(of: text, options: [.caseInsensitive, .diacriticInsensitive], range: searchRange)
            guard found.location != NSNotFound else { break }
            ranges.append(found)
            let nextLocation = found.location + max(found.length, 1)
            searchRange = NSRange(location: nextLocation, length: nsString.length - nextLocation)
        }

        editorSearchRanges = ranges

        guard !ranges.isEmpty else {
            editorCurrentMatchIndex = 0
            editorSearchBar?.updateMatchInfo(current: 0, total: 0)
            return
        }

        applyEditorSearchHighlights(for: ranges)

        if jumpToFirstMatch || !editorSearchRanges.indices.contains(editorCurrentMatchIndex) {
            editorCurrentMatchIndex = 0
        }

        if jumpToFirstMatch {
            focusSearchResult(at: editorCurrentMatchIndex)
        }

        editorSearchBar?.updateMatchInfo(current: editorCurrentMatchIndex + 1, total: editorSearchRanges.count)
    }

    private func applyEditorSearchHighlights(for ranges: [NSRange]) {
        guard let layoutManager = layoutManager else { return }
        let highlightColor = Theme.searchMatch
        for range in ranges {
            layoutManager.addTemporaryAttribute(.backgroundColor, value: highlightColor, forCharacterRange: range)
        }
    }

    private func clearEditorSearchHighlights() {
        // Highlights move with edits but editorSearchRanges do not, so clear the
        // whole text. The list search's marks go with them, colour and all, or
        // their light words stayed on the bare page.
        LinkHighlighter.clearMatches(in: self)
    }

    private func focusSearchResult(at index: Int) {
        guard editorSearchRanges.indices.contains(index) else { return }
        let range = editorSearchRanges[index]
        setSelectedRange(range)
        scrollRangeToVisible(range)
    }

    private func selectionSearchSeed() -> String? {
        let range = selectedRange()
        guard range.length > 0, let storage = textStorage else { return nil }
        let nsString = storage.string as NSString
        return nsString.substring(with: range)
    }

    func useSelectionForFind() {
        guard let seed = selectionSearchSeed(), !seed.isEmpty else {
            showSearchBar()
            return
        }
        if editorSearchBar == nil {
            showSearchBar(prefilledText: seed)
        } else {
            editorSearchBar?.setSearchText(seed)
            handleSearchInput(seed, jumpToFirstMatch: true)
        }
    }

    private func shouldRouteFindToPreview() -> Bool {
        guard let web = markdownView else { return false }
        if web.isHidden {
            return false
        }
        return isPreviewModeActive || isPresentationModeActive || isMagicPPTModeActive
    }

    private func editorSearchBaseColor() -> NSColor {
        editorUsesDarkTheme() ? Theme.previewDarkBackgroundColor : Theme.backgroundColor
    }

    private func editorUsesDarkTheme() -> Bool {
        switch UserDefaultsManagement.appearanceType {
        case .Light:
            return false
        case .Dark:
            return true
        case .System:
            return UserDataService.instance.isDark
        }
    }

    override func performTextFinderAction(_ sender: Any?) {
        guard let menuItem = sender as? NSMenuItem else {
            super.performTextFinderAction(sender)
            return
        }

        if handleTextFinderAction(tag: menuItem.tag) {
            return
        }

        if handleFindPanelAction(tag: menuItem.tag) {
            return
        }

        super.performTextFinderAction(sender)
    }

    private func handleTextFinderAction(tag: Int) -> Bool {
        guard let finderAction = NSTextFinder.Action(rawValue: tag) else {
            return false
        }

        switch finderAction {
        case .showFindInterface:
            showSearchBar()
            return true
        case .hideFindInterface:
            hideSearchBar()
            return true
        case .nextMatch:
            ensureSearchBarVisible()
            findNext()
            return true
        case .previousMatch:
            ensureSearchBarVisible()
            findPrevious()
            return true
        default:
            return false
        }
    }

    private func handleFindPanelAction(tag: Int) -> Bool {
        guard let panelAction = NSFindPanelAction(rawValue: UInt(tag)) else {
            return false
        }

        switch panelAction {
        case .next:
            ensureSearchBarVisible()
            findNext()
            return true
        case .previous:
            ensureSearchBarVisible()
            findPrevious()
            return true
        default:
            return false
        }
    }

    private func ensureSearchBarVisible() {
        if !isSearchBarVisible {
            showSearchBar(prefilledText: nil)
        }
    }

    override func performFindPanelAction(_ sender: Any?) {
        var resolvedAction: NSFindPanelAction?

        if let menuItem = sender as? NSMenuItem {
            resolvedAction = NSFindPanelAction(rawValue: UInt(menuItem.tag))
        } else if let number = sender as? NSNumber {
            resolvedAction = NSFindPanelAction(rawValue: number.uintValue)
        }

        guard let action = resolvedAction else {
            showSearchBar()
            return
        }

        switch action {
        case .showFindPanel:
            showSearchBar()
        case .next:
            if !isSearchBarVisible {
                showSearchBar(prefilledText: editorLastSearchText.isEmpty ? nil : editorLastSearchText)
            }
            findNext()
        case .previous:
            if !isSearchBarVisible {
                showSearchBar(prefilledText: editorLastSearchText.isEmpty ? nil : editorLastSearchText)
            }
            findPrevious()
        case .setFindString:
            useSelectionForFind()
        default:
            super.performFindPanelAction(sender)
        }
    }
}
