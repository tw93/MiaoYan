import AppKit
import MiaoYanCore
import SwiftUI

/// The storyboard window's split-view arithmetic, kept free of views so it
/// can be tested: the pane widths of `EditorContentSplitView`, the preview
/// debounce of `EditTextView` and the line mapping of the scroll sync in
/// `ViewController+Editor`.
enum ShellSplitMath {
    static let minPaneWidth: CGFloat = 200
    static let maxPaneWidth: CGFloat = 1200
    static let preferredDefaultWidth: CGFloat = 600
    /// The preview follows typing this long after the last key.
    static let typingDelay: TimeInterval = 0.15

    /// The editor pane's width for a split `total` points wide: the saved
    /// ratio, or half (at most 600pt) the first time, kept 200pt from either
    /// edge and under 1200pt.
    static func editorWidth(total: CGFloat, savedRatio: Double) -> CGFloat {
        let total = max(total, 1)
        var width = savedRatio > 0 ? total * CGFloat(min(savedRatio, 1)) : min(total * 0.5, preferredDefaultWidth)
        width = max(minPaneWidth, min(width, min(total - minPaneWidth, maxPaneWidth)))
        return min(width, total)
    }

    /// A new line or a paste re-renders at once; single keys wait a beat.
    static func previewDelay(forReplacement replacement: String?) -> TimeInterval {
        guard let replacement else { return typingDelay }
        return replacement.contains(where: \.isNewline) || replacement.count > 1 ? 0 : typingDelay
    }

    /// The character index each line starts at.
    static func lineStarts(of text: String) -> [Int] {
        let ns = text as NSString
        var starts = [0]
        let all = NSRange(location: 0, length: ns.length)
        ns.enumerateSubstrings(in: all, options: [.byLines, .substringNotRequired]) { _, _, enclosing, _ in
            let next = NSMaxRange(enclosing)
            if next < ns.length { starts.append(next) }
        }
        return starts
    }

    /// The 1-based line of the body (the numbering the preview's
    /// data-sourcepos uses, without the frontmatter) holding `index`.
    static func bodyLine(atCharacter index: Int, lineStarts starts: [Int], frontmatterLines: Int) -> Int {
        guard !starts.isEmpty else { return 1 }
        var low = 0
        var high = starts.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if starts[mid] <= index { low = mid } else { high = mid - 1 }
        }
        return max(low + 1 - frontmatterLines, 1)
    }

    /// The 0-based buffer line a preview position (1-based body line plus a
    /// fraction) falls on, and how far into that line.
    static func bufferLine(forPreviewLine line: CGFloat, frontmatterLines: Int) -> (line: Int, fraction: CGFloat) {
        let whole = Int(line)
        return (whole - 1 + frontmatterLines, line - CGFloat(whole))
    }

    /// The preview position of a point `fraction` down buffer line `line`.
    /// The preview has no frontmatter, so all of it reads as the top of the
    /// body's first line.
    static func previewLine(bufferLine line: Int, fraction: CGFloat, frontmatterLines: Int) -> CGFloat {
        let body = line + 1 - frontmatterLines
        return body < 1 ? 1 : CGFloat(body) + max(0, min(fraction, 0.999))
    }

    /// How near its end the editor is: 0 until its last screenful, 1 at the
    /// end. The preview uses it to reach its own end together with the
    /// editor when the note's tail is taller there than in the source.
    static func endPull(offset: CGFloat, maxOffset: CGFloat, viewport: CGFloat) -> CGFloat {
        guard maxOffset > 0 else { return 0 }
        let zone = min(max(viewport, 1), maxOffset)
        return max(0, min(1 - (maxOffset - offset) / zone, 1))
    }
}

/// Where a source line sits in the editor, for the split view's scroll sync
/// in both windows. A line is a line of the file: a paragraph that wraps to
/// ten rows is one line ten rows tall, and a position inside it is a fraction.
extension EditTextView {
    /// The 0-based buffer line under `y` (in the document view) and how far
    /// down that line `y` is.
    func sourceLine(atDocumentY y: CGFloat, lineStarts starts: [Int]) -> (line: Int, fraction: CGFloat)? {
        guard let layout = layoutManager, let container = textContainer, let storage = textStorage, !starts.isEmpty else { return nil }
        let inContainer = max(y - textContainerOrigin.y, 0)
        let index = layout.characterIndex(for: NSPoint(x: 8, y: inContainer), in: container, fractionOfDistanceBetweenInsertionPoints: nil)
        let line = ShellSplitMath.bodyLine(atCharacter: min(index, storage.length), lineStarts: starts, frontmatterLines: 0) - 1
        guard let rect = sourceLineRect(line, lineStarts: starts), rect.height > 0 else { return (line, 0) }
        return (line, max(0, min((y - rect.minY) / rect.height, 0.999)))
    }

    /// The document-view y of the point `fraction` down buffer line `line`.
    func documentY(ofSourceLine line: Int, fraction: CGFloat, lineStarts starts: [Int]) -> CGFloat? {
        guard let rect = sourceLineRect(line, lineStarts: starts) else { return nil }
        return rect.minY + max(0, min(fraction, 1)) * rect.height
    }

    /// The box of a whole source line, every row it wraps to, in the document view.
    private func sourceLineRect(_ line: Int, lineStarts starts: [Int]) -> NSRect? {
        guard let layout = layoutManager, let container = textContainer, let storage = textStorage, !starts.isEmpty else { return nil }
        let index = max(0, min(line, starts.count - 1))
        let start = min(starts[index], storage.length)
        let end = index + 1 < starts.count ? min(starts[index + 1], storage.length) : storage.length
        let glyphs = layout.glyphRange(forCharacterRange: NSRange(location: start, length: max(end - start, 0)), actualCharacterRange: nil)
        var rect = layout.boundingRect(forGlyphRange: glyphs, in: container)
        // The empty line after a final line break has no glyph of its own.
        if rect.height <= 0, start == storage.length { rect = layout.extraLineFragmentRect }
        guard rect.height > 0 else { return nil }
        return rect.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
    }
}

/// Owns the one `EditTextView` the shell uses and does for it what
/// `ViewController` does for the storyboard editor: configures it, fills it
/// with the open note and persists every edit. The editor survives mode
/// switches, so its undo history and scroll position do too.
@available(macOS 14, *)
@MainActor
final class ShellEditorController: NSObject, NSTextViewDelegate {
    /// Holds the scroll view and, when open, the editor's find bar.
    let container = NSView()
    let scrollView: ShellEditorScrollView
    let textView: EditTextView
    /// Called after an edit lands in the note.
    var onContentChange: (() -> Void)?
    /// Called before an edit is saved, so disk events from the save itself
    /// can be held off.
    var onWillSave: (() -> Void)?
    /// Called when Format starts and ends, for the button's busy state.
    var onFormattingChange: ((Bool) -> Void)?

    private let formatWorker = MarkdownFormatWorker()
    private var formatTask: Task<Void, Never>?
    private var formatRequestID = 0
    /// The text Format or Clean Typography left, so the Command-Z that
    /// undoes it keeps the cursor where it is, as in the storyboard window.
    private var formatContent = ""

    override init() {
        scrollView = ShellEditorScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false

        textView = EditTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 600))
        textView.isShellHosted = true
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.focusRingType = .none
        textView.allowsUndo = true
        textView.usesFontPanel = true
        textView.smartInsertDeleteEnabled = true
        textView.drawsBackground = true
        textView.backgroundColor = ShellPalette.background
        textView.insertionPointColor = .textColor
        // The rest of the storyboard text view's attributes (Main.storyboard)
        // that a text view made in code does not share.
        textView.isAutomaticTextCompletionEnabled = false
        textView.importsGraphics = true
        textView.allowsDocumentBackgroundColorChange = true
        textView.allowsCharacterPickerTouchBarItem = false
        textView.configureOnLoad()

        // ViewController.configureEditor
        textView.usesFindBar = false
        textView.isIncrementalSearchingEnabled = true
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.textStorage?.delegate = textView.textStorage
        textView.followWidthForTables()
        textView.linkTextAttributes = [.foregroundColor: Theme.highlightColor]
        // ViewController.configureLayout: images scale down to the column,
        // and nothing is editable until a note is filled in.
        textView.layoutManager?.defaultAttachmentScaling = .scaleProportionallyDown
        textView.defaultParagraphStyle = NSTextStorage.getParagraphStyle()
        textView.isEditable = false

        super.init()
        textView.delegate = self
        scrollView.documentView = textView
        scrollView.editor = textView
        scrollView.frame = container.bounds
        scrollView.autoresizingMask = [.width, .height]
        container.addSubview(scrollView)
    }

    /// The list's search, whose keywords an opened note highlights.
    var searchQuery: (() -> String)? {
        get { textView.shellSearchText }
        set { textView.shellSearchText = newValue }
    }

    /// The editor comes on screen with `note`. Loads it unless the buffer
    /// already holds it, and then takes any text written while the editor
    /// was away: a task ticked in the preview is saved to the note alone,
    /// since the hidden editor is out of the window where the checkbox
    /// handler looks for it, and the next keystroke would otherwise save the
    /// old buffer back over the tick.
    func show(_ note: Note) {
        if textView.storageNote === note {
            refillIfStale(note)
        } else {
            update(note)
        }
        // Once the pane is laid out, for what a mode change left to do
        // (selection, scroll, focus).
        DispatchQueue.main.async { [weak self] in self?.onShow?() }
    }

    /// Called after the editor comes on screen.
    var onShow: (() -> Void)?

    /// The editor is already on screen and the open note may have changed.
    func update(_ note: Note) {
        guard textView.storageNote !== note else { return }
        // NotesTableView: switching notes closes the editor's find bar.
        if textView.isSearchBarVisible { textView.hideSearchBar(restoreFocus: false) }
        // The storyboard list's fill: keywords of a search highlighted, the
        // scroll left alone rather than moved to the saved cursor.
        textView.fill(note: note, options: .silent)
        textView.updateTextContainerInset()
        let activeSearch = (searchQuery?() ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        // Another note starts at its top unless a search match is shown. The
        // scroll offset of a longer note read before left a short one scrolled
        // past its end, a blank pane; a title-only match has none in the body.
        // A note not read yet is filled a moment later, so the match waits
        // for it rather than moving the note before it; the top comes first,
        // which also holds when the fill takes longer than the wait.
        scrollView.contentView.scroll(to: .zero)
        scrollView.reflectScrolledClipView(scrollView.contentView)
        textView.whenHolding(note) { [weak self] in
            guard let self, self.textView.storageNote === note else { return }
            self.textView.scrollToFirstSearchMatchIfNeeded(search: activeSearch)
        }
        invalidateLineStarts()
    }

    private func refillIfStale(_ note: Note) {
        guard note.isContentLoaded, !note.loadFailed, let storage = textView.textStorage else { return }
        let buffer =
            storage.containsAttachments
            ? NSMutableAttributedString(attributedString: storage).unLoadImages().string : storage.string
        guard buffer != note.content.string else { return }
        reload(note)
    }

    private var reloadEpoch = 0

    /// Reloads `note` into the buffer (a zoom, a font or appearance change,
    /// new text from disk), keeping the scroll position and, as
    /// `ViewController.refillEditArea` does, the live caret rather than the
    /// cursor saved on disk. A selection survives when the text is the same;
    /// new text keeps only the caret.
    func reload(_ note: Note) {
        reloadEpoch &+= 1
        let epoch = reloadEpoch
        // A file changed outside is read after an await inside fill, which
        // would then put back the saved cursor once this had returned. Read
        // it first, so the fill below runs at once.
        guard note.invalidateIfChangedOnDisk() else {
            applyReload(note)
            return
        }
        Task { [weak self] in
            await note.ensureContentLoadedAsync()
            guard let self, self.reloadEpoch == epoch, self.textView.storageNote === note else { return }
            self.applyReload(note)
        }
    }

    private func applyReload(_ note: Note) {
        let top = scrollView.contentView.bounds.origin.y
        let before = textView.string
        let selection = textView.selectedRange()
        textView.fill(note: note, options: FillOptions(highlight: false, saveTyping: false, force: true, needScrollToCursor: false))
        if note.isContentLoaded, textView.storageNote === note {
            let length = (textView.string as NSString).length
            let location = min(selection.location, length)
            let kept = textView.string == before ? min(selection.length, length - location) : 0
            textView.setSelectedRange(NSRange(location: location, length: kept))
        }
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: top))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        invalidateLineStarts()
    }

    /// The storyboard window's empty list after a delete: the buffer and the
    /// open note are let go, without a save, so nothing can write the removed
    /// note's text again (#543).
    func clear() {
        reloadEpoch &+= 1
        textView.clear()
        invalidateLineStarts()
    }

    // MARK: - Scroll position

    /// How far down the editor is scrolled, 0 to 1.
    var scrollRatio: CGFloat {
        guard let document = scrollView.documentView else { return 0 }
        let range = document.bounds.height - scrollView.contentSize.height
        let top = scrollView.contentView.bounds.origin.y
        return range > 0 && top > 0 ? top / range : 0
    }

    func setScrollRatio(_ ratio: CGFloat) {
        scrollView.layoutSubtreeIfNeeded()
        if let container = textView.textContainer { textView.layoutManager?.ensureLayout(for: container) }
        guard ratio > 0, let document = scrollView.documentView else { return }
        let range = max(document.bounds.height - scrollView.contentSize.height, 0)
        guard range > 0 else { return }
        document.scroll(NSPoint(x: 0, y: range * min(ratio, 1)))
    }

    /// The buffer line at the top of the editor and how far down it the view
    /// starts, kept on the way into preview.
    var topPlace: (line: Int, fraction: CGFloat)? {
        textView.sourceLine(atDocumentY: scrollView.contentView.bounds.origin.y, lineStarts: lineStarts())
    }

    /// Back from preview, the line kept on entry goes to the top again, as
    /// the storyboard window does since 4ffec20d. A ratio of the scroll range
    /// laid out the whole note first (about 250 ms on a 1 MB note), and taken
    /// while the height was still an estimate it put the editor elsewhere.
    /// Laying out the one screen below the line is enough for the scroll
    /// range to reach it.
    func scroll(toTopPlace place: (line: Int, fraction: CGFloat)) {
        scrollView.layoutSubtreeIfNeeded()
        guard let layout = textView.layoutManager, let container = textView.textContainer,
            let y = textView.documentY(ofSourceLine: place.line, fraction: place.fraction, lineStarts: lineStarts())
        else { return }
        let screen = NSRect(x: 0, y: y - textView.textContainerOrigin.y, width: container.size.width, height: scrollView.contentSize.height)
        layout.ensureLayout(forBoundingRect: screen, in: container)
        scrollView.contentView.setBoundsOrigin(NSPoint(x: 0, y: max(0, min(y, maxScrollOffset))))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    /// The body line at the top of the editor, for the preview to scroll to.
    func topBodyLine() -> CGFloat {
        previewLine(atDocumentY: scrollView.contentView.bounds.origin.y)
    }

    /// The preview's line for a height in the editor's document.
    private func previewLine(atDocumentY y: CGFloat) -> CGFloat {
        let starts = lineStarts()
        guard let place = textView.sourceLine(atDocumentY: y, lineStarts: starts) else { return 1 }
        return ShellSplitMath.previewLine(bufferLine: place.line, fraction: place.fraction, frontmatterLines: frontmatterLines)
    }

    /// How far the editor can scroll.
    private var maxScrollOffset: CGFloat {
        max((scrollView.documentView?.bounds.height ?? 0) - scrollView.contentSize.height, 0)
    }

    private var lineStartsCache: [Int]?
    private var lineStartsLength = -1
    private var frontmatterLines = 0

    private func lineStarts() -> [Int] {
        // Read the length before the string: `string` copies the whole buffer.
        let length = textView.textStorage?.length ?? (textView.string as NSString).length
        if let cached = lineStartsCache, lineStartsLength == length { return cached }
        let text = textView.string
        let starts = ShellSplitMath.lineStarts(of: text)
        lineStartsCache = starts
        lineStartsLength = length
        frontmatterLines = Frontmatter.lineCount(of: text)
        return starts
    }

    private func invalidateLineStarts() {
        lineStartsCache = nil
        lineStartsLength = -1
    }

    // MARK: - Split view

    /// The preview beside the editor in split mode. While set, the two
    /// scroll together and the preview follows typing.
    private(set) weak var splitPreview: MPreviewView?
    private var clipObserver: NSObjectProtocol?
    /// Held while one side scrolls the other, so the echo does not bounce back.
    private var syncSuppression = 0
    /// The editor offset the preview last followed.
    private var lastSyncedOffset: CGFloat = -1
    /// The editor moved while the preview was still settling from the last
    /// sync; it follows once more when that ends, so a fast scroll does not
    /// leave the preview where the editor was a moment before it stopped.
    private var editorScrolledWhileSettling = false
    /// True while the preview is moving the editor.
    private var isFollowingPreview = false
    private var previewDelay = ShellSplitMath.typingDelay
    private var previewTimer: Timer?

    /// Puts the editor's container in the left pane, sized by its mask. The
    /// edit-only view hands it over with Auto Layout switched on by SwiftUI's
    /// host and no constraints, which the layout engine sized to nothing:
    /// split mode's editor drew blank or ran under the preview, and the
    /// container came back to the edit-only view through a zero size that
    /// left its scroll view twice the column, over the header, the whole note
    /// column blank (2026-11-21, a size log of a scripted run).
    func moveContainer(into pane: NSView) {
        container.translatesAutoresizingMaskIntoConstraints = true
        if container.superview !== pane {
            container.frame = pane.bounds
            pane.addSubview(container)
        }
        container.autoresizingMask = [.width, .height]
        textView.isBesidePreview = true
    }

    func attachSplitPreview(_ preview: MPreviewView?) {
        guard preview !== splitPreview else { return }
        splitPreview?.scrollDelegate = nil
        if let clipObserver { NotificationCenter.default.removeObserver(clipObserver) }
        clipObserver = nil
        previewTimer?.invalidate()
        previewTimer = nil
        syncSuppression = 0
        lastSyncedOffset = -1
        editorScrolledWhileSettling = false
        splitPreview = preview
        guard let preview else { return }
        preview.scrollDelegate = self
        // The editor's scroller is the one indicator, as in the storyboard
        // window's split; the sync keeps the two aligned.
        preview.setSplitChrome(true)
        let clip = scrollView.contentView
        clip.postsBoundsChangedNotifications = true
        clipObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification, object: clip, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.editorDidScroll() }
        }
        preview.runWhenPreviewReady { [weak self] in self?.syncPreviewToEditor(force: true) }
    }

    private func editorDidScroll() {
        guard !isFollowingPreview, let preview = splitPreview, !preview.isUpdatingContent else { return }
        guard syncSuppression == 0 else {
            editorScrolledWhileSettling = true
            return
        }
        syncPreviewToEditor(force: false)
    }

    private func syncPreviewToEditor(force: Bool) {
        guard let preview = splitPreview else { return }
        let maxOffset = maxScrollOffset
        let offset = max(0, min(scrollView.contentView.bounds.origin.y, maxOffset))
        guard force || abs(offset - lastSyncedOffset) >= 0.5 else { return }
        lastSyncedOffset = offset
        syncSuppression += 1
        let pull = ShellSplitMath.endPull(offset: offset, maxOffset: maxOffset, viewport: scrollView.contentSize.height)
        preview.scrollToLine(previewLine(atDocumentY: offset), end: (previewLine(atDocumentY: maxOffset), pull))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self else { return }
            self.syncSuppression = max(0, self.syncSuppression - 1)
            guard self.syncSuppression == 0, self.editorScrolledWhileSettling else { return }
            self.editorScrolledWhileSettling = false
            // A page being patched holds its own place; the next scroll syncs.
            guard self.splitPreview?.isUpdatingContent != true else { return }
            self.syncPreviewToEditor(force: false)
        }
    }

    /// A full reload (a zoom, a font change, another note) brings the split
    /// preview back at the top; once the new page is ready it follows the
    /// editor again instead of waiting for the next editor scroll.
    func splitPreviewDidLoad(_ preview: MPreviewView) {
        guard preview === splitPreview else { return }
        preview.runWhenPreviewReady { [weak self, weak preview] in
            guard let self, let preview, preview === self.splitPreview else { return }
            self.syncPreviewToEditor(force: true)
        }
    }

    /// Re-renders the split preview after `delay`, unless an input method is
    /// still composing when it fires; its commit re-schedules.
    private func schedulePreviewUpdate() {
        guard splitPreview != nil else { return }
        previewTimer?.invalidate()
        // A change made by code, not a key, renders at once.
        let delay = textView.window?.currentEvent == nil ? 0 : previewDelay
        previewDelay = ShellSplitMath.typingDelay
        previewTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.textView.hasMarkedText() else { return }
                self.refreshSplitPreview()
            }
        }
    }

    private func refreshSplitPreview() {
        guard let preview = splitPreview, let note = textView.storageNote, note === EditTextView.note else { return }
        preview.updateContent(note: note)
    }

    // MARK: - NSTextViewDelegate

    func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange, replacementString: String?) -> Bool {
        previewDelay = ShellSplitMath.previewDelay(forReplacement: replacementString)
        return true
    }

    /// ViewController.textDidChange, without the pieces that belong to the
    /// storyboard window (its file-watcher pause).
    func textDidChange(_ notification: Notification) {
        guard let note = EditTextView.note else { return }
        // The buffer must belong to the note being saved (#543).
        guard textView.storageNote === note else {
            let mismatch = NSError(
                domain: "com.tw93.miaoyan.race",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "textStorage owner drift in shell textDidChange"])
            AppDelegate.trackError(mismatch, context: "ShellEditorController.textDidChange.ownerGuard")
            return
        }
        onWillSave?()
        textView.saveTextStorageContent(to: note)
        note.save(content: note.content)
        invalidateLineStarts()
        schedulePreviewUpdate()
        onContentChange?()
    }

    func undoManager(for view: NSTextView) -> UndoManager? {
        EditTextView.note?.undoManager
    }

    // MARK: - Clean typography

    /// ViewController.cleanTypography: CJK spacing and punctuation fixes over
    /// the whole buffer, written through the text view so one undo reverts it.
    func cleanTypography(in host: NSViewController) {
        guard let note = EditTextView.note, textView.storageNote === note else { return }
        // The storyboard window's rule: a read-only note is refused aloud.
        if let notice = note.readOnlyNotice {
            _ = Note.showFailure(notice)
            return
        }
        let content = textView.textStorage?.string ?? note.content.string
        let cleaned = TypographyCleaner.clean(content)
        guard cleaned != content else {
            host.toast(message: I18n.str("Typography is already clean"))
            return
        }
        let cursor = textView.selectedRange().location
        let top = scrollView.contentView.bounds.origin.y
        EditTextView.shouldForceRescan = true
        textView.breakUndoCoalescing()
        textView.insertText(cleaned, replacementRange: NSRange(location: 0, length: (textView.string as NSString).length))
        textView.saveTextStorageContent(to: note)
        note.save()
        formatContent = cleaned
        textView.setSelectedRange(NSRange(location: min(cursor, (cleaned as NSString).length), length: 0))
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: top))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        host.toast(message: I18n.str("Typography cleaned up"), style: .success)
        refreshSplitPreview()
        onContentChange?()
    }

    // MARK: - Format

    /// ViewController.formatText: Prettier on a background actor, applied
    /// only if the same note still owns the buffer when it returns. A second
    /// click while it runs cancels it.
    func format(in host: NSViewController) {
        if let running = formatTask {
            running.cancel()
            formatTask = nil
            formatRequestID &+= 1
            onFormattingChange?(false)
            host.toast(message: I18n.str("Formatting cancelled"))
            return
        }
        guard let note = EditTextView.note, textView.storageNote === note else { return }
        let content = textView.textStorage?.string ?? note.content.string
        let cursor = textView.selectedRange().location
        let top = scrollView.contentView.bounds.origin.y
        let noteURL = note.url
        formatRequestID &+= 1
        let requestID = formatRequestID

        formatTask = Task { [weak self, weak host] in
            guard let self else { return }
            defer {
                if self.formatRequestID == requestID {
                    self.formatTask = nil
                    self.onFormattingChange?(false)
                }
            }
            do {
                let output = try await self.formatWorker.format(content: content, cursor: cursor)
                guard !Task.isCancelled, self.formatRequestID == requestID, let note = EditTextView.note, note.url == noteURL,
                    self.textView.storageNote === note
                else { return }
                // Typing while Prettier ran: applying its output would drop
                // those keystrokes, so the edit wins and the format is cancelled.
                guard self.textView.string == content else {
                    host?.toast(message: I18n.str("Formatting cancelled"))
                    return
                }
                guard self.apply(output, original: content, note: note, top: top) else { return }
                host?.toast(message: I18n.str("Formatted"), style: .success)
            } catch is CancellationError {
            } catch {
                AppDelegate.trackError(error, context: "ShellEditorController.format")
                guard self.formatRequestID == requestID else { return }
                host?.toast(message: I18n.str("Formatting failed"), style: .failure)
            }
        }
        onFormattingChange?(true)
    }

    private func apply(_ output: MarkdownFormatOutput, original: String, note: Note, top: CGFloat) -> Bool {
        let restored = HtmlManager.restoreHTMLTags(in: output.formattedString, with: output.placeholders)
        var newContent = restored
        if original.components(separatedBy: .newlines).count > 1 && !restored.contains("\n") {
            newContent = original
        } else if original.last != "\n" && restored.last == "\n" {
            newContent = restored.removeLastNewLine()
        }

        // One undo step through the text view, as the storyboard window.
        guard textView.replaceWholeBuffer(with: newContent, note: note) else { return false }

        let cursor = HtmlManager.adjustCursorAfterRestore(
            originalOffset: output.cursorOffset, protected: output.protectedContent, restored: newContent)
        textView.setSelectedRange(NSRange(location: min(cursor, newContent.utf16.count), length: 0))
        note.save(attributed: textView.attributedString())
        formatContent = newContent
        invalidateLineStarts()
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: top))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        refreshSplitPreview()
        onContentChange?()
        return true
    }

    /// Called as Command-Z reaches the editor: when it undoes the last
    /// Format, put the cursor back where it was once the undo has run.
    func keepCursorThroughFormatUndo() {
        guard !formatContent.isEmpty, let note = EditTextView.note, textView.storageNote === note,
            note.content.string == formatContent
        else { return }
        formatContent = ""
        let cursor = textView.selectedRange().location
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let length = (self.textView.string as NSString).length
            self.textView.setSelectedRange(NSRange(location: min(cursor, length), length: 0))
        }
    }
}

@available(macOS 14, *)
extension ShellEditorController: MPreviewScrollDelegate {
    /// The split preview scrolled: bring the editor to the same source line.
    func previewDidScroll(line: CGFloat) {
        guard syncSuppression == 0, let preview = splitPreview, !preview.isUpdatingContent else { return }
        syncSuppression += 1
        defer {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.syncSuppression = max(0, self.syncSuppression - 1)
            }
        }
        let starts = lineStarts()
        let target = ShellSplitMath.bufferLine(forPreviewLine: line, frontmatterLines: frontmatterLines)
        guard let lineY = textView.documentY(ofSourceLine: target.line, fraction: target.fraction, lineStarts: starts) else { return }
        let y = max(0, min(lineY, maxScrollOffset))
        guard abs(y - scrollView.contentView.bounds.origin.y) > 0.5 else { return }
        isFollowingPreview = true
        scrollView.contentView.setBoundsOrigin(NSPoint(x: 0, y: y))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        isFollowingPreview = false
        lastSyncedOffset = y
    }
}

/// Recomputes the editor's side margins whenever the pane changes width, as
/// the storyboard layout does on every resize.
@available(macOS 14, *)
final class ShellEditorScrollView: NSScrollView {
    weak var editor: EditTextView?

    override func setFrameSize(_ newSize: NSSize) {
        let widthChanged = newSize.width != frame.width
        super.setFrameSize(newSize)
        if widthChanged {
            editor?.updateTextContainerInset()
        }
    }
}

@available(macOS 14, *)
struct ShellEditorView: NSViewRepresentable {
    let controller: ShellEditorController
    let note: Note

    func makeNSView(context: Context) -> NSView {
        // SwiftUI sizes the container here; the split pane's resizing mask
        // stays behind with that pane.
        controller.container.autoresizingMask = []
        controller.textView.isBesidePreview = false
        controller.show(note)
        return controller.container
    }

    func updateNSView(_ view: NSView, context: Context) {
        controller.update(note)
    }
}

/// Split mode's two panes: the editor and the preview side by side with a
/// divider that can be dragged, its position kept as a ratio in the same
/// preference the storyboard window's `EditorContentSplitView` uses.
@available(macOS 14, *)
struct ShellEditorSplit<Preview: View>: NSViewRepresentable {
    let controller: ShellEditorController
    let note: Note
    let preview: Preview

    @MainActor
    final class Coordinator: NSObject, NSSplitViewDelegate {
        var ratio = UserDefaultsManagement.editorContentSplitPosition

        func splitView(_ splitView: NSSplitView, resizeSubviewsWithOldSize oldSize: NSSize) {
            guard splitView.subviews.count == 2 else { return }
            let thickness = splitView.dividerThickness
            let total = max(splitView.bounds.width - thickness, 0)
            let left = ShellSplitMath.editorWidth(total: total, savedRatio: ratio)
            let height = splitView.bounds.height
            splitView.subviews[0].frame = NSRect(x: 0, y: 0, width: left, height: height)
            splitView.subviews[1].frame = NSRect(x: left + thickness, y: 0, width: max(total - left, 0), height: height)
            Self.fitEditor(in: splitView)
        }

        /// The editor container arrives from the edit-only view still sized to
        /// the whole detail column; left alone it ran under the preview, cut
        /// its lines off at the divider and took the preview's scroll events.
        static func fitEditor(in splitView: NSSplitView) {
            guard let pane = splitView.subviews.first else { return }
            for view in pane.subviews where view.frame != pane.bounds {
                view.frame = pane.bounds
            }
        }

        func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposed: CGFloat, ofSubviewAt index: Int) -> CGFloat {
            ShellSplitMath.minPaneWidth
        }

        func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposed: CGFloat, ofSubviewAt index: Int) -> CGFloat {
            splitView.bounds.width - ShellSplitMath.minPaneWidth
        }

        /// Only a divider drag carries a divider index; window resizes keep
        /// the ratio rather than saving whatever the clamp left.
        func splitViewDidResizeSubviews(_ notification: Notification) {
            if let splitView = notification.object as? NSSplitView { Self.fitEditor(in: splitView) }
            guard notification.userInfo?["NSSplitViewDividerIndex"] != nil,
                let splitView = notification.object as? NSSplitView, splitView.subviews.count == 2
            else { return }
            let total = max(splitView.bounds.width - splitView.dividerThickness, 1)
            ratio = Double(splitView.subviews[0].frame.width / total)
            UserDefaultsManagement.editorContentSplitPosition = ratio
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> ShellSplitView {
        let split = ShellSplitView()
        split.isVertical = true
        split.dividerStyle = .thin
        split.delegate = context.coordinator
        let editorPane = NSView()
        controller.moveContainer(into: editorPane)
        let previewPane = NSHostingView(rootView: preview)
        previewPane.sizingOptions = []
        split.addSubview(editorPane)
        split.addSubview(previewPane)
        controller.show(note)
        return split
    }

    func updateNSView(_ split: ShellSplitView, context: Context) {
        if let editorPane = split.subviews.first {
            controller.moveContainer(into: editorPane)
        }
        Coordinator.fitEditor(in: split)
        (split.subviews.last as? NSHostingView<Preview>)?.rootView = preview
        controller.update(note)
    }
}
