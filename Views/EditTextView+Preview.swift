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
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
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

    func candidateWikilinkTitles(for query: String) -> [String] {
        let currentTitle = storageNote?.title ?? EditTextView.note?.title
        let recent = storage.noteList
            .filter { !$0.isTrash() && !$0.project.isExternal }
            .sorted { $0.modifiedLocalAt > $1.modifiedLocalAt }
            .map(\.title)
        let indexed = AppEnvironment.current.wikilinkIndex.allIndexedTitles.sorted {
            $0.localizedStandardCompare($1) == .orderedAscending
        }
        return WikilinkEditing.rankCandidates(
            titles: recent + indexed,
            query: query,
            excluding: currentTitle,
            limit: 6)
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
            hideWikilinkCompletion(dismissedByUser: false)
            return
        }

        if dismissedWikilinkOpenOffset == active.openLocation {
            hideWikilinkCompletion(dismissedByUser: true)
            return
        }
        dismissedWikilinkOpenOffset = nil

        let items = candidateWikilinkTitles(for: active.query)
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
    private let panel: NSPanel
    private let containerView = PopupContainerView()
    private let stackView = NSStackView()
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
            contentRect: NSRect(x: 0, y: 0, width: 248, height: 40),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = .floating
        p.hidesOnDeactivate = true

        stackView.orientation = .vertical
        stackView.alignment = .width
        stackView.spacing = 2
        stackView.edgeInsets = NSEdgeInsets(top: 6, left: 6, bottom: 6, right: 6)
        stackView.translatesAutoresizingMaskIntoConstraints = false
        containerView.addSubview(stackView)
        NSLayoutConstraint.activate([
            stackView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            stackView.topAnchor.constraint(equalTo: containerView.topAnchor),
            stackView.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),
        ])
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
        rebuildRows()

        let rowHeight: CGFloat = 28
        let totalHeight = CGFloat(items.count) * rowHeight + CGFloat(max(0, items.count - 1)) * 2 + 12
        let width: CGFloat = 248
        let screenFrame = parentWindow.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var originX = min(max(screenFrame.minX + 8, rect.minX), screenFrame.maxX - width - 8)
        var originY = rect.minY - totalHeight - 6
        if originY < screenFrame.minY + 8 {
            originY = rect.maxY + 6
        }
        originX = originX.rounded()
        originY = originY.rounded()

        panel.setFrame(NSRect(x: originX, y: originY, width: width, height: totalHeight), display: true)
        containerView.refreshTheme()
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
    }

    private func rebuildRows() {
        rowViews.forEach {
            stackView.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        rowViews.removeAll(keepingCapacity: true)
        for (idx, title) in items.enumerated() {
            let row = PopupRowView(title: title, isSelected: idx == selectedIndex) { [weak self] in
                self?.onSelect(title)
            }
            rowViews.append(row)
            stackView.addArrangedSubview(row)
        }
    }

    private final class PopupContainerView: NSView {
        private let surface = NSView()

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            layer?.masksToBounds = false

            surface.wantsLayer = true
            surface.layer?.cornerRadius = Theme.Metrics.floatingCornerRadius
            if #available(macOS 13.0, *) {
                surface.layer?.cornerCurve = .continuous
            }
            surface.layer?.masksToBounds = true
            surface.translatesAutoresizingMaskIntoConstraints = false
            addSubview(surface, positioned: .below, relativeTo: nil)
            NSLayoutConstraint.activate([
                surface.leadingAnchor.constraint(equalTo: leadingAnchor),
                surface.trailingAnchor.constraint(equalTo: trailingAnchor),
                surface.topAnchor.constraint(equalTo: topAnchor),
                surface.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            refreshTheme()
        }

        func refreshTheme() {
            let appearance = effectiveAppearance
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            surface.layer?.backgroundColor = Theme.panelBackgroundColor.resolvedColor(for: appearance).cgColor
            surface.layer?.borderWidth = 0.5
            surface.layer?.borderColor = Theme.panelHairlineColor.resolvedColor(for: appearance).cgColor
            Theme.FloatingShadow.apply(to: layer, onDarkSurface: isDark)
        }
    }

    private final class PopupRowView: NSView {
        private let label = NSTextField(labelWithString: "")
        private let onClick: () -> Void
        private var tracking: NSTrackingArea?

        var isSelected: Bool {
            didSet { updateHighlight() }
        }

        init(title: String, isSelected: Bool, onClick: @escaping () -> Void) {
            self.isSelected = isSelected
            self.onClick = onClick
            super.init(frame: .zero)
            wantsLayer = true
            layer?.cornerRadius = 6
            if #available(macOS 13.0, *) {
                layer?.cornerCurve = .continuous
            }
            translatesAutoresizingMaskIntoConstraints = false
            heightAnchor.constraint(equalToConstant: 28).isActive = true

            label.stringValue = title
            label.font = NSFont.systemFont(ofSize: 13, weight: .regular)
            label.textColor = Theme.Ink.primary
            label.lineBreakMode = .byTruncatingMiddle
            label.translatesAutoresizingMaskIntoConstraints = false
            addSubview(label)
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
                label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
                label.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
            updateHighlight()
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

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
            updateHighlight()
        }

        override func mouseDown(with event: NSEvent) {
            onClick()
        }

        private func updateHighlight() {
            let appearance = effectiveAppearance
            label.textColor = Theme.Ink.primary.resolvedColor(for: appearance)
            layer?.backgroundColor =
                isSelected
                ? Theme.selectionBackgroundColor.resolvedColor(for: appearance).cgColor
                : NSColor.clear.cgColor
        }
    }
}

extension EditTextView {
    /// Toggles `- [ ]` / `- [x]` as a single undoable edit when the user single-clicks
    /// directly inside the drawn `[ ]` bracket box in the Markdown source editor.
    func toggleTaskCheckboxIfClicked(with event: NSEvent) -> Bool {
        guard event.clickCount == 1,
            !isPreviewModeActive,
            storageNote.map({ !$0.loadFailed }) == true,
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

    func scrollToSourceLine(_ bodyLine: Int, in note: Note) {
        guard bodyLine > 0, let storage = textStorage else { return }
        let docLine = Frontmatter.lineCount(of: storage.string) + max(0, bodyLine - 1)
        guard let lineRange = SourceLines.range(ofLine: docLine, in: storage.mutableString),
            NSMaxRange(lineRange) <= storage.length
        else { return }
        setSelectedRange(NSRange(location: lineRange.location, length: 0))
        scrollRangeToVisible(lineRange)
    }

    // MARK: - Typewriter & Focus Modes

    @MainActor
    static func refreshActiveWritingFocusModes() {
        if let vc = (NSApp.delegate as? AppDelegate)?.appContext.viewController {
            vc.editArea?.refreshWritingFocusModes(didEdit: UserDefaultsManagement.typewriterMode)
        }
        if #available(macOS 14, *),
            let shell = (NSApp.delegate as? AppDelegate)?.shellWindowController as? ShellWindowController
        {
            shell.model.editor.textView.refreshWritingFocusModes(didEdit: UserDefaultsManagement.typewriterMode)
        }
    }

    func refreshWritingFocusModes(didEdit: Bool) {
        applyFocusModeTemporaryAttributes()
        if didEdit, UserDefaultsManagement.typewriterMode {
            centerActiveLineForTypewriter()
        }
    }

    func applyFocusModeTemporaryAttributes() {
        guard let storage = textStorage, let manager = layoutManager else { return }
        let totalLength = storage.length
        guard totalLength > 0 else { return }
        let fullRange = NSRange(location: 0, length: totalLength)
        manager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: fullRange)

        guard UserDefaultsManagement.focusMode, !isPreviewModeActive, !hasMarkedText() else { return }
        let selection = selectedRange()
        let clampedLoc = min(selection.location, totalLength)
        let clampedLen = min(selection.length, totalLength - clampedLoc)
        let activeParagraph = (storage.string as NSString).paragraphRange(
            for: NSRange(location: clampedLoc, length: clampedLen))
        let dimmedColor = Theme.Ink.tertiary.withAlphaComponent(0.38)
        if activeParagraph.location > 0 {
            manager.addTemporaryAttribute(
                .foregroundColor,
                value: dimmedColor,
                forCharacterRange: NSRange(location: 0, length: activeParagraph.location)
            )
        }
        let afterStart = NSMaxRange(activeParagraph)
        if afterStart < totalLength {
            manager.addTemporaryAttribute(
                .foregroundColor,
                value: dimmedColor,
                forCharacterRange: NSRange(location: afterStart, length: totalLength - afterStart)
            )
        }
    }

    func centerActiveLineForTypewriter() {
        guard !isPreviewModeActive, !hasMarkedText(),
            let storage = textStorage,
            let manager = layoutManager,
            let container = textContainer,
            let scrollView = enclosingScrollView
        else { return }
        let clipView = scrollView.contentView
        let visibleHeight = clipView.bounds.height
        guard visibleHeight > 60 else { return }

        let caretLoc = min(selectedRange().location, storage.length)
        let glyphIndex: Int
        if storage.length == 0 {
            return
        } else if caretLoc < storage.length {
            glyphIndex = manager.glyphIndexForCharacter(at: caretLoc)
        } else {
            glyphIndex = max(0, manager.numberOfGlyphs - 1)
        }
        guard glyphIndex < manager.numberOfGlyphs else { return }
        let lineRect = manager.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: nil)
        let lineMidY = lineRect.midY + textContainerOrigin.y
        let docHeight = bounds.height
        let maxOffset = max(0, docHeight - visibleHeight)
        let targetY = min(max(0, (lineMidY - visibleHeight * 0.45).rounded()), maxOffset)
        if abs(clipView.bounds.origin.y - targetY) > 1 {
            clipView.scroll(to: NSPoint(x: clipView.bounds.origin.x, y: targetY))
            scrollView.reflectScrolledClipView(clipView)
        }
    }
}
