import AppKit
import MiaoYanCore

/// How the editor hands a note to its preview: in place, as an update to the
/// note on screen, or as a full load behind a fade.
extension EditTextView {
    /// Whether a fill updates the page on screen in place, keeping the
    /// reader's scroll, rather than loading it again. Preview mode does for
    /// the note it shows; split mode only for a change from outside, since
    /// its own typing reaches the page through `didChangeText`.
    static func patchesPreviewInPlace(preview: Bool, split: Bool, presentation: Bool, options: FillOptions, showsSameNote: Bool) -> Bool {
        guard !presentation, !options.force, showsSameNote else { return false }
        return split ? options.keepPlace : preview
    }

    func renderPreviewContent(
        note: Note,
        previewView: MPreviewView,
        options: FillOptions,
        allowTransition: Bool,
        useIncremental: Bool,
        inPlace: Bool = false
    ) {
        if inPlace {
            previewView.alphaValue = 1.0
            previewView.showNoteInPlace(note)
            return
        }
        // Smooth transition: fade out -> load -> fade in (skip when animation is disabled)
        let needsTransition = allowTransition && !previewView.isHidden && previewView.alphaValue > 0
        if needsTransition {
            // The load waits for the fade-out. A fill that lands in those
            // 80ms loads its note at once; loading this one afterwards would
            // put the previous note back, and split mode then showed one note
            // in the editor beside another in the preview.
            let epoch = fillEpoch
            NSAnimationContext.runAnimationGroup(
                { context in
                    context.duration = Theme.Motion.previewFade
                    context.timingFunction = Theme.Motion.curve
                    previewView.animator().alphaValue = 0
                },
                completionHandler: { [weak self] in
                    Task { @MainActor in
                        guard let self, self.fillEpoch == epoch else { return }
                        previewView.load(note: note, force: options.force)
                        NSAnimationContext.runAnimationGroup({ context in
                            context.duration = Theme.Motion.feedback
                            context.timingFunction = Theme.Motion.curve
                            previewView.animator().alphaValue = 1.0
                        })
                    }
                })
        } else {
            if useIncremental, previewView.hasLoadedTemplate {
                // The note on screen changed underneath the reader, most often
                // because another app (an agent, a sync) wrote the file. Keep
                // the reading position; this used to jump back to the top.
                previewView.updateContent(note: note, preserveScroll: true)
                previewView.isHidden = false
                previewView.alphaValue = 1.0
            } else {
                let shouldGateReveal =
                    !MPreviewView.hasCompletedInitialLoad
                    || previewView.displayedNote !== note
                    || previewView.isHidden
                if shouldGateReveal {
                    previewView.alphaValue = 0
                } else {
                    // Fast reveal: show immediately to provide instant visual feedback
                    previewView.isHidden = false
                    previewView.alphaValue = 1.0
                }
                previewView.load(note: note, force: options.force) {
                    if shouldGateReveal {
                        DispatchQueue.main.asyncAfter(deadline: .now()) { [weak self] in
                            guard let self = self else { return }
                            let shouldShowPreview =
                                self.isPreviewModeActive
                                || self.isPresentationModeActive
                                || self.isMagicPPTModeActive
                                || self.isSplitModeActive
                            guard shouldShowPreview else { return }
                            previewView.isHidden = false
                            NSAnimationContext.runAnimationGroup({ context in
                                context.duration = Theme.Motion.previewFade
                                context.timingFunction = Theme.Motion.curve
                                previewView.animator().alphaValue = 1.0
                            })
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Wikilink (`[[`) Live Autocomplete

extension EditTextView {
    var isWikilinkCompletionVisible: Bool {
        wikilinkPopup?.isVisible == true
    }

    func handleWikilinkCompletionKeyDown(_ event: NSEvent) -> Bool {
        guard isWikilinkCompletionVisible, !hasMarkedText() else { return false }
        // Arrow keys on macOS hardware carry .numericPad and .function in
        // .deviceIndependentFlagsMask; only reject user modifier keys.
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard flags.isEmpty else { return false }
        switch Int(event.keyCode) {
        case 125:  // kVK_DownArrow
            wikilinkPopup?.moveSelection(1)
            return true
        case 126:  // kVK_UpArrow
            wikilinkPopup?.moveSelection(-1)
            return true
        case 36, 48:  // kVK_Return, kVK_Tab
            return acceptWikilinkCompletion()
        case 53:  // kVK_Escape
            shouldIgnoreEscapeNavigation = true
            hideWikilinkCompletion(dismissedByUser: true)
            return true
        default:
            return false
        }
    }

    func candidateWikilinkTitles(for query: String, openOffset: Int? = nil) -> [String] {
        let currentTitle = storageNote?.title ?? EditTextView.note?.title
        let allTitles: [String]
        if let openOffset, cachedWikilinkOpenOffset == openOffset, !cachedWikilinkBaseTitles.isEmpty {
            allTitles = cachedWikilinkBaseTitles
        } else {
            let recent = storage.noteList
                .filter { !$0.isTrash() && !$0.project.isExternal }
                .sorted { $0.modifiedLocalAt > $1.modifiedLocalAt }
                .map(\.title)
            let indexed = AppEnvironment.current.wikilinkIndex.allIndexedTitles.sorted {
                $0.localizedStandardCompare($1) == .orderedAscending
            }
            allTitles = recent + indexed
            if let openOffset {
                cachedWikilinkOpenOffset = openOffset
                cachedWikilinkBaseTitles = allTitles
            }
        }
        return WikilinkEditing.rankCandidates(
            titles: allTitles,
            query: query,
            excluding: currentTitle,
            limit: 24)
    }

    func refreshWikilinkCompletion() {
        guard isEditable, !isPreviewModeActive, !hasMarkedText(),
            let hostWindow = window, hostWindow.isVisible
        else {
            hideWikilinkCompletion(dismissedByUser: false)
            return
        }

        let caret = selectedRange().location
        guard selectedRange().length == 0,
            let active = WikilinkEditing.activeQuery(in: string as NSString, caret: caret)
        else {
            dismissedWikilinkOpenOffset = nil
            cachedWikilinkOpenOffset = nil
            cachedWikilinkBaseTitles = []
            hideWikilinkCompletion(dismissedByUser: false)
            return
        }

        if dismissedWikilinkOpenOffset == active.openLocation {
            hideWikilinkCompletion(dismissedByUser: true)
            return
        }
        dismissedWikilinkOpenOffset = nil

        let items = candidateWikilinkTitles(for: active.query, openOffset: active.openLocation)
        guard !items.isEmpty else {
            hideWikilinkCompletion(dismissedByUser: false)
            return
        }

        var actual = NSRange(location: 0, length: 0)
        let caretScreenRect = firstRect(
            forCharacterRange: NSRange(location: min(caret, (string as NSString).length), length: 0),
            actualRange: &actual)
        let popup =
            wikilinkPopup
            ?? WikilinkCompletionPopup { [weak self] chosen in
                _ = self?.acceptWikilinkCompletion(chosenTitle: chosen)
            }
        wikilinkPopup = popup
        popup.show(items: items, nearScreenRect: caretScreenRect, parentWindow: hostWindow)
    }

    func hideWikilinkCompletion(dismissedByUser: Bool) {
        if dismissedByUser,
            let active = WikilinkEditing.activeQuery(in: string as NSString, caret: selectedRange().location)
        {
            dismissedWikilinkOpenOffset = active.openLocation
        } else if !dismissedByUser {
            dismissedWikilinkOpenOffset = nil
        }
        wikilinkPopup?.hide()
    }

    @discardableResult
    func acceptWikilinkCompletion(chosenTitle: String? = nil) -> Bool {
        guard let targetTitle = chosenTitle ?? wikilinkPopup?.selectedTitle,
            let active = WikilinkEditing.activeQuery(in: string as NSString, caret: selectedRange().location)
        else {
            hideWikilinkCompletion(dismissedByUser: false)
            return false
        }
        hideWikilinkCompletion(dismissedByUser: false)
        let edit = WikilinkEditing.completionEdit(for: targetTitle, query: active)
        breakUndoCoalescing()
        insertText(edit.replacement, replacementRange: edit.range)
        setSelectedRange(edit.selection)
        fillHighlightLinks(range: paragraphsAroundCaret())
        saveCursorPosition()
        return true
    }
}

@MainActor
final class WikilinkCompletionPopup {
    private static let panelWidth: CGFloat = 280
    private static let rowHeight: CGFloat = 28
    private static let rowSpacing: CGFloat = 2
    private static let innerPadding: CGFloat = 5
    private static let maxVisibleRows = 7

    private let panel: NSPanel
    private let containerView = PopupContainerView()
    private let scrollView = NSScrollView()
    private let documentView = PopupDocumentView()
    private var rowViews: [PopupRowView] = []
    private var items: [String] = []
    private var selectedIndex = 0
    private let onSelect: (String) -> Void

    var isVisible: Bool { panel.isVisible && !items.isEmpty }
    var selectedTitle: String? {
        items.indices.contains(selectedIndex) ? items[selectedIndex] : nil
    }

    init(onSelect: @escaping (String) -> Void) {
        self.onSelect = onSelect
        let p = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: Self.panelWidth, height: 40),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.ignoresMouseEvents = false
        p.level = .floating
        p.hidesOnDeactivate = true

        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.documentView = documentView
        containerView.addSubview(scrollView)

        p.contentView = containerView
        self.panel = p
    }

    func show(items: [String], nearScreenRect rect: NSRect, parentWindow: NSWindow) {
        let previousSelection = selectedTitle
        self.items = items
        if let prev = previousSelection, let idx = items.firstIndex(of: prev) {
            selectedIndex = idx
        } else {
            selectedIndex = 0
        }

        panel.appearance = parentWindow.effectiveAppearance
        let width = Self.panelWidth
        let contentHeight =
            CGFloat(items.count) * Self.rowHeight
            + CGFloat(max(0, items.count - 1)) * Self.rowSpacing
            + Self.innerPadding * 2
        let visibleCount = min(items.count, Self.maxVisibleRows)
        let visibleHeight =
            CGFloat(visibleCount) * Self.rowHeight
            + CGFloat(max(0, visibleCount - 1)) * Self.rowSpacing
            + Self.innerPadding * 2 + 2

        let screenFrame =
            parentWindow.screen?.visibleFrame
            ?? NSScreen.main?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var originX = min(max(screenFrame.minX + 8, rect.minX), screenFrame.maxX - width - 8)
        var originY = rect.minY - visibleHeight - 6
        if originY < screenFrame.minY + 8 {
            originY = rect.maxY + 6
        }
        originX = originX.rounded()
        originY = originY.rounded()

        containerView.frame = NSRect(x: 0, y: 0, width: width, height: visibleHeight)
        scrollView.frame = NSRect(x: 1, y: 1, width: width - 2, height: visibleHeight - 2)
        documentView.frame = NSRect(x: 0, y: 0, width: width - 2, height: contentHeight)
        rebuildRows(rowWidth: width - 2 - Self.innerPadding * 2)

        panel.setFrame(NSRect(x: originX, y: originY, width: width, height: visibleHeight), display: true)
        panel.invalidateShadow()
        containerView.needsDisplay = true
        scrollSelectedRowToVisible()
        if panel.parent !== parentWindow {
            parentWindow.addChildWindow(panel, ordered: .above)
        }
        panel.orderFront(nil)
    }

    func hide() {
        items = []
        if let parent = panel.parent {
            parent.removeChildWindow(panel)
        }
        panel.orderOut(nil)
    }

    func moveSelection(_ delta: Int) {
        guard !items.isEmpty else { return }
        selectedIndex = (selectedIndex + delta + items.count) % items.count
        for (idx, row) in rowViews.enumerated() {
            row.isSelected = idx == selectedIndex
        }
        scrollSelectedRowToVisible()
    }

    private func scrollSelectedRowToVisible() {
        guard rowViews.indices.contains(selectedIndex) else { return }
        let target = rowViews[selectedIndex].frame.insetBy(dx: 0, dy: -Self.innerPadding)
        documentView.scrollToVisible(target)
    }

    private func rebuildRows(rowWidth: CGFloat) {
        rowViews.forEach { $0.removeFromSuperview() }
        rowViews.removeAll(keepingCapacity: true)
        for (idx, title) in items.enumerated() {
            let y = Self.innerPadding + CGFloat(idx) * (Self.rowHeight + Self.rowSpacing)
            let row = PopupRowView(
                frame: NSRect(x: Self.innerPadding, y: y, width: rowWidth, height: Self.rowHeight),
                title: title,
                isSelected: idx == selectedIndex,
                onHover: { [weak self] in
                    guard let self, self.items.indices.contains(idx), self.selectedIndex != idx else { return }
                    self.selectedIndex = idx
                    for (i, r) in self.rowViews.enumerated() { r.isSelected = i == idx }
                },
                onClick: { [weak self] in
                    self?.onSelect(title)
                }
            )
            rowViews.append(row)
            documentView.addSubview(row)
        }
    }

    private final class PopupDocumentView: NSView {
        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    /// Paints solid backing-store pixels in `draw(_:)` so macOS WindowServer
    /// never clicks through the non-activating panel into the editor underneath.
    private final class PopupContainerView: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            needsDisplay = true
        }

        override func draw(_ dirtyRect: NSRect) {
            let radius = Theme.Metrics.floatingCornerRadius
            let appearance = effectiveAppearance
            let fill = Theme.panelBackgroundColor.resolvedColor(for: appearance)
            let stroke = Theme.panelHairlineColor.resolvedColor(for: appearance)
            let bgPath = NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius)
            fill.setFill()
            bgPath.fill()
            let strokePath = NSBezierPath(
                roundedRect: bounds.insetBy(dx: 0.25, dy: 0.25),
                xRadius: max(0, radius - 0.25),
                yRadius: max(0, radius - 0.25))
            strokePath.lineWidth = 0.5
            stroke.setStroke()
            strokePath.stroke()
        }
    }

    private final class PopupRowView: NSView {
        private let label = NSTextField(labelWithString: "")
        private let onHover: () -> Void
        private let onClick: () -> Void
        private var tracking: NSTrackingArea?

        var isSelected: Bool {
            didSet {
                if isSelected != oldValue { needsDisplay = true }
            }
        }

        init(
            frame: NSRect,
            title: String,
            isSelected: Bool,
            onHover: @escaping () -> Void,
            onClick: @escaping () -> Void
        ) {
            self.isSelected = isSelected
            self.onHover = onHover
            self.onClick = onClick
            super.init(frame: frame)

            label.stringValue = title
            label.alignment = .left
            label.font = NSFont.systemFont(ofSize: 13, weight: .regular)
            label.textColor = Theme.Ink.primary
            label.lineBreakMode = .byTruncatingTail
            label.translatesAutoresizingMaskIntoConstraints = false
            addSubview(label)
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
                label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
                label.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func hitTest(_ point: NSPoint) -> NSView? {
            let local = superview.map { convert(point, from: $0) } ?? point
            return bounds.contains(local) ? self : nil
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let tracking { removeTrackingArea(tracking) }
            let area = NSTrackingArea(
                rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
            addTrackingArea(area)
            tracking = area
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            label.textColor = Theme.Ink.primary.resolvedColor(for: effectiveAppearance)
            needsDisplay = true
        }

        override func mouseEntered(with event: NSEvent) {
            onHover()
        }

        override func mouseDown(with event: NSEvent) {
            onClick()
        }

        override func draw(_ dirtyRect: NSRect) {
            let appearance = effectiveAppearance
            label.textColor = Theme.Ink.primary.resolvedColor(for: appearance)
            guard isSelected else { return }
            let path = NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6)
            Theme.selectionBackgroundColor.resolvedColor(for: appearance).setFill()
            path.fill()
        }
    }
}

extension EditTextView {
    /// Toggles `- [ ]` / `- [x]` as a single undoable edit when the user single-clicks
    /// directly inside the drawn `[ ]` bracket box in the Markdown source editor.
    func toggleTaskCheckboxIfClicked(with event: NSEvent) -> Bool {
        guard event.clickCount == 1,
            !isPreviewModeActive,
            let note = storageNote,
            note === EditTextView.note,
            !note.loadFailed,
            !note.isTrash(),
            markedRange().length == 0,
            event.modifierFlags.isDisjoint(with: [.shift, .command, .option, .control]),
            let storage = textStorage,
            let container = textContainer,
            let manager = layoutManager
        else { return false }

        let point = convert(event.locationInWindow, from: nil)
        let origin = textContainerOrigin
        let properPoint = NSPoint(x: point.x - origin.x, y: point.y - origin.y)
        let index = manager.characterIndex(
            for: properPoint, in: container, fractionOfDistanceBetweenInsertionPoints: nil)
        guard let toggle = TaskMarker.toggleEdit(at: index, in: storage.mutableString) else {
            return false
        }
        let glyphRange = manager.glyphRange(forCharacterRange: toggle.boxRange, actualCharacterRange: nil)
        let boxRect = manager.boundingRect(forGlyphRange: glyphRange, in: container).insetBy(dx: -3, dy: -2)
        guard !boxRect.isEmpty, boxRect.contains(properPoint) else { return false }

        isEditable = true
        let previousSelection = selectedRange()
        breakUndoCoalescing()
        guard shouldChangeText(in: toggle.stateRange, replacementString: toggle.replacement) else {
            return false
        }
        storage.replaceCharacters(in: toggle.stateRange, with: toggle.replacement)
        didChangeText()
        breakUndoCoalescing()
        let restoredLocation = min(previousSelection.location, storage.length)
        setSelectedRange(NSRange(location: restoredLocation, length: 0))
        saveCursorPosition()
        return true
    }

    func isPointingAtTaskCheckbox(_ properPoint: NSPoint, index: Int, manager: NSLayoutManager, container: NSTextContainer) -> Bool {
        guard !isPreviewModeActive,
            let storage = textStorage,
            let toggle = TaskMarker.toggleEdit(at: index, in: storage.mutableString)
        else { return false }
        let glyphRange = manager.glyphRange(forCharacterRange: toggle.boxRange, actualCharacterRange: nil)
        let boxRect = manager.boundingRect(forGlyphRange: glyphRange, in: container).insetBy(dx: -3, dy: -2)
        return !boxRect.isEmpty && boxRect.contains(properPoint)
    }

    func scrollToFirstSearchMatchIfNeeded(search: String) {
        let trimmed = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
            let storage = textStorage,
            let matchRange = NoteMetadataIndex.firstMatchRange(for: trimmed, in: storage.string),
            NSMaxRange(matchRange) <= storage.length
        else { return }
        scrollRangeToVisible(matchRange)
        if window?.isVisible == true {
            showFindIndicator(for: matchRange)
        }
    }

    func scrollToMarkdownHeading(_ heading: String, in note: Note) {
        let trimmed = heading.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if isPreviewModeActive, let preview = markdownView {
            let markdown = note.content.string
            let bodyLine =
                NoteMetadataIndex.headingMatchBodyLine(for: trimmed, in: markdown)
                ?? NoteMetadataIndex.firstMatchBodyLine(for: trimmed, in: markdown)
            if let bodyLine, bodyLine > 0 {
                preview.runWhenShowing(note) { [weak preview] in
                    preview?.scrollToLine(CGFloat(bodyLine))
                }
            }
            return
        }
        guard let storage = textStorage else { return }
        let matchRange =
            NoteMetadataIndex.headingMatchRange(for: trimmed, in: storage.string)
            ?? NoteMetadataIndex.firstMatchRange(for: trimmed, in: storage.string)
        guard let matchRange, NSMaxRange(matchRange) <= storage.length else { return }
        setSelectedRange(NSRange(location: matchRange.location, length: 0))
        scrollRangeToVisible(matchRange)
        if window?.isVisible == true {
            showFindIndicator(for: matchRange)
        }
    }

    func scrollToSourceLine(_ bodyLine: Int, in note: Note) {
        guard bodyLine > 0 else { return }
        if isPreviewModeActive, let preview = markdownView {
            preview.runWhenShowing(note) { [weak preview] in
                preview?.scrollToLine(CGFloat(bodyLine))
            }
            return
        }
        guard let storage = textStorage else { return }
        let docLine = Frontmatter.lineCount(of: storage.string) + max(0, bodyLine - 1)
        guard let lineRange = SourceLines.range(ofLine: docLine, in: storage.mutableString),
            NSMaxRange(lineRange) <= storage.length
        else { return }
        setSelectedRange(NSRange(location: lineRange.location, length: 0))
        scrollRangeToVisible(lineRange)
    }

    func currentBodyLine(in note: Note) -> Int {
        guard let storage = textStorage, storageNote === note, storage.length > 0 else { return 0 }
        let offset: Int
        if let scrollView = enclosingScrollView,
            let container = textContainer,
            let manager = layoutManager
        {
            let visible = scrollView.documentVisibleRect
            let origin = textContainerOrigin
            let topPoint = NSPoint(x: max(0, visible.minX - origin.x), y: max(0, visible.minY - origin.y))
            let glyphIndex = manager.glyphIndex(for: topPoint, in: container)
            offset = min(manager.characterIndexForGlyph(at: glyphIndex), storage.length)
        } else {
            offset = min(selectedRange().location, storage.length)
        }
        let docLine = SourceLines.line(atOffset: offset, in: storage.mutableString)
        return max(1, docLine + 1 - Frontmatter.lineCount(of: storage.string))
    }
}
