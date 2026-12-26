import Cocoa
import Foundation
import MiaoYanCore
import Prettier
import PrettierMarkdown

struct MarkdownFormatOutput: Sendable {
    let placeholders: [String: String]
    let formattedString: String
    let cursorOffset: Int
}

actor MarkdownFormatWorker {
    private var formatter: PrettierFormatter?

    private func getFormatter() -> PrettierFormatter {
        if let formatter {
            return formatter
        }

        let formatter = PrettierFormatter(plugins: [MarkdownPlugin()], parser: MarkdownParser())
        formatter.htmlWhitespaceSensitivity = HTMLWhitespaceSensitivityStrategy.ignore
        formatter.proseWrap = ProseWrapStrategy.preserve
        formatter.prepare()
        self.formatter = formatter
        return formatter
    }

    func format(content: String, cursor: Int) throws -> MarkdownFormatOutput {
        if Task.isCancelled {
            throw CancellationError()
        }

        let (protectedContent, placeholders) = HtmlManager.protectHTMLTags(in: content)
        let adjustedCursor = HtmlManager.cursorInProtected(cursor, protected: protectedContent, placeholders: placeholders)
        let result = getFormatter().format(protectedContent, withCursorAtLocation: adjustedCursor)

        if Task.isCancelled {
            throw CancellationError()
        }

        switch result {
        case .success(let formatResult):
            return MarkdownFormatOutput(
                placeholders: placeholders,
                formattedString: formatResult.formattedString,
                cursorOffset: formatResult.cursorOffset
            )
        case .failure(let error):
            throw error
        }
    }
}

// MARK: - Editor Management
extension ViewController {
    // MARK: - Timing Constants

    private enum EditorTiming {
        // Toast nudges and the small "press ESC" prompt after entering
        // Presentation / Magic PPT. Not on a layout-critical path; keep
        // the fixed delay so the toast appears slightly after the mode
        // visually settles rather than overlapping it.
        static let presentationLayoutDelay: TimeInterval = 0.15
        // Split-view scroll sync coalesce window. WebKit fires its scroll
        // events on a ~60fps cadence; this delay clears the pending sync
        // request after JS rendering is likely complete.
        static let splitScrollSyncDelay: TimeInterval = 0.05
    }

    // MARK: - WebView Helper

    /// Hide WebView - centralized method to avoid duplication
    private func hideWebView() {
        editArea.markdownView?.pauseAllMedia()
        editArea.markdownView?.isHidden = true
        editArea.markdownView?.alphaValue = 1.0
    }

    /// Restore editor scroll view alpha if it was hidden during startup
    private func revealEditorIfNeeded() {
        if editAreaScroll.alphaValue < 1 {
            editAreaScroll.alphaValue = 1
        }
    }

    // MARK: - Preview Management

    func enablePreview() {
        // Debounce rapid repeated calls (within 0.15 seconds)
        let now = Date().timeIntervalSince1970
        let timeSinceLastCall = now - lastEnablePreviewTime
        if timeSinceLastCall < 0.15 && sessionPreviewMode {
            return
        }
        lastEnablePreviewTime = now

        let editorScrollRatio = getScrollTop()
        let editorVisibleLine = editorTopLine()

        if !sessionPreviewMode {
            savedEditorSelection = editArea.selectedRange()
            savedEditorScrollRatio = editorScrollRatio
            savedEditorTopPlace = editorTopPlace()
            savedEditorNoteURL = EditTextView.note?.url
        }

        if !sessionMagicPPTMode {
            sessionPreviewMode = true
        }

        // Defensive: a stale `miaoyan-split-mode` body class would leave the
        // standalone preview without any visible scrollbar. togglePreview
        // already clears sessionSplitMode, but the underlying WKWebView
        // class is not toggled by that flag flip alone.
        editArea.markdownView?.setSplitChrome(false)

        isFocusedTitle = titleLabel.hasFocus()
        cancelTextSearch()

        // Hide editor scrollbars before collapsing the editor pane so AppKit
        // never tiles a scroller at 0 width during the split transition.
        editAreaScroll.hasVerticalScroller = false
        editAreaScroll.hasHorizontalScroller = false

        // Critical: unhide the preview pane *before* setDisplayMode so
        // NSSplitView includes it in adjustSubviews. Coming from split via
        // disableSplitViewMode the previewScroll is isHidden=true, and an
        // NSSplitView skips hidden subviews when sizing. The result was a
        // 0-width preview pane (visible white) until the next layout pass.
        previewScrollView?.isHidden = false

        // Use animated: false to ensure immediate layout update
        editorContentSplitView?.setDisplayMode(.previewOnly, animated: false)

        // Avoid flashing a stale or preloaded empty page at alpha 1.0 during
        // the tick before refillEditArea() starts loading the target note.
        let targetNote = notesTableView.getSelectedNote() ?? EditTextView.note
        let previewMatchesTarget =
            targetNote != nil
            && editArea.markdownView?.displayedNote === targetNote
            && editArea.markdownView?.hasLoadedTemplate == true
            && editArea.markdownView?.pageStyleIsCurrent != false
        if targetNote != nil, !previewMatchesTarget {
            editArea.markdownView?.alphaValue = 0
        }

        preparePreviewContainer(hidden: false)

        // Sync the toolbar tint immediately so the preview button highlights
        // in the same frame the mode change is committed. refillEditArea
        // also schedules this asynchronously, but that lands a runloop tick
        // later and looked unresponsive on the Cmd+3 path.
        updateToolbarButtonTints()

        ensureNoteSelection(preferLastSelected: true, preserveScrollPosition: true)

        refillEditArea()

        if notesTableView.selectedRow == -1 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
                guard let self else { return }
                self.ensureNoteSelection(preferLastSelected: true, preserveScrollPosition: true)
                if self.notesTableView.selectedRow >= 0 {
                    self.refillEditArea(force: true)
                }
            }
        }

        titleLabel.isEditable = false
        // Disable editor's find bar to prevent Cmd+F from being intercepted by NSTextView
        editArea.usesFindBar = false

        // Restore editor scroll alpha if it was hidden during startup
        revealEditorIfNeeded()

        // Hook focus / scroll restore into the preview's actual didFinish
        // signal so they land in the same frame the DOM becomes interactive.
        // The previous fixed asyncAfter(0.1) / asyncAfter(0.3) timers either
        // fired before the webview was ready (bad scroll) or after it was
        // long-since ready (visible delay).
        editArea.markdownView?.runWhenPreviewReady { [weak self] in
            guard let self else { return }
            self.editArea.window?.makeFirstResponder(self.editArea.markdownView)
        }
        if UserDefaultsManagement.previewLocation == "Editing", !sessionIsExporting, let note = EditTextView.note {
            editArea.markdownView?.runWhenShowing(note) { [weak self] in
                self?.editArea.markdownView?.scrollToLine(editorVisibleLine, fallbackRatio: editorScrollRatio)
            }
        }
    }

    private func enableSplitViewMode() {
        guard let contentSplitView = editorContentSplitView,
            previewScrollView != nil
        else {
            return
        }
        // UX: Ensure a note is selected when entering split mode (prefer last selected note)
        ensureNoteSelection(preferLastSelected: true)

        // Same NSSplitView trap as enablePreview: a previous disable* path
        // may have left previewScroll isHidden=true, in which case
        // adjustSubviews would skip it during setDisplayMode and the right
        // pane would settle at 0 width. Unhide first so the layout pass
        // accounts for it.
        previewScrollView?.isHidden = false

        // Force layout update BEFORE setting display mode to ensure correct bounds
        contentSplitView.layoutSubtreeIfNeeded()

        // First-time use: setDisplayMode will default to 50/50 split when position is 0
        // Set split view to side-by-side mode
        contentSplitView.setDisplayMode(.sideBySide, animated: false)

        // Force layout update to ensure correct bounds
        contentSplitView.layoutSubtreeIfNeeded()

        preparePreviewContainer(hidden: false)

        // Ensure editor content reflects the selected note alongside preview
        refillEditArea(force: true)

        // Editor remains editable in split mode and title bar stays visible
        titleBarView.isHidden = false
        titleLabel.isHidden = false
        titleLabel.isEditable = true
        editArea.usesFindBar = false
        editAreaScroll.hasVerticalScroller = true
        editAreaScroll.hasHorizontalScroller = true
        previewScrollView?.hasVerticalScroller = false
        previewScrollView?.hasHorizontalScroller = false

        startSplitScrollSync()
        // The page loads the note again at its top while the editor keeps its
        // place and sends no scroll, and back from preview the observer above
        // already exists, so nothing lined the two up: sync once it shows.
        if let note = EditTextView.note {
            editArea.markdownView?.runWhenShowing(note) { [weak self] in
                self?.syncPreviewToEditor()
            }
        }

        // Hide the WebKit-rendered scrollbar in the right pane so the
        // editor's NSScrollView overlay scroller is the single visible
        // indicator. The bidirectional sync keeps both panes aligned, so
        // hiding the preview scrollbar does not lose information.
        editArea.markdownView?.setSplitChrome(true)

        // Keep editor focused
        if !isFocusedTitle {
            focusEditArea()
        }
    }

    func prepareEditorLayoutForNavigation(wantsEditing: Bool) {
        if sessionMagicPPTMode {
            disableMiaoYanPPT()
        } else if sessionPresentationMode {
            disablePresentation()
        }
        if wantsEditing, sessionPreviewMode {
            exitPreviewSynchronouslyForNavigation()
            return
        }
        if sessionPreviewMode {
            if editorContentSplitView?.displayMode != .previewOnly {
                editArea.markdownView?.setSplitChrome(false)
                editAreaScroll.hasVerticalScroller = false
                editAreaScroll.hasHorizontalScroller = false
                previewScrollView?.isHidden = false
                editorContentSplitView?.setDisplayMode(.previewOnly, animated: false)
                preparePreviewContainer(hidden: false)
                titleLabel.isEditable = false
                editArea.usesFindBar = false
                updateToolbarButtonTints()
            }
        } else if sessionSplitMode, editorContentSplitView?.displayMode != .sideBySide {
            applyEditorModePreferenceChange()
        }
    }

    func exitPreviewSynchronouslyForNavigation() {
        guard sessionPreviewMode, !sessionMagicPPTMode else { return }
        savedEditorSelection = nil
        savedEditorScrollRatio = nil
        savedEditorTopPlace = nil
        savedEditorNoteURL = nil
        sessionPreviewMode = false
        if let webView = editArea.markdownView {
            webView.hideSearchBar()
            hideWebView()
            webView.resetPreviewStateForReuse()
        }
        if sessionSplitMode {
            enableSplitViewMode()
        } else {
            editorContentSplitView?.setDisplayMode(.editorOnly, animated: false)
            previewScrollView?.documentView = nil
            previewScrollView?.isHidden = true
            previewScrollView?.hasVerticalScroller = false
            editAreaScroll.hasVerticalScroller = true
            editAreaScroll.hasHorizontalScroller = true
        }
        editArea.usesFindBar = false
        titleLabel.isEditable = true
        updateToolbarButtonTints()
    }

    func disablePreview() {
        guard !sessionMagicPPTMode else { return }

        // Save preview scroll position before disabling
        if let webView = editArea.markdownView {
            let applyPreviewDisable: (_ ratio: CGFloat?) -> Void = { [weak self, weak webView] ratio in
                guard let self else { return }
                guard let webView else { return }

                var storedSelection = self.savedEditorSelection
                var storedScrollRatio = self.savedEditorScrollRatio
                let storedTopPlace = self.savedEditorTopPlace
                let storedNoteURL = self.savedEditorNoteURL
                let currentNoteURL = EditTextView.note?.url
                let shouldUseStoredState = storedNoteURL != nil && storedNoteURL == currentNoteURL
                if !shouldUseStoredState {
                    storedSelection = nil
                    storedScrollRatio = nil
                }
                let shouldRestoreCursor = storedSelection == nil
                self.savedEditorSelection = nil
                self.savedEditorScrollRatio = nil
                self.savedEditorTopPlace = nil
                self.savedEditorNoteURL = nil

                self.sessionPreviewMode = false
                // Close search bar if open
                webView.hideSearchBar()
                self.hideWebView()
                webView.resetPreviewStateForReuse()

                // Switch the split layout to editor-only synchronously so the
                // user does not see the preview pane disappear, leaving an
                // empty 0-width editor for ~100ms before it grows back.
                // sessionSplitMode/needsEditorModeUpdateAfterPreview branches
                // run their own setDisplayMode so we only do this when no
                // alternative layout is queued up.
                let shouldRestoreEditorOnly = !self.needsEditorModeUpdateAfterPreview && !self.sessionSplitMode
                if shouldRestoreEditorOnly {
                    self.editorContentSplitView?.setDisplayMode(.editorOnly, animated: false)
                    self.previewScrollView?.documentView = nil
                    self.previewScrollView?.isHidden = true
                    self.previewScrollView?.hasVerticalScroller = false
                    self.editAreaScroll.hasVerticalScroller = true
                }

                self.refillEditArea(suppressSave: true)
                self.editArea.usesFindBar = false
                // Restore editor scrollbar
                self.editAreaScroll.hasVerticalScroller = true
                self.editAreaScroll.hasHorizontalScroller = true
                // Restore editor scroll alpha
                self.revealEditorIfNeeded()

                let normalizedRatio = ratio.map { min(max($0, 0), 1) }
                let ratioToRestore = shouldUseStoredState ? (storedScrollRatio ?? normalizedRatio) : nil

                // Force a layout pass so contentSize / documentView bounds
                // are valid before we restore scroll position. With the
                // splitView already collapsed above this is now a single
                // synchronous tick rather than the previous 0.1s timer.
                self.editAreaScroll.contentView.layoutSubtreeIfNeeded()
                self.editArea.layoutSubtreeIfNeeded()

                if shouldUseStoredState, let place = storedTopPlace {
                    // refillEditArea fills the editor on the next tick, and until
                    // then its height is not the note's: a ratio of it put the
                    // editor a third higher on every round trip. Queued after the
                    // fill, the line is laid out where the reader left it.
                    DispatchQueue.main.async { [weak self] in
                        self?.scrollEditor(toTopPlace: place)
                    }
                } else {
                    self.scrollEditor(toRatio: ratioToRestore)
                }

                self.titleLabel.isEditable = true
                if !self.isFocusedTitle {
                    self.focusEditArea(restoreCursor: shouldRestoreCursor)
                }

                if let storedSelection,
                    let storage = self.editArea.textStorage
                {
                    let clampedLocation = min(max(storedSelection.location, 0), storage.length)
                    let clampedLength = min(max(storedSelection.length, 0), max(storage.length - clampedLocation, 0))
                    let clampedRange = NSRange(location: clampedLocation, length: clampedLength)
                    self.editArea.setSelectedRange(clampedRange)
                }

                // Apply queued editor-mode change in a follow-up runloop tick.
                // These branches replace the layout the synchronous block
                // already chose, so they must run after the user-visible
                // restoration is committed.
                if self.needsEditorModeUpdateAfterPreview {
                    self.needsEditorModeUpdateAfterPreview = false
                    self.applyEditorModePreferenceChange()
                } else if self.sessionSplitMode {
                    self.enableSplitViewMode()
                }
            }

            webView.evaluateJavaScript("window.pageYOffset") { scrollTop, _ in
                guard let scrollTopNumber = scrollTop as? NSNumber else {
                    applyPreviewDisable(nil)
                    return
                }
                let scrollTopValue = CGFloat(truncating: scrollTopNumber)

                webView.evaluateJavaScript("Math.max(document.body.scrollHeight - window.innerHeight, 0)") { maxScroll, _ in
                    guard let maxScrollNumber = maxScroll as? NSNumber else {
                        applyPreviewDisable(nil)
                        return
                    }
                    let maxScrollValue = CGFloat(truncating: maxScrollNumber)
                    guard maxScrollValue > 0 else {
                        applyPreviewDisable(nil)
                        return
                    }

                    let scrollRatio = scrollTopValue / maxScrollValue
                    applyPreviewDisable(scrollRatio)
                }
            }
            return
        }

        // Fallback if no webView (shouldn't happen but for safety)
        var storedSelection = savedEditorSelection
        var storedScrollRatio = savedEditorScrollRatio
        var storedTopPlace = savedEditorTopPlace
        savedEditorTopPlace = nil
        let storedNoteURL = savedEditorNoteURL
        let currentNoteURL = EditTextView.note?.url
        let shouldUseStoredState = storedNoteURL != nil && storedNoteURL == currentNoteURL
        if !shouldUseStoredState {
            storedSelection = nil
            storedScrollRatio = nil
            storedTopPlace = nil
        }
        let shouldRestoreCursor = storedSelection == nil
        savedEditorSelection = nil
        savedEditorScrollRatio = nil
        savedEditorNoteURL = nil
        sessionPreviewMode = false
        // Close search bar if somehow exists
        editArea.markdownView?.hideSearchBar()
        refillEditArea(suppressSave: true)
        editArea.usesFindBar = false
        // Restore editor scrollbar
        editAreaScroll.hasVerticalScroller = true
        editAreaScroll.hasHorizontalScroller = true
        // Restore editor scroll alpha
        revealEditorIfNeeded()
        DispatchQueue.main.async {
            self.titleLabel.isEditable = true
            if !self.isFocusedTitle {
                self.focusEditArea(restoreCursor: shouldRestoreCursor)
            }
            if let storedSelection,
                let storage = self.editArea.textStorage
            {
                let clampedLocation = min(max(storedSelection.location, 0), storage.length)
                let clampedLength = min(max(storedSelection.length, 0), max(storage.length - clampedLocation, 0))
                let clampedRange = NSRange(location: clampedLocation, length: clampedLength)
                self.editArea.setSelectedRange(clampedRange)
            }
            if let place = storedTopPlace {
                self.scrollEditor(toTopPlace: place)
            } else {
                self.scrollEditor(toRatio: storedScrollRatio)
            }
        }

        // Restore editor mode based on user preference
        if needsEditorModeUpdateAfterPreview {
            needsEditorModeUpdateAfterPreview = false
            applyEditorModePreferenceChange()
        } else if sessionSplitMode {
            enableSplitViewMode()
        } else {
            editorContentSplitView?.setDisplayMode(.editorOnly, animated: false)

            // Clear preview views AFTER setDisplayMode
            previewScrollView?.documentView = nil
            previewScrollView?.isHidden = true
            previewScrollView?.hasVerticalScroller = false
            editAreaScroll.hasVerticalScroller = true
        }
    }

    private func disableSplitViewMode() {
        guard let contentSplitView = editorContentSplitView else { return }

        // Set display mode back to editor only (no animation for immediate effect)
        contentSplitView.setDisplayMode(.editorOnly, animated: false)
        stopSplitScrollSync()

        // Clear preview container
        previewScrollView?.documentView = nil
        previewScrollView?.isHidden = true
        editArea.markdownView?.isHidden = true
        previewScrollView?.hasVerticalScroller = false
        editAreaScroll.hasVerticalScroller = true

        // Restore the WebKit scrollbar so the next time the preview is shown
        // standalone (Cmd+3) it has its own position indicator.
        editArea.markdownView?.setSplitChrome(false)

        // Split mode doesn't affect preview state - don't set preview=false here
        titleLabel.isEditable = true

        if !isFocusedTitle {
            focusEditArea()
        }
    }

    func togglePreview() {
        saveTitleSafely()

        if sessionPreviewMode {
            disablePreview()
        } else {
            enablePreview()
        }
    }

    func applyEditorModePreferenceChange() {
        // Defer mode changes if in special modes (preview, presentation, PPT)
        guard !UserDefaultsManagement.isInSpecialMode else {
            needsEditorModeUpdateAfterPreview = true
            return
        }

        // Ensure split view is initialized
        guard editorContentSplitView != nil else {
            return
        }

        needsEditorModeUpdateAfterPreview = false

        if sessionSplitMode {
            enableSplitViewMode()
        } else {
            disableSplitViewMode()
        }

        // Update toolbar button state (Unified split icon for both states)
        if let image = NSImage(named: "icon_editor_split") {
            image.isTemplate = true
            toggleSplitButton?.image = image
        }

    }

    private func makeTempNote() -> Note? {
        let tempProject = getSidebarProject() ?? storage.noteList.first?.project
        guard let project = tempProject else { return nil }
        let tempNote = Note(name: "", project: project, type: .markdown)
        tempNote.content = NSMutableAttributedString(string: "")
        return tempNote
    }

    // MARK: - Presentation Mode

    /// A presentation's layout is captured from savePresentationLayout, which
    /// pauses the column autosave, until restorePresentationLayout resumes it.
    /// Leaving a full-screen presentation only queues that restore until the
    /// window is out of full screen, so the capture can still be in force after
    /// the presentation flag is off.
    var isPresentationLayoutSaved: Bool {
        guard let sidebarSplitView else { return false }
        return sidebarSplitView.autosaveName?.isEmpty ?? true
    }

    func savePresentationLayout() {
        // A second capture inside a presentation (a PPT started on top, or one
        // started again before the last one's restore ran) recorded the
        // collapsed columns as the ones to reopen, leaving the restore to rely
        // on the split views re-reading their autosave alone (I-68, I-92).
        guard !isPresentationLayoutSaved else { return }
        let currentSidebarWidth = sidebarWidth
        let currentNotelistWidth = notelistWidth
        presentationRestoresSidebar = isSidebarVisible
        presentationRestoresNoteList = isNotelistVisible

        if currentSidebarWidth > Theme.Metrics.sidebarCollapseSnapWidth {
            UserDefaultsManagement.realSidebarSize = Int(currentSidebarWidth)
        }
        if currentNotelistWidth >= Theme.Metrics.noteListMinimumWidth {
            UserDefaultsManagement.sidebarSize = Int(currentNotelistWidth)
        }
        if let clipView = notesTableView.superview as? NSClipView {
            savedPresentationScrollPosition = clipView.bounds.origin
        }
        pauseColumnAutosave()
    }

    func restorePresentationLayout() {
        formatButton.isHidden = false
        previewButton.isHidden = false
        toggleListButton?.isHidden = false
        toggleSplitButton?.isHidden = false

        if presentationRestoresNoteList { showNoteList("") }
        if presentationRestoresSidebar { showSidebar("") }
        resumeColumnAutosave()
        checkTitlebarTopConstraint()

        if let savedPosition = savedPresentationScrollPosition {
            notesTableView.restoreScrollOrigin(savedPosition)
            savedPresentationScrollPosition = nil
        }
    }

    func enablePresentation() {
        // Ensure a note is selected before entering presentation mode
        ensureNoteSelection(preferLastSelected: true)

        // Defensive: same as enablePreview, presentation is a single-pane
        // mode so the body should not carry the split-mode class.
        editArea.markdownView?.setSplitChrome(false)

        sessionPresentationMode = true
        savePresentationLayout()
        hideNoteList("")
        formatButton.isHidden = true
        previewButton.isHidden = true
        toggleListButton?.isHidden = true
        toggleSplitButton?.isHidden = true

        // Hide editor scrollbars before collapsing the editor pane.
        editAreaScroll.hasVerticalScroller = false
        editAreaScroll.hasHorizontalScroller = false

        // Set up split view and preview container synchronously.
        // Unhide previewScroll *before* setDisplayMode so NSSplitView's
        // adjustSubviews includes it. Same trap that affected enablePreview;
        // matching the order across all enable* paths.
        previewScrollView?.isHidden = false
        editorContentSplitView?.setDisplayMode(.previewOnly, animated: false)
        editArea.markdownView?.alphaValue = 0
        preparePreviewContainer(hidden: false)

        // Load content in presentation mode
        refillEditArea(previewOnly: true, force: true)
        updateToolbarButtonTints()
        // As in preview: the title above a presentation is not for typing.
        // From edit or split it stayed editable; disablePreview, which
        // leaving runs, gives it back.
        titleLabel.isEditable = false
        // Disable editor's find bar to prevent Cmd+F from being intercepted by NSTextView
        editArea.usesFindBar = false
        if !sessionFullScreenMode {
            view.window?.toggleFullScreen(nil)
        }
        if !sessionIsExportingPPT {
            DispatchQueue.main.asyncAfter(deadline: .now() + EditorTiming.presentationLayoutDelay) {
                self.toast(message: I18n.str("Press Esc to exit"))
            }
        }
    }

    func disablePresentation() {
        // Clear state immediately so guards in deleteNote etc. stop blocking
        sessionPresentationMode = false
        updateToolbarButtonTints()

        let restoreLayout: () -> Void = { [weak self] in
            guard let self = self else { return }
            self.restorePresentationLayout()
            self.disablePreview()
            self.updateButtonStates()
        }

        if sessionFullScreenMode {
            // Defer layout restore to the actual end of the fullscreen-exit
            // animation. macOS takes ~700ms; the previous fixed 0.15s timer
            // landed during the animation and made the sidebar / notelist
            // sizes pop after the user could already see the window.
            sessionFullScreenMode = false
            let appDelegate = NSApplication.shared.delegate as? AppDelegate
            appDelegate?.mainWindowController?.pendingPostFullScreenAction = restoreLayout
            view.window?.toggleFullScreen(nil)
        } else {
            // Already non-fullscreen (e.g. invoked from windowDidExitFullScreen
            // auto-exit), no transition to wait for.
            restoreLayout()
        }
    }

    // MARK: - Helper Methods
    private func updateButtonStates() {
        DispatchQueue.main.async {
            self.updateToolbarButtonTints()
        }
    }

    func togglePresentation() {
        saveTitleSafely()
        // Handle both presentation and PPT modes
        if sessionPresentationMode || sessionMagicPPTMode {
            if sessionMagicPPTMode {
                disableMiaoYanPPT()
            } else {
                disablePresentation()
            }
        } else {
            enablePresentation()
        }
    }
    // MARK: - PPT Mode

    func isMiaoYanPPT(needToast: Bool = true) -> Bool {
        guard let note = notesTableView.getSelectedNote() else {
            return false
        }
        let content = note.content.string
        if MarkdownSlides.hasSlideSeparators(in: content) {
            return true
        }
        if needToast {
            toast(message: I18n.str("Separate slides with --- to present"), style: .failure)
        }
        return false
    }

    func toggleMagicPPT() {
        saveTitleSafely()
        if sessionMagicPPTMode {
            disableMiaoYanPPT()
        } else {
            // A presentation is already on screen.
            if sessionPresentationMode { return }
            if !isMiaoYanPPT() {
                return
            }
            enableMiaoYanPPT()
        }
    }

    func enableMiaoYanPPT() {
        // Ensure a note is selected before entering PPT mode
        ensureNoteSelection(preferLastSelected: true)

        // Defensive: PPT replaces the page chrome with Reveal.js layout, but
        // the body class would otherwise persist from a prior split session
        // and accidentally hide Reveal's own scroll affordances.
        editArea.markdownView?.setSplitChrome(false)

        sessionMagicPPTMode = true
        savePresentationLayout()
        hideNoteList("")
        hideNoteList("")
        formatButton.isHidden = true
        previewButton.isHidden = true
        toggleListButton?.isHidden = true
        toggleSplitButton?.isHidden = true
        DispatchQueue.main.async { [self] in
            updateToolbarButtonTints()
        }
        if !sessionFullScreenMode {
            view.window?.toggleFullScreen(nil)
        }

        // Hide editor scrollbars before collapsing the editor pane.
        editAreaScroll.hasVerticalScroller = false
        editAreaScroll.hasHorizontalScroller = false

        // Set up split view and preview container synchronously.
        // Unhide previewScroll *before* setDisplayMode so NSSplitView's
        // adjustSubviews includes it. See enablePreview comment for the
        // hidden-subview adjustSubviews trap.
        previewScrollView?.isHidden = false
        editorContentSplitView?.setDisplayMode(.previewOnly, animated: false)
        editArea.markdownView?.alphaValue = 0
        preparePreviewContainer(hidden: false)

        // Load content in PPT mode
        refillEditArea()
        // Disable editor's find bar to prevent Cmd+F from being intercepted by NSTextView
        editArea.usesFindBar = false
        DispatchQueue.main.async { [self] in
            titiebarHeight.constant = 0.0
            titleLabel.isHidden = true
            titleBarView.isHidden = true
            handlePPTAutoTransition()
        }
        if !sessionIsExportingPPT {
            DispatchQueue.main.asyncAfter(deadline: .now() + EditorTiming.presentationLayoutDelay) { [self] in
                toast(message: I18n.str("Press Esc to exit"))
            }
        }
    }

    func handlePPTAutoTransition() {
        let range = editArea.selectedRange()
        let slideIdx = MarkdownSlides.slideIndex(forUTF16Offset: range.location, in: editArea.string)

        // Both auto-slide and focus need the bundle navigation to be live
        // first. Previously these were two parallel asyncAfter timers
        // (0.3s + 0.6s) that could fire in either order, leaving the
        // webview focused but on the wrong slide for ~700ms.
        editArea.markdownView?.runWhenPreviewReady { [weak self] in
            guard let self else { return }
            if UserDefaultsManagement.previewLocation == "Editing", slideIdx > 0 {
                self.editArea.markdownView?.slideTo(index: slideIdx)
            }
            NSApp.mainWindow?.makeFirstResponder(self.editArea.markdownView)
        }
    }

    func disableMiaoYanPPT() {
        editArea.markdownView?.closeSpeakerNotesWindow()
        // Clear magicPPT flag FIRST to allow disablePreview to work properly
        sessionMagicPPTMode = false

        // Collapse the previous three separate DispatchQueue.main.async hops
        // into one synchronous block so the title bar comes back in a single
        // frame rather than being toggled three times across runloop ticks.
        // titiebarHeight, titleLabel/titleBarView visibility, and toolbar
        // tint must all be coherent before any asynchronous follow-up.
        updateToolbarButtonTints()
        titleLabel.isHidden = false
        titleBarView.isHidden = false
        checkTitlebarTopConstraint()
        titleLabel.isEditable = true

        // Hide webview immediately rather than leaving stale PPT view during animation
        if editArea.markdownView != nil {
            hideWebView()
        }

        let restoreLayout: () -> Void = { [weak self] in
            guard let self = self else { return }
            self.restorePresentationLayout()
            self.disablePreview()
            self.updateButtonStates()
            self.focusEditArea()
        }

        if sessionFullScreenMode {
            // Same treatment as disablePresentation: wait for the actual
            // fullscreen-exit animation to land instead of guessing 0.15s
            // and then re-laying out into a half-animated frame.
            sessionFullScreenMode = false
            let appDelegate = NSApplication.shared.delegate as? AppDelegate
            appDelegate?.mainWindowController?.pendingPostFullScreenAction = restoreLayout
            view.window?.toggleFullScreen(nil)
        } else {
            restoreLayout()
        }
    }

    // MARK: - Text Formatting
    func formatText() {
        if sessionPreviewMode {
            toast(
                message: I18n.str("Exit preview to format"), style: .failure
            )
            return
        }
        if isFormatting {
            formatTask?.cancel()
            formatTask = nil
            isFormatting = false
            updateFormatButtonState(isFormatting: false)
            toast(message: I18n.str("Formatting cancelled"))
            return
        }

        if let note = notesTableView.getSelectedNote() {
            // Same ownership rule as cleanTypography: the buffer being
            // formatted must belong to the selected note (#543). The apply
            // path writes via note.save(attributed:), which does not pass
            // through saveTextStorageContent's owner guard.
            guard editArea.storageNote === note else { return }
            isFormatting = true
            updateFormatButtonState(isFormatting: true)
            formatRequestID += 1
            let requestID = formatRequestID
            let noteURL = note.url
            saveTitleSafely()

            // Get latest content from editor to ensure consistency
            let content = editArea.textStorage?.string ?? note.content.string
            let cursor = editArea.selectedRanges[0].rangeValue.location
            let top = editAreaScroll.contentView.bounds.origin.y

            formatTask = Task(priority: .userInitiated) { [weak self] in
                guard let self else { return }
                do {
                    let output = try await self.markdownFormatWorker.format(content: content, cursor: cursor)
                    if Task.isCancelled {
                        return
                    }

                    await MainActor.run {
                        self.applyFormattingResult(output, content: content, noteURL: noteURL, requestID: requestID, top: top)
                    }
                } catch is CancellationError {
                    await MainActor.run {
                        guard self.formatRequestID == requestID else { return }
                        self.isFormatting = false
                        self.updateFormatButtonState(isFormatting: false)
                        self.formatTask = nil
                    }
                } catch {
                    await MainActor.run {
                        guard self.formatRequestID == requestID else { return }
                        AppDelegate.trackError(error, context: "ViewController+Editor.format")
                        self.toast(message: I18n.str("Formatting failed"), style: .failure)
                        self.isFormatting = false
                        self.updateFormatButtonState(isFormatting: false)
                        self.formatTask = nil
                    }
                }
            }
        }
    }

    private func applyFormattingResult(_ output: MarkdownFormatOutput, content: String, noteURL: URL, requestID: Int, top: CGFloat) {
        guard formatRequestID == requestID else {
            return
        }

        guard let note = notesTableView.getSelectedNote(), note.url == noteURL,
            editArea.storageNote === note
        else {
            isFormatting = false
            updateFormatButtonState(isFormatting: false)
            formatTask = nil
            return
        }

        // Typing while Prettier ran: applying its output would drop those
        // keystrokes, so the edit wins and the format is cancelled.
        guard editArea.string == content else {
            isFormatting = false
            updateFormatButtonState(isFormatting: false)
            formatTask = nil
            toast(message: I18n.str("Formatting cancelled"))
            return
        }

        let restoredContent = HtmlManager.restoreHTMLTags(in: output.formattedString, with: output.placeholders)
        var newContent = restoredContent
        let originalLines = content.components(separatedBy: .newlines)
        if originalLines.count > 1 && !restoredContent.contains("\n") {
            newContent = content
        } else if content.last != "\n" && restoredContent.last == "\n" {
            newContent = restoredContent.removeLastNewLine()
        }

        let caret =
            newContent == content
            ? editArea.selectedRange().location
            : HtmlManager.cursorInRestored(output.cursorOffset, formatted: output.formattedString, placeholders: output.placeholders)

        guard editArea.replaceWholeBuffer(with: newContent, note: note) else {
            isFormatting = false
            updateFormatButtonState(isFormatting: false)
            formatTask = nil
            return
        }

        editArea.setSelectedRange(NSRange(location: min(caret, (newContent as NSString).length), length: 0))
        formatContent = newContent
        note.save(attributed: editArea.attributedString())

        restoreEditorScrollPosition(top)

        toast(message: I18n.str("Formatted"), style: .success)

        if sessionSplitMode, let previewView = editArea.markdownView {
            previewView.updateContent(note: note)
        }

        isFormatting = false
        updateFormatButtonState(isFormatting: false)
        formatTask = nil
    }

    /// CJK typography cleanup for the whole document: pangu spacing, punctuation
    /// width, stray em dashes, ASCII ellipsis, and blank-line runs. Pure local
    /// string work, so unlike `formatText` it applies synchronously.
    @IBAction func cleanTypography(_ sender: Any?) {
        if sessionPreviewMode {
            toast(
                message: I18n.str("Exit preview to format"), style: .failure
            )
            return
        }
        // The rewrite below runs against the editor buffer, so the target note
        // must be the buffer's owner. The table selection can already point at
        // a different note while an async fill is still loading it (#543).
        guard let note = EditTextView.note, editArea.storageNote === note else { return }
        // A read-only note's save is refused, so cleaning it would only change
        // the screen and announce a cleanup that never reached the file.
        if let notice = note.readOnlyNotice {
            _ = Note.showFailure(notice)
            return
        }
        saveTitleSafely()

        let content = editArea.textStorage?.string ?? note.content.string
        let cleaned = TypographyCleaner.clean(content)
        guard cleaned != content else {
            toast(message: I18n.str("Typography is already clean"))
            return
        }

        let cursor = editArea.selectedRanges[0].rangeValue.location
        let top = editAreaScroll.contentView.bounds.origin.y

        // Insert through the text-view editing path (not direct storage mutation)
        // so the whole-document rewrite lands in the undo stack.
        EditTextView.shouldForceRescan = true
        editArea.breakUndoCoalescing()
        editArea.insertText(cleaned, replacementRange: NSRange(location: 0, length: (editArea.string as NSString).length))
        editArea.saveTextStorageContent(to: note)
        note.save()
        editArea.setSelectedRange(NSRange(location: TypographyCleaner.caret(cursor, in: content, cleaned: cleaned), length: 0))
        formatContent = cleaned
        restoreEditorScrollPosition(top)
        toast(message: I18n.str("Typography cleaned up"), style: .success)

        if sessionSplitMode, let previewView = editArea.markdownView {
            previewView.updateContent(note: note)
        }
    }

    private func updateFormatButtonState(isFormatting: Bool) {
        formatButton.isEnabled = true
        formatButton.alphaValue = isFormatting ? 0.6 : 1.0
        formatButton.toolTip = isFormatting ? I18n.str("Formatting... click again to cancel") : I18n.str("Format")
    }

    private func restoreEditorScrollPosition(_ top: CGFloat) {
        NSAnimationContext.beginGrouping()
        NSAnimationContext.current.duration = 0
        NSAnimationContext.current.allowsImplicitAnimation = false
        editAreaScroll.contentView.setBoundsOrigin(NSPoint(x: 0, y: top))
        editAreaScroll.reflectScrolledClipView(editAreaScroll.contentView)
        NSAnimationContext.endGrouping()
    }

    // MARK: - WebView Management
    func getScrollTop() -> CGFloat {
        let contentHeight = editAreaScroll.contentSize.height
        let scrollTop = editAreaScroll.contentView.bounds.origin.y
        let scrollHeight = editAreaScroll.documentView!.bounds.height
        if scrollHeight - contentHeight > 0, scrollTop > 0 {
            return scrollTop / (scrollHeight - contentHeight)
        } else {
            return 0.0
        }
    }

    func preloadWebView() {
        guard editArea.markdownView == nil, !sessionPreviewMode else { return }
        guard let tempNote = makeTempNote() else { return }
        let frame = previewScrollView?.bounds ?? editArea.bounds
        let previewView = MPreviewView(frame: frame, note: tempNote, closure: {})
        previewView.autoresizingMask = [.width, .height]
        previewView.isHidden = true
        editArea.markdownView = previewView
        preparePreviewContainer(hidden: true)
    }

    @MainActor
    func preparePreviewContainer(hidden: Bool = false) {
        guard let previewScroll = previewScrollView else {
            return
        }

        if editArea.markdownView == nil {
            let frame = previewScroll.bounds
            let fallbackNote = notesTableView.getSelectedNote() ?? makeTempNote()
            guard let note = fallbackNote else {
                return
            }
            let markdownView = MPreviewView(frame: frame, note: note, closure: {})
            markdownView.autoresizingMask = [.width, .height]
            editArea.markdownView = markdownView
        }

        guard let markdownView = editArea.markdownView else {
            return
        }

        previewScroll.hasVerticalScroller = false
        previewScroll.hasHorizontalScroller = false

        // NSScrollView hosts documentView inside contentView (NSClipView).
        // Checking previewScroll.contentView avoids detaching and reattaching
        // on every call, and sizing before attachment avoids any transient
        // height mismatch inside the scroll view.
        let targetFrame = previewScroll.bounds
        if markdownView.frame != targetFrame {
            markdownView.frame = targetFrame
        }
        let alreadyAttached =
            markdownView.superview === previewScroll.contentView
            && previewScroll.documentView === markdownView
        if !alreadyAttached {
            markdownView.removeFromSuperview()
            previewScroll.documentView = markdownView
            if markdownView.frame != targetFrame {
                markdownView.frame = targetFrame
            }
        }
        markdownView.autoresizingMask = [.width, .height]
        markdownView.isHidden = hidden
        // A new note rebuilds the preview, and the new one needs the delegate too.
        if splitScrollObserver != nil {
            markdownView.scrollDelegate = self
        }
        outline.syncPage()
        // Alpha is managed by enablePreview/fill to support Soft Reveal
        // if !hidden { markdownView.alphaValue = 1.0 }
        previewScroll.isHidden = hidden
    }

    func startSplitScrollSync() {
        guard sessionSplitMode,
            splitScrollObserver == nil,
            let editorClip = editAreaScroll?.contentView as? NSClipView
        else {
            return
        }

        editorClip.postsBoundsChangedNotifications = true

        // Monitor editor scrolling
        splitScrollObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: editorClip,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleSplitScrollEvent()
            }
        }

        // Monitor preview (WebView) scrolling via delegate
        if let markdownView = editArea.markdownView {
            markdownView.scrollDelegate = self
        }

        activeSplitScrollSource = .editor

        scheduleSplitScrollSync()
    }

    /// Moves the split preview to the editor's place even when the editor has
    /// not moved since the last sync.
    func syncPreviewToEditor() {
        guard sessionSplitMode else { return }
        lastSyncedEditorOffset = -1
        activeSplitScrollSource = .editor
        scheduleSplitScrollSync()
    }

    func stopSplitScrollSync() {
        if let observer = splitScrollObserver {
            NotificationCenter.default.removeObserver(observer)
            splitScrollObserver = nil
        }
        // Clear preview scroll delegate
        editArea.markdownView?.scrollDelegate = nil
        splitScrollSuppressionCount = 0
        activeSplitScrollSource = .editor
        lastSyncedEditorOffset = -1
        editorScrolledWhileSettling = false
    }

    private func handleSplitScrollEvent() {
        guard !isFollowingPreviewScroll, editArea.markdownView?.isUpdatingContent != true else { return }
        guard splitScrollSuppressionCount == 0 else {
            editorScrolledWhileSettling = true
            return
        }
        activeSplitScrollSource = .editor
        // Use debounce instead of blocking to ensure all user scrolls (including typing) are synced
        scheduleSplitScrollSync()
    }

    // MARK: - MPreviewScrollDelegate

    func previewDidScroll(line: CGFloat) {
        guard splitScrollSuppressionCount == 0,
            sessionSplitMode,
            editArea.markdownView?.isUpdatingContent != true
        else { return }
        activeSplitScrollSource = .preview
        splitScrollSuppressionCount += 1

        // The preview reports 1-based lines of the body without frontmatter.
        guard let storage = editArea.textStorage else {
            splitScrollSuppressionCount -= 1
            return
        }
        let starts = lineStarts(for: storage)
        let target = SplitViewMath.bufferLine(forPreviewLine: line, frontmatterLines: editorFrontmatterLines)
        guard let lineY = editArea.documentY(ofSourceLine: target.line, fraction: target.fraction, lineStarts: starts) else {
            splitScrollSuppressionCount -= 1
            return
        }
        let targetY = max(0, min(lineY, editorMaxScrollOffset))
        let currentY = editAreaScroll.contentView.bounds.origin.y
        guard abs(targetY - currentY) > 0.5 else {
            splitScrollSuppressionCount -= 1
            return
        }
        isFollowingPreviewScroll = true
        editAreaScroll.contentView.setBoundsOrigin(NSPoint(x: 0, y: targetY))
        editAreaScroll.reflectScrolledClipView(editAreaScroll.contentView)
        isFollowingPreviewScroll = false
        lastSyncedEditorOffset = targetY
        DispatchQueue.main.async { [weak self] in
            self?.splitScrollSuppressionCount = max(0, (self?.splitScrollSuppressionCount ?? 0) - 1)
        }
    }

    /// How far the editor can scroll.
    private var editorMaxScrollOffset: CGFloat {
        max((editAreaScroll.documentView?.bounds.height ?? 0) - editAreaScroll.contentSize.height, 0)
    }

    private func scheduleSplitScrollSync() {
        guard sessionSplitMode, activeSplitScrollSource == .editor else { return }
        let maxOffset = editorMaxScrollOffset
        let offset = max(0, min(editAreaScroll.contentView.bounds.origin.y, maxOffset))
        guard abs(offset - lastSyncedEditorOffset) >= 0.5 else { return }
        lastSyncedEditorOffset = offset
        splitScrollSuppressionCount += 1
        let pull = SplitViewMath.endPull(offset: offset, maxOffset: maxOffset, viewport: editAreaScroll.contentSize.height)
        editArea.markdownView?.scrollToLine(previewLine(atEditorY: offset), end: (previewLine(atEditorY: maxOffset), pull))
        DispatchQueue.main.asyncAfter(deadline: .now() + EditorTiming.splitScrollSyncDelay) { [weak self] in
            guard let self else { return }
            self.splitScrollSuppressionCount = max(0, self.splitScrollSuppressionCount - 1)
            guard self.splitScrollSuppressionCount == 0, self.editorScrolledWhileSettling else { return }
            self.editorScrolledWhileSettling = false
            // A page being patched holds its own place; the next scroll syncs.
            guard self.editArea.markdownView?.isUpdatingContent != true else { return }
            self.activeSplitScrollSource = .editor
            self.scheduleSplitScrollSync()
        }
    }

    /// The buffer line at the top of the editor and how far down it the view starts.
    func editorTopPlace() -> (line: Int, fraction: CGFloat)? {
        guard let storage = editArea.textStorage else { return nil }
        return editArea.sourceLine(atDocumentY: editAreaScroll.contentView.bounds.origin.y, lineStarts: lineStarts(for: storage))
    }

    func scrollEditor(toTopPlace place: (line: Int, fraction: CGFloat), headroom: CGFloat = 0) {
        guard let storage = editArea.textStorage, let layout = editArea.layoutManager, let container = editArea.textContainer,
            let y = editArea.documentY(ofSourceLine: place.line, fraction: place.fraction, lineStarts: lineStarts(for: storage))
        else { return }
        // Right after a refill the document's height is an estimate, and a place
        // near the end lies past the scroll range it allows. Laying out the one
        // screen below the place (about 2 ms; sizeToFit took 250 ms on a 1 MB
        // note) stretches the range to reach it.
        let screen = NSRect(x: 0, y: y - editArea.textContainerOrigin.y, width: container.size.width, height: editAreaScroll.contentSize.height)
        layout.ensureLayout(forBoundingRect: screen, in: container)
        restoreEditorScrollPosition(max(0, min(y - headroom, editorMaxScrollOffset)))
    }

    /// The fallback when no line was kept: a ratio of the editor's scroll range.
    private func scrollEditor(toRatio ratio: CGFloat?) {
        guard let ratio, ratio > 0, let documentView = editAreaScroll.documentView else { return }
        let offset = max(documentView.bounds.height - editAreaScroll.contentSize.height, 0)
        if offset > 0 {
            documentView.scroll(NSPoint(x: 0, y: offset * ratio))
        }
    }

    private func editorTopLine() -> CGFloat {
        previewLine(atEditorY: editAreaScroll.contentView.bounds.origin.y)
    }

    /// The preview's line (1-based in the body, with the part of the line
    /// already scrolled past as a fraction) for a height in the editor.
    private func previewLine(atEditorY y: CGFloat) -> CGFloat {
        guard let storage = editArea.textStorage else { return 1 }
        let starts = lineStarts(for: storage)
        guard let place = editArea.sourceLine(atDocumentY: y, lineStarts: starts) else { return 1 }
        return SplitViewMath.previewLine(bufferLine: place.line, fraction: place.fraction, frontmatterLines: editorFrontmatterLines)
    }

    // Lazily-populated, per-document cache of line-start character indices.
    // textDidChange invalidates via invalidateEditorLineCache() so the next
    // sync rebuilds. Length comparison is a defensive cross-check for missed
    // invalidations (programmatic content swaps that bypass textDidChange).
    private func lineStarts(for storage: NSTextStorage) -> [Int] {
        if let cached = editorLineStartsCache, editorLineStartsCacheLength == storage.length {
            return cached
        }
        let text = storage.string
        let starts = SplitViewMath.lineStarts(of: text)
        editorLineStartsCache = starts
        editorLineStartsCacheLength = storage.length
        editorFrontmatterLines = Frontmatter.lineCount(of: text)
        return starts
    }

    func invalidateEditorLineCache() {
        editorLineStartsCache = nil
        editorLineStartsCacheLength = -1
    }

    func cancelTextSearch() {
        if sessionPreviewMode || sessionPresentationMode || sessionMagicPPTMode {
            editArea.markdownView?.hideSearchBar()
        } else {
            editArea.hideSearchBar()
        }
        NSApp.mainWindow?.makeFirstResponder(editArea)
    }

    @IBAction func togglePreview(_ sender: NSButton) {
        togglePreview()
    }

    @IBAction func togglePresentation(_ sender: NSButton) {
        togglePresentation()
    }

    /// Shows or hides the table of contents, docked or floating, whichever
    /// was used last (`OutlineController`).
    @IBAction func toggleTOC(_ sender: Any) {
        outline.toggle()
    }

    // MARK: - Font Zoom

    /// Shared lower/upper bounds for the ⌘=/⌘-/⌘0 font zoom, matching the
    /// discrete range offered by the typography preferences popup so the two
    /// entry points stay consistent.
    private var zoomFontSizeRange: ClosedRange<Int> { 12...28 }

    /// ⌘+ (and ⌘= via `handleKeyDown`): grow editor and preview fonts together.
    @IBAction func zoomInFontSize(_ sender: Any) {
        adjustFontSize(by: 1)
    }

    /// ⌘-: shrink editor and preview fonts together.
    @IBAction func zoomOutFontSize(_ sender: Any) {
        adjustFontSize(by: -1)
    }

    /// ⌘0: restore editor and preview fonts to their default sizes.
    @IBAction func resetFontSize(_ sender: Any) {
        let alreadyDefault =
            UserDefaultsManagement.fontSize == UserDefaultsManagement.DefaultFontSize
            && UserDefaultsManagement.previewFontSize == UserDefaultsManagement.DefaultPreviewFontSize
        guard !alreadyDefault else { return }
        UserDefaultsManagement.fontSize = UserDefaultsManagement.DefaultFontSize
        UserDefaultsManagement.previewFontSize = UserDefaultsManagement.DefaultPreviewFontSize
        applyFontSizeChange(announcing: UserDefaultsManagement.DefaultFontSize)
    }

    /// Move the editor font (and the preview font in lockstep) by `delta`,
    /// gating on the editor size so both surfaces stay clamped to the same
    /// range. No-ops silently once the editor hits a bound.
    func adjustFontSize(by delta: Int) {
        let current = UserDefaultsManagement.fontSize
        let newSize = clampToZoomRange(current + delta)
        guard newSize != current else { return }
        UserDefaultsManagement.fontSize = newSize
        UserDefaultsManagement.previewFontSize = clampToZoomRange(UserDefaultsManagement.previewFontSize + delta)
        applyFontSizeChange(announcing: newSize)
    }

    private func clampToZoomRange(_ value: Int) -> Int {
        min(max(value, zoomFontSizeRange.lowerBound), zoomFontSizeRange.upperBound)
    }

    /// Reuse the preferences font-apply path (refresh highlighter + fonts, then
    /// rebuild the editor and bounce the preview if it is live) and surface the
    /// new size so the change is visible even in plain editing mode.
    private func applyFontSizeChange(announcing size: Int) {
        EditorSettings().applyChanges()
        toast(message: String(format: I18n.str("Font size: %d"), size), style: .info)
    }

    /// The View menu's target is the storyboard's stand-in controller, so the
    /// window's own does the work.
    @IBAction func toggleMagicPPT(_ sender: Any) {
        (ViewController.shared() ?? self).toggleMagicPPT()
    }

    @IBAction func formatText(_ sender: NSButton) {
        formatText()
    }

    // MARK: - Editor Focus Management
    func focusEditArea(firstResponder: NSResponder? = nil, restoreCursor: Bool = true) {
        guard EditTextView.note != nil else { return }
        // A preview or a presentation leaves the editor no width, but it still
        // took the focus from the list or the search field, and the next keys
        // edited a note nobody could see. The page takes the focus there.
        guard shouldUseEditorTextContent else {
            if let preview = editArea.markdownView {
                editArea.window?.makeFirstResponder(preview)
            }
            return
        }
        var resp: NSResponder = editArea
        if let responder = firstResponder {
            resp = responder
        }
        if notesTableView.selectedRow > -1 {
            DispatchQueue.main.async {
                // A preview may have opened since the focus was asked for.
                guard self.shouldUseEditorTextContent else { return }
                self.editArea.isEditable = self.editArea.storageNote?.loadFailed != true
                // Only show title bar if not in PPT mode
                if !self.sessionMagicPPTMode {
                    self.titleBarView.isHidden = false
                }
                self.editArea.window?.makeFirstResponder(resp)
                if restoreCursor {
                    self.editArea.restoreCursorPosition()
                }
            }
            return
        }
        editArea.window?.makeFirstResponder(resp)
    }

    func focusTable() {
        DispatchQueue.main.async {
            let index = self.notesTableView.selectedRow > -1 ? self.notesTableView.selectedRow : 0
            self.notesTableView.window?.makeFirstResponder(self.notesTableView)
            self.notesTableView.selectRowIndexes([index], byExtendingSelection: false)
            self.notesTableView.scrollRowToVisible(row: index, animated: true)
        }
    }

    /// A light or dark switch for a preview already showing `note`: the page
    /// switches in place (`MPreviewView.updateAppearance`), so the reader stays
    /// where they were; loading it again put them back at the top. In split
    /// mode the editor beside it is filled
    /// again for its own colours, leaving the page alone. Returns false when
    /// the page has to be loaded again (none loaded yet, slides).
    func updatePreviewAppearanceInPlace(for note: Note) -> Bool {
        guard canSwitchPreviewInPlace(for: note), let preview = editArea.markdownView else { return false }
        preview.updateAppearance()
        if sessionSplitMode {
            refillEditArea(keepPreviewPage: true)
        }
        return true
    }

    func canSwitchPreviewInPlace(for note: Note) -> Bool {
        guard shouldShowPreview, let preview = editArea.markdownView, !preview.isHidden else { return false }
        return preview.canUpdateAppearanceInPlace(showing: note)
    }

    // MARK: - Editor Content Management
    func refillEditArea(
        cursor: Int? = nil,
        previewOnly: Bool = false,
        saveTyping: Bool = false,
        force: Bool = false,
        animatePreview: Bool = true,
        suppressSave: Bool = false,
        keepPreviewPage: Bool = false,
        keepPlace: Bool = false
    ) {
        DispatchQueue.main.async { [weak self] in
            self?.updateToolbarButtonTints()
        }
        // Allow content refill in these scenarios:
        // - Normal refill (not preview-only), or
        // - Preview-only refill when in any preview/presentation mode (including split view mode), or
        // - Force refill regardless of conditions
        // Note: Split view mode needs preview refill to update the preview pane content
        guard force || !previewOnly || (previewOnly && shouldShowPreview) else {
            return
        }

        // Fix race condition: Cancel any pending table selection updates to prevent them from interfering with this refill
        notesTableView.loadingQueue.cancelAllOperations()

        DispatchQueue.main.async {
            let now = ProcessInfo.processInfo.systemUptime
            let isRapidPreviewSwitch = self.shouldShowPreview && (now - self.lastPreviewReloadTime) < 0.2
            if self.shouldShowPreview {
                self.lastPreviewReloadTime = now
            }
            var location: Int = 0
            if let unwrappedCursor = cursor {
                location = unwrappedCursor
            } else {
                location = self.editArea.selectedRanges[0].rangeValue.location
            }
            let selected = self.notesTableView.selectedRow
            if selected > -1, self.notesTableView.noteList.indices.contains(selected) {
                if let note = self.notesTableView.getSelectedNote() {
                    // Safety: Ensure current editor content is saved to note before reloading
                    // This prevents data loss during rapid view switching where the editor might be dirty
                    let shouldPersistEditor = !self.shouldShowPreview || self.sessionSplitMode
                    if shouldPersistEditor,
                        let currentNote = EditTextView.note,
                        currentNote === note,
                        force || !previewOnly
                    {
                        if !suppressSave {
                            // SAFETY CHECK: Prevent overwriting content with empty string during view mode toggle
                            // This catches the specific data loss case where editor content is lost but note exists
                            if self.editArea.string.isEmpty && currentNote.content.length > 0 {
                                AppDelegate.trackError(
                                    NSError(
                                        domain: "ViewController", code: 2,
                                        userInfo: [NSLocalizedDescriptionKey: "Skipped saving empty editor content over non-empty note \(currentNote.getFileName())"]),
                                    context: "ViewController.refillEditArea.emptySaveSkipped")
                            } else {
                                self.editArea.saveTextStorageContent(to: currentNote)
                                // CRITICAL: Mark content as loaded to prevent ensureContentLoaded() from reloading stale disk content
                                // This fixes content loss when rapidly toggling split view before auto-save completes
                                currentNote.markContentAsLoaded()
                            }
                        }
                    }

                    // A change from outside keeps the editor where the reader
                    // is; scrolling to the saved caret moved the view under them.
                    let editorTop = self.editAreaScroll.contentView.bounds.origin
                    let options = FillOptions(
                        highlight: true,
                        saveTyping: saveTyping,
                        force: force,
                        needScrollToCursor: !keepPlace,
                        previewOnly: previewOnly,
                        animatePreview: animatePreview && !isRapidPreviewSwitch,
                        preserveUndo: true,  // Preserve undo stack during view refreshes (e.g. Split View toggle)
                        keepPreviewPage: keepPreviewPage,
                        keepPlace: keepPlace
                    )
                    self.editArea.fill(note: note, options: options)
                    // An outside edit can leave the note shorter than the
                    // caret was, so it is clamped.
                    let length = (self.editArea.string as NSString).length
                    self.editArea.setSelectedRange(NSRange(location: min(max(location, 0), length), length: 0))
                    if keepPlace, self.editArea.storageNote === note {
                        self.editAreaScroll.contentView.scroll(to: editorTop)
                        self.editAreaScroll.reflectScrolledClipView(self.editAreaScroll.contentView)
                    }
                }
            }
        }
    }

    public func updateTitle(newTitle: String) {
        let appName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "MiaoYan"
        var title = newTitle

        if newTitle.isValidUUID {
            title = String()
        }

        // Temporarily disable title change tracking to avoid overwriting pending changes
        UserDataService.instance.isUpdatingTitle = true
        titleLabel.setStringValueSafely(title)
        UserDataService.instance.isUpdatingTitle = false
        titleLabel.currentEditor()?.selectedRange = NSRange(location: title.utf16.count, length: 0)
        MainWindowController.shared()?.title = appName
    }

    func controlTextDidChange(_ obj: Notification) {
        guard let textField = obj.object as? NSTextField, textField == titleLabel else {
            return
        }

        // Don't track changes during programmatic updates
        guard !UserDataService.instance.isUpdatingTitle else {
            return
        }

        // Store the current edited title and the note it belongs to for later use
        if let currentNote = EditTextView.note {
            let currentTitle = titleLabel.stringValue.trimmingCharacters(in: NSCharacterSet.newlines)
            UserDataService.instance.pendingTitleChange = (title: currentTitle, note: currentNote)
        }
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        guard let textField = obj.object as? NSTextField, textField == titleLabel else {
            return
        }

        if shouldProcess() {
            saveTitleSafely()
            restoreFocus()
            // Clear pending change since we processed it
            UserDataService.instance.pendingTitleChange = nil
        } else {
            refreshTitle()
            // Keep pending change for handleSelectionChange to process
        }
    }

    private func shouldProcess() -> Bool {
        return titleLabel.isEditable && titleLabel.hasFocus()
    }

    private func restoreFocus() {
        if let responder = titleLabel.restoreResponder {
            view.window?.makeFirstResponder(responder)
            titleLabel.restoreResponder = nil
        } else {
            view.window?.makeFirstResponder(notesTableView)
        }
    }

    private func refreshTitle() {
        guard let note = notesTableView.getSelectedNote() else { return }
        let title = note.getTitleWithoutLabel()
        updateTitle(newTitle: title)
    }

    func saveTitleSafely() {
        let targetNote: Note?
        let titleToSave: String

        if let pendingChange = UserDataService.instance.pendingTitleChange {
            // Authoritative path: pendingTitleChange ties the typed title to
            // the exact note it was typed against, so this is correct even
            // if the user already started navigating away.
            targetNote = pendingChange.note
            titleToSave = pendingChange.title
        } else {
            // Fallback path: no pendingChange means controlTextDidChange
            // never fired for the current title text. The titleLabel value
            // can be stale (still showing previous note) or unchanged.
            // We must not write the visible title onto a different note,
            // so when it diverges from the selected note's filename we
            // surface a toast rather than silently dropping the input.
            targetNote = notesTableView.getSelectedNote()
            titleToSave = clean(titleLabel.stringValue)

            if let note = targetNote {
                let currentNoteTitle = note.getTitleWithoutLabel()
                if titleToSave != currentNoteTitle {
                    if !titleToSave.isEmpty {
                        toast(message: I18n.str("Title not saved. Click it again to rename"), style: .failure)
                    }
                    return
                }
            }
        }

        guard let note = targetNote else { return }

        let newTitle = titleToSave.trimmingCharacters(in: NSCharacterSet.newlines)
        guard !newTitle.trimmingCharacters(in: .whitespaces).isEmpty else { return }

        let currentName = note.getFileName()
        guard currentName != newTitle else { return }

        guard Note.fileNameFits(newTitle, ext: note.url.pathExtension) else {
            rejectLongTitle(for: note)
            return
        }

        let result = attemptSave(note: note, title: newTitle, current: currentName)
        handleResult(result, title: newTitle, note: note)
    }

    /// A title longer than a file name can hold is never tried: the toast
    /// says why, the pending title is dropped so a later mode switch or note
    /// click does not try it again, and the field goes back to the note's own
    /// title when it is the open note.
    func rejectLongTitle(for note: Note) {
        if UserDataService.instance.pendingTitleChange?.note === note {
            UserDataService.instance.pendingTitleChange = nil
        }
        toast(message: I18n.str("Title is too long to save"), style: .failure)
        if note === EditTextView.note {
            updateTitle(newTitle: note.getTitleWithoutLabel())
        }
    }

    public func saveTitle(_ title: String, to note: Note) {
        let newTitle = title.trimmingCharacters(in: NSCharacterSet.newlines)
        guard !newTitle.trimmingCharacters(in: .whitespaces).isEmpty else { return }

        let currentName = note.getFileName()
        guard currentName != newTitle else { return }

        guard Note.fileNameFits(newTitle, ext: note.url.pathExtension) else {
            rejectLongTitle(for: note)
            return
        }

        let result = attemptSave(note: note, title: newTitle, current: currentName)
        if case .success = result {
            note.title = newTitle
            notesTableView.refreshRowAfterTitleChange(note: note, storage: storage, filter: search.stringValue)
        }
    }

    private func clean(_ title: String) -> String {
        return title.trimmingCharacters(in: NSCharacterSet.newlines)
    }

    private func attemptSave(note: Note, title: String, current: String) -> SaveResult {
        note.renameFile(to: title) ? .success : .exists
    }

    private func handleResult(_ result: SaveResult, title: String, note: Note) {
        switch result {
        case .success:
            updateTitle(newTitle: title)
            notesTableView.refreshRowAfterTitleChange(note: note, storage: storage, filter: search.stringValue)
            titleLabel.isEditable = true
        case .exists:
            updateTitle(newTitle: title)
            titleLabel.resignFirstResponder()
            showAlert(for: title)
        }
    }

    private func showAlert(for title: String) {
        MiaoYanAlert.show(
            message: String(format: I18n.str("\u{201C}%@\u{201D} already exists in this folder"), MiaoYanAlert.shortTitle(title)),
            for: view.window
        )
    }

    private enum SaveResult {
        case success
        case exists
    }
}
