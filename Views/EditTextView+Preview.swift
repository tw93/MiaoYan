import AppKit
import MiaoYanCore

/// How the editor hands a note to its preview: in place, as an update to the
/// note on screen, or as a full load behind a fade.
extension EditTextView {
    /// Whether a fill updates the page on screen in place, keeping the
    /// reader's scroll, rather than loading it again. Preview mode does for
    /// the note it shows; split mode only for a change from outside, since
    /// its own typing reaches the page through `didChangeText`. A page built
    /// before a setting changed (font, width, text position) loads again, so
    /// the caller counts it as not showing the note.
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
                let animateReveal = options.animatePreview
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
                            if animateReveal {
                                NSAnimationContext.runAnimationGroup({ context in
                                    context.duration = Theme.Motion.previewFade
                                    context.timingFunction = Theme.Motion.curve
                                    previewView.animator().alphaValue = 1.0
                                })
                            } else {
                                previewView.alphaValue = 1.0
                            }
                        }
                    }
                }
            }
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
        guard isPointingAtTaskCheckbox(properPoint, index: index, manager: manager, container: container),
            let toggle = TaskMarker.toggleEdit(at: index, in: storage.mutableString)
        else { return false }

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

    /// A page covers the editor, which then holds the text as it was when the
    /// page came up.
    var isCoveredByPage: Bool { isPreviewModeActive || isPresentationModeActive || isMagicPPTModeActive }

    /// Toggles the task box holding `range` as one undo step, the caret and
    /// the scroll position left where they are.
    func toggleTask(at range: NSRange) -> Bool {
        guard let storage = textStorage else { return false }
        let replacement = HandlerCheckbox.toggled(storage.mutableString.substring(with: range))
        let selection = selectedRanges
        // A read-only text view refuses the change, and a covered one is.
        let wasEditable = isEditable
        isEditable = true
        isTickedFromPage = true
        defer {
            isEditable = wasEditable
            isTickedFromPage = false
        }
        breakUndoCoalescing()
        guard shouldChangeText(in: range, replacementString: replacement) else { return false }
        storage.replaceCharacters(in: range, with: replacement)
        didChangeText()
        breakUndoCoalescing()
        // One character for another, so every position still holds.
        selectedRanges = selection
        return true
    }

    func isPointingAtTaskCheckbox(_ properPoint: NSPoint, index: Int, manager: NSLayoutManager, container: NSTextContainer) -> Bool {
        guard !isPreviewModeActive, let storage = textStorage else { return false }
        let key = TaskBoxHover(edits: EditTextView.textEdits, storage: ObjectIdentifier(storage), length: storage.length, index: index)
        if taskBoxHover != key {
            taskBoxHoverToggle = TaskMarker.toggleEdit(at: index, in: storage.mutableString)
            taskBoxHover = key
        }
        guard let toggle = taskBoxHoverToggle else { return false }
        let glyphRange = manager.glyphRange(forCharacterRange: toggle.boxRange, actualCharacterRange: nil)
        let boxRect = manager.boundingRect(forGlyphRange: glyphRange, in: container).insetBy(dx: -3, dy: -2)
        return !boxRect.isEmpty && boxRect.contains(properPoint)
    }

    /// Runs `block` once this editor or its standalone preview holds `note`,
    /// looking every 50ms for a second, so a jump lands in the note it was
    /// meant for rather than in the one still shown.
    func whenHolding(_ note: Note, attempt: Int = 0, _ block: @escaping @MainActor () -> Void) {
        if storageNote === note || (isPreviewModeActive && EditTextView.note === note) {
            block()
            return
        }
        guard attempt < 20 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            self?.whenHolding(note, attempt: attempt + 1, block)
        }
    }

    func syncPreviewOwnedBuffer(for note: Note, previewOnly: Bool) {
        // The page now covers the editor, a presentation included.
        hideWikilinkCompletion(dismissedByUser: false)
        guard !previewOnly, storageNote === note else { return }
        if note.isMarkdown(), let copy = note.content.mutableCopy() as? NSMutableAttributedString {
            publishStorage(copy, owner: note)
        } else {
            publishStorage(note.content, owner: note)
        }
    }

    /// Settings chose another appearance. A page that can switch in place
    /// stays, so the reader keeps their place; slides or a page still loading
    /// need a new one.
    func applyChosenAppearance() {
        let keepsPage = EditTextView.note.map { viewDelegate?.canSwitchPreviewInPlace(for: $0) == true } ?? false
        applySystemAppearance(force: true)
        if !keepsPage { recreatePreviewView() }
    }

    public func recreatePreviewView() {
        guard let viewController = getViewController() else { return }
        if let existingView = markdownView {
            existingView.removeFromSuperview()
            markdownView = nil
        }
        if isPreviewModeActive || isMagicPPTModeActive || isPresentationModeActive,
            let currentNote = EditTextView.note
        {
            let frame = viewController.previewScrollView?.bounds ?? viewController.editAreaScroll.bounds
            markdownView = MPreviewView(frame: frame, note: currentNote, closure: {})
            viewController.preparePreviewContainer(hidden: false)
        }
    }

    /// Moves the caret to the first match of a list search and shows it;
    /// false when the body holds no match (a title-only hit). The caret goes
    /// too, or typing landed at the old caret off screen and the view jumped
    /// back there.
    @discardableResult
    func scrollToFirstSearchMatchIfNeeded(search: String) -> Bool {
        let trimmed = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
            let storage = textStorage,
            let matchRange = NoteMetadataIndex.firstMatchRange(for: trimmed, in: storage.string),
            NSMaxRange(matchRange) <= storage.length
        else { return false }
        setSelectedRange(NSRange(location: matchRange.location, length: 0))
        scrollRangeToVisible(matchRange)
        if window?.isVisible == true {
            showFindIndicator(for: matchRange)
        }
        return true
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
        if isPreviewModeActive, EditTextView.note === note {
            return markdownView?.currentPreviewLine ?? 0
        }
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

extension EditTextView {
    /// The task box `taskBoxHover` last read, for one text as edited so far.
    struct TaskBoxHover: Equatable {
        let edits: Int
        let storage: ObjectIdentifier
        let length: Int
        let index: Int
    }
}
