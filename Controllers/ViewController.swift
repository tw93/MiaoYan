import Carbon
import Cocoa
import KeyboardShortcuts
import LocalAuthentication
import WebKit

extension KeyboardShortcuts.Name {
    static let activateWindow = Self("activateWindow", default: .init(.m, modifiers: [.command, .option]))
}

@MainActor
class ViewController:
    NSViewController,
    NSTextViewDelegate,
    NSPopoverDelegate,
    NSTextFieldDelegate,
    NSSplitViewDelegate,
    NSMenuItemValidation,
    NSUserNotificationCenterDelegate,
    MPreviewScrollDelegate
{
    enum SplitScrollSource {
        case editor
        case preview
    }

    public var fsManager: FileSystemEventManager?
    let appContext = AppContext.shared
    var storage: Storage { appContext.storage }
    var filteredNoteList: [Note]?
    var alert: NSAlert?
    var timer = Timer()
    var sidebarTimer = Timer()
    let searchQueue = OperationQueue()
    nonisolated(unsafe) private var previewUpdateTimer: Timer?
    var isFocusedTitle: Bool = false
    var formatContent: String = ""
    var isFormatting: Bool = false
    var formatTask: Task<Void, Never>?
    var formatRequestID: Int = 0
    let markdownFormatWorker = MarkdownFormatWorker()
    var needRestorePreview: Bool = false
    var didOpenLaunchTarget: Bool = false
    var shouldRestorePreviewAfterExport: Bool = false
    var shouldDisablePPTAfterExport: Bool = false
    private var disablePreviewWorkItem: DispatchWorkItem?
    nonisolated(unsafe) private var fontSetObserver: NSObjectProtocol?
    nonisolated(unsafe) private var pinsObserver: NSObjectProtocol?
    nonisolated(unsafe) private var folderOrderObserver: NSObjectProtocol?
    private var missingChosenFonts: Set<String> = []
    nonisolated(unsafe) var liveResizeObserver: NSObjectProtocol?
    var needsPreviewLayoutAfterLiveResize = false
    var isHandlingScrollEvent = false
    var swipeLeftExecuted = false
    var swipeRightExecuted = false
    var scrollDeltaX: CGFloat = 0
    var lastEnablePreviewTime: TimeInterval = 0
    var lastPreviewReloadTime: TimeInterval = 0
    var savedEditorSelection: NSRange?
    var savedEditorScrollRatio: CGFloat?
    /// The source line at the top of the editor when preview opened, and how
    /// far down it; leaving preview scrolls back to it once the refill lands.
    var savedEditorTopPlace: (line: Int, fraction: CGFloat)?
    var savedEditorNoteURL: URL?
    var sessionState: EditorSessionState { appContext.sessionState }

    var sessionPreviewMode: Bool {
        get { sessionState.preview }
        set { sessionState.preview = newValue }
    }

    var sessionPresentationMode: Bool {
        get { sessionState.presentation }
        set { sessionState.presentation = newValue }
    }

    var sessionMagicPPTMode: Bool {
        get { sessionState.magicPPT }
        set { sessionState.magicPPT = newValue }
    }

    var sessionSplitMode: Bool {
        get { sessionState.splitViewMode }
        set { sessionState.splitViewMode = newValue }
    }

    var isExportingNote: Bool { sessionIsExporting || sessionIsExportingPPT || sessionIsExportingHTML }

    var sessionIsExporting: Bool {
        get { sessionState.isOnExport }
        set { sessionState.isOnExport = newValue }
    }

    var sessionIsExportingPPT: Bool {
        get { sessionState.isOnExportPPT }
        set { sessionState.isOnExportPPT = newValue }
    }

    var sessionIsExportingHTML: Bool {
        get { sessionState.isOnExportHtml }
        set { sessionState.isOnExportHtml = newValue }
    }

    var sessionFullScreenMode: Bool {
        get { sessionState.fullScreen }
        set { sessionState.fullScreen = newValue }
    }

    // Presentation mode scroll position preservation
    var savedPresentationScrollPosition: CGPoint?
    /// Which columns were open before a presentation, so leaving it does not
    /// reopen a sidebar the user had hidden.
    var presentationRestoresSidebar = true
    var presentationRestoresNoteList = true

    // Check if any preview mode is active
    var shouldShowPreview: Bool {
        sessionState.shouldShowPreview
    }

    // True when the editor text content can be safely edited (not in any preview-like mode)
    var shouldUseEditorTextContent: Bool {
        !sessionPreviewMode && !sessionPresentationMode && !sessionMagicPPTMode
    }

    override var representedObject: Any? {
        didSet {}
    }
    // Empty state UI (kept for Storyboard compatibility, hidden at runtime)
    @IBOutlet var emptyEditTitle: NSTextField!
    @IBOutlet var emptyEditAreaImage: NSImageView!
    @IBOutlet var emptyEditAreaView: NSView!
    @IBOutlet var splitView: EditorSplitView!
    @IBOutlet var editArea: EditTextView!
    @IBOutlet var editAreaScroll: EditorScrollView!

    var editorContentSplitView: EditorContentSplitView?
    var previewScrollView: EditorScrollView?
    var quickOpenPanel: QuickOpenPanel?
    /// The table of contents, floating over the preview or docked beside the text.
    private(set) lazy var outline = OutlineController(owner: self)
    nonisolated(unsafe) var splitScrollObserver: NSObjectProtocol?
    var splitScrollSuppressionCount: Int = 0
    var activeSplitScrollSource: SplitScrollSource = .editor
    /// The editor offset the split preview last followed.
    var lastSyncedEditorOffset: CGFloat = -1
    /// The editor moved while the preview was still settling from the last
    /// sync; it follows once more when that ends, so a fast scroll does not
    /// leave the preview where the editor was a moment before it stopped.
    var editorScrolledWhileSettling = false
    /// True while the split preview is moving the editor.
    var isFollowingPreviewScroll = false
    // Line-start char-index cache for split scroll sync. Built lazily by
    // editorTopLine() / previewDidScroll(line:) so a 5000-line note doesn't
    // re-walk the whole text storage on every scroll tick. Invalidated on edit.
    var editorLineStartsCache: [Int]?
    var editorLineStartsCacheLength: Int = -1
    /// Lines the frontmatter takes in the editor; the preview drops them, so
    /// its source lines start this much lower. Rebuilt with the line cache.
    var editorFrontmatterLines = 0
    var needsEditorModeUpdateAfterPreview = false
    var isUnfoldingLayout = false
    var isNormalizingNotelistWidth = false
    @IBOutlet var search: SearchTextField!
    @IBOutlet var notesTableView: NotesTableView!
    @IBOutlet var noteMenu: NSMenu!
    @IBOutlet var storageOutlineView: SidebarProjectView!
    @IBOutlet var sidebarSplitView: NSSplitView!
    @IBOutlet var notesListCustomView: NSView!
    @IBOutlet var outlineHeader: OutlineHeaderView!
    @IBOutlet var titiebarHeight: NSLayoutConstraint!
    @IBOutlet var searchTopConstraint: NSLayoutConstraint!

    @IBOutlet var titleLabel: TitleTextField!
    @IBOutlet var titleTopConstraint: NSLayoutConstraint!

    // Cached menu item references to avoid repeated lookups (internal access for extensions)
    var sortByOutlet: NSMenuItem?
    var descendingCheckItem: NSMenuItem?
    var ascendingCheckItem: NSMenuItem?

    @IBOutlet var titleBarAdditionalView: NSVisualEffectView! {
        didSet {
            let layer = CALayer()
            layer.frame = titleBarAdditionalView.bounds
            layer.backgroundColor = .clear
            titleBarAdditionalView.wantsLayer = true
            titleBarAdditionalView.layer = layer
            if UserDefaultsManagement.buttonShow == "Hover" {
                titleBarAdditionalView.alphaValue = 0
            } else {
                titleBarAdditionalView.alphaValue = 1
            }
        }
    }

    @IBOutlet var addProjectButton: NSButton! {
        didSet {
            let layer = CALayer()
            layer.frame = addProjectButton.bounds
            layer.backgroundColor = .clear
            addProjectButton.wantsLayer = true
            addProjectButton.layer = layer
            addProjectButton.image?.isTemplate = true
            if UserDefaultsManagement.buttonShow == "Hover" {
                addProjectButton.alphaValue = 0
            } else {
                addProjectButton.alphaValue = 1
            }
        }
    }

    @IBOutlet var toggleListButton: NSButton!
    @IBOutlet var toggleSplitButton: NSButton!
    @IBOutlet var formatButton: NSButton!
    @IBOutlet var previewButton: NSButton! {
        didSet {
            applyToolbarButtonState(previewButton, isActive: sessionPreviewMode, activeTint: Theme.accentColor, inactiveTint: Theme.inactiveIconColor)
        }
    }

    @IBOutlet var presentationButton: NSButton! {
        didSet {
            applyToolbarButtonState(presentationButton, isActive: sessionPresentationMode, activeTint: Theme.accentColor, inactiveTint: Theme.inactiveIconColor)
        }
    }

    // Cache menu item references to avoid repeated menu tree traversals
    private func cacheMenuItems() {
        // Use identifier-based lookup to be locale-independent
        if let viewMenu = NSApp.mainMenu?.items.first(where: { $0.submenu?.identifier == NSUserInterfaceItemIdentifier("viewMenu") })?.submenu {
            sortByOutlet = viewMenu.items.first(where: { $0.identifier == NSUserInterfaceItemIdentifier("viewMenu.sortBy") })

            if let sortByMenu = sortByOutlet?.submenu {
                descendingCheckItem = sortByMenu.items.first(where: { $0.identifier == NSUserInterfaceItemIdentifier("Descending") })
                ascendingCheckItem = sortByMenu.items.first(where: { $0.identifier == NSUserInterfaceItemIdentifier("Ascending") })
            }
        }
    }

    func updateSortMenuState() {
        // Ensure menu items are cached before updating state
        guard let ascending = ascendingCheckItem, let descending = descendingCheckItem else {
            cacheMenuItems()
            guard let ascending = ascendingCheckItem, let descending = descendingCheckItem else { return }
            ascending.state = UserDefaultsManagement.sortDirection ? .off : .on
            descending.state = UserDefaultsManagement.sortDirection ? .on : .off
            syncSortFieldMenuState()
            return
        }
        ascending.state = UserDefaultsManagement.sortDirection ? .off : .on
        descending.state = UserDefaultsManagement.sortDirection ? .on : .off
        syncSortFieldMenuState()
    }

    func syncSortFieldMenuState() {
        guard let submenu = sortByOutlet?.submenu else { return }
        let current = UserDefaultsManagement.sort
        for item in submenu.items {
            guard let id = item.identifier, id.rawValue.hasPrefix("SB.") else { continue }
            item.state = id.rawValue == "SB.\(current.rawValue)" ? .on : .off
        }
    }

    @IBOutlet var titleBarView: TitleBarView! {
        didSet {
            titleBarView.onMouseExitedClosure = { [weak self] in
                if UserDefaultsManagement.buttonShow != "Hover" {
                    return
                }
                DispatchQueue.main.async {
                    NSAnimationContext.runAnimationGroup(
                        { context in
                            context.duration = Theme.Motion.duration(Theme.Motion.feedback)
                            context.timingFunction = Theme.Motion.curve
                            self?.titleBarAdditionalView.alphaValue = 0
                        }, completionHandler: nil)
                }
            }
            titleBarView.onMouseEnteredClosure = { [weak self] in
                if UserDefaultsManagement.buttonShow != "Hover" {
                    return
                }
                DispatchQueue.main.async {
                    NSAnimationContext.runAnimationGroup(
                        { context in
                            context.duration = Theme.Motion.duration(Theme.Motion.feedback)
                            context.timingFunction = Theme.Motion.curve
                            self?.titleBarAdditionalView.alphaValue = 1
                        }, completionHandler: nil)
                }
            }
        }
    }

    @IBOutlet var projectHeaderView: OutlineHeaderView! {
        didSet {
            projectHeaderView.onMouseExitedClosure = { [weak self] in
                if UserDefaultsManagement.buttonShow != "Hover" {
                    return
                }
                DispatchQueue.main.async {
                    NSAnimationContext.runAnimationGroup(
                        { context in
                            context.duration = Theme.Motion.duration(Theme.Motion.feedback)
                            context.timingFunction = Theme.Motion.curve
                            self?.addProjectButton.alphaValue = 0
                        }, completionHandler: nil)
                }
            }
            projectHeaderView.onMouseEnteredClosure = { [weak self] in
                if UserDefaultsManagement.buttonShow != "Hover" {
                    return
                }
                DispatchQueue.main.async {
                    NSAnimationContext.runAnimationGroup(
                        { context in
                            context.duration = Theme.Motion.duration(Theme.Motion.feedback)
                            context.timingFunction = Theme.Motion.curve
                            self?.addProjectButton.alphaValue = 1
                        }, completionHandler: nil)
                }
            }
        }
    }

    @IBOutlet var sidebarScrollView: NSScrollView!
    @IBOutlet var notesScrollView: NSScrollView!
    lazy var popover: NSPopover = {
        let popover = NSPopover()
        popover.behavior = .semitransient
        let content = ContentViewController()
        content.onSelectBacklink = { [weak popover] title in
            popover?.close()
            (NSApp.delegate as? AppDelegate)?.openGotoTarget(title)
        }
        popover.contentViewController = content
        popover.delegate = self
        return popover
    }()

    /// The editor pane when there is no note to show (an empty folder, the
    /// last note deleted, a search with no match): the bird and one line
    /// with the next step, instead of a blank page (maintainer 2026-11-06).
    /// `EditTextView.clear()` asks for it and `fill` takes it away.
    func updateEmptyEditArea() {
        let empty = notesTableView.noteList.isEmpty && EditTextView.note == nil
        if empty {
            // The editor scroll view and the preview are layer-backed and
            // added after this storyboard view, so without a layer of its own
            // it draws underneath them.
            emptyEditAreaView.wantsLayer = true
            emptyEditAreaView.layer?.zPosition = 10
            // The sidebar's bird in the hint's grey: the brand green stays
            // with the lockup, and the colour cardinal with the alerts.
            emptyEditAreaImage.image = NSImage(named: "emptyStateBird")
            emptyEditAreaImage.imageScaling = .scaleProportionallyUpOrDown
            emptyEditAreaImage.contentTintColor = Theme.Ink.tertiary
            emptyEditAreaImage.alphaValue = 1
            emptyEditAreaImage.frame = NSRect(x: 96, y: 112, width: 48, height: 48)
            emptyEditTitle.stringValue = search.stringValue.isEmpty ? I18n.str("Press ⌘N to create a note") : I18n.str("No results")
            emptyEditTitle.font = UserDefaultsManagement.emptyEditTitleFont
            emptyEditTitle.textColor = Theme.Ink.tertiary
            // The line sits 12pt under the bird rather than at the foot of the old 166pt artwork.
            for constraint in emptyEditAreaView.constraints
            where (constraint.firstItem as? NSView) === emptyEditTitle && constraint.firstAttribute == .centerY {
                constraint.constant = 30
            }
        }
        emptyEditAreaView.isHidden = !empty
    }

    // MARK: - Apply live UI preferences
    public func applyInterfacePreferences() {
        search.font = UserDefaultsManagement.searchFont
        titleLabel.font = UserDefaultsManagement.titleFont.titleBold()
        // The note's title in the ink every other title uses; the field's
        // default was pure black, and pure white in dark (2026-11-17).
        titleLabel.textColor = Theme.Ink.primary
        emptyEditTitle.font = UserDefaultsManagement.emptyEditTitleFont
        titleLabel.placeholderString = I18n.str("Enter title")

        storageOutlineView.reloadData()
        notesTableView.reloadData()

        setTableRowHeight()
        outline.pane.refreshText()
        storageOutlineView.needsDisplay = true
        notesTableView.needsDisplay = true
    }

    public func applyButtonVisibilityPreference() {
        let showOnHover = (UserDefaultsManagement.buttonShow == "Hover")
        titleBarAdditionalView?.alphaValue = showOnHover ? 0 : 1
        addProjectButton?.alphaValue = showOnHover ? 0 : 1
    }

    deinit {
        // Clean up scroll sync resources
        if let observer = splitScrollObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        previewUpdateTimer?.invalidate()
        if let observer = liveResizeObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = fontSetObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = pinsObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = folderOrderObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    /// A chosen face that was missing (TsangerJinKai02 picked before it is
    /// installed) takes over as soon as it is installed, without a restart or picking it
    /// again. Unrelated font installs change nothing and redraw nothing.
    private func observeChosenFontInstalls() {
        missingChosenFonts = FontCatalog.missingChosenFonts()
        fontSetObserver = NotificationCenter.default.addObserver(
            forName: NSFont.fontSetChangedNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let missing = FontCatalog.missingChosenFonts()
                let appeared = !self.missingChosenFonts.subtracting(missing).isEmpty
                self.missingChosenFonts = missing
                guard appeared else { return }
                // The list caches its fonts by the stored name, which an
                // install does not change, so drop them to pick up the face.
                NoteCellView.cachedListFonts = nil
                EditorSettings().applyChanges()
                self.applyInterfacePreferences()
            }
        }
    }

    override func viewDidLoad() {
        observeChosenFontInstalls()
        pinsObserver = NotificationCenter.default.addObserver(
            forName: .pinsChangedElsewhere, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateTable {} }
        }
        folderOrderObserver = NotificationCenter.default.addObserver(
            forName: .folderOrderChangedElsewhere, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.storageOutlineView.reloadSidebar() }
        }
        appContext.bind(viewController: self)
        // Shown by updateEmptyEditArea once the list turns out empty.
        emptyEditAreaView.isHidden = true
        configureShortcuts()
        configureDelegates()
        configureLayout()
        let hasStashedLaunchTarget: Bool
        if let appDelegate = NSApplication.shared.delegate as? AppDelegate,
            appDelegate.urls != nil || appDelegate.pendingHandoff != nil || appDelegate.isAwaitingHandoff
        {
            hasStashedLaunchTarget = true
        } else {
            hasStashedLaunchTarget = false
        }
        if !hasStashedLaunchTarget {
            configureNotesList()
        }
        configureEditor()
        updateToolbarButtonTints()

        // Pre-hide editor if starting in preview mode to avoid white flash
        // Pre-hide editor to avoid white flash/empty state during initial load
        editAreaScroll.alphaValue = 0
        titleLabel.alphaValue = 0

        // Async preload to avoid impacting startup performance
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            self.preloadWebView()
        }
        fsManager = FileSystemEventManager(storage: storage, delegate: self)
        fsManager?.start()
        WikilinkIndex.shared.rebuildFromAllNotes(in: storage)
        loadMoveMenu()
        cacheMenuItems()

        // Apply modern icons to menus
        noteMenu.applyMenuIcons()
        storageOutlineView.menu?.applyMenuIcons()

        updateSortMenuState()
        checkSidebarConstraint()
        checkTitlebarTopConstraint()
        searchQueue.maxConcurrentOperationCount = 1
        notesTableView.loadingQueue.maxConcurrentOperationCount = 1
        notesTableView.loadingQueue.qualityOfService = QualityOfService.userInteractive
    }

    /// Centralized method to update toolbar button tint colors based on current state
    func updateToolbarButtonTints() {
        let accent = Theme.accentColor
        let inactive = Theme.inactiveIconColor

        // Toolbar Buttons (Unified Grey in all modes unless active)
        applyToolbarButtonState(previewButton, isActive: sessionPreviewMode || sessionMagicPPTMode, activeTint: accent, inactiveTint: inactive)

        // Presentation
        applyToolbarButtonState(presentationButton, isActive: sessionPresentationMode || sessionMagicPPTMode, activeTint: accent, inactiveTint: inactive)

        // Split View: one mode lit at a time, so a preview
        // opened from split lights the eye and not both.
        toggleSplitButton?.image?.isTemplate = true
        applyToolbarButtonState(toggleSplitButton, isActive: sessionSplitMode && !sessionPreviewMode, activeTint: accent, inactiveTint: inactive)

        // Sidebar Toggle (Active when sidebar is hidden)
        let isSidebarHidden = sidebarWidth == 0
        toggleListButton?.image?.isTemplate = true
        applyToolbarButtonState(toggleListButton, isActive: isSidebarHidden, activeTint: accent, inactiveTint: inactive)

        // Format (Always inactive color)
        formatButton?.state = .off
        formatButton?.contentTintColor = inactive

        addProjectButton?.state = .off
        addProjectButton?.contentTintColor = Theme.sidebarActionColor
        for subview in notesListCustomView.subviews {
            if let btn = subview as? NSButton, btn.image?.name() == "newNote" {
                btn.image?.isTemplate = true
                btn.state = .off
                btn.contentTintColor = Theme.sidebarActionColor
            }
        }
    }

    func applyToolbarButtonState(_ button: NSButton?, isActive: Bool, activeTint: NSColor, inactiveTint: NSColor) {
        guard let button else { return }

        if Theme.usesModernSystemChrome {
            button.state = .off
            button.contentTintColor = isActive ? activeTint : inactiveTint
        } else {
            button.state = isActive ? .on : .off
            button.contentTintColor = isActive ? activeTint : inactiveTint
        }
    }

    // Handle webview performance impact from long-term inactivity
    override func viewDidDisappear() {
        super.viewDidDisappear()
        removeLiveResizeObserver()
        disablePreviewWorkItem?.cancel()
        if sessionPreviewMode {
            disablePreviewWorkItem = DispatchWorkItem { [weak self] in
                self?.needRestorePreview = true
                self?.disablePreview()
            }
            // Delay preview disable by 30 minutes
            DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(1800), execute: disablePreviewWorkItem!)
        } else {
            needRestorePreview = false
        }
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        disablePreviewWorkItem?.cancel()
        disablePreviewWorkItem = nil
        applyLegacySidebarWidthFixIfNeeded()
        sidebarSplitView?.layoutSubtreeIfNeeded()
        widenSidebarToMinimumIfNeeded()
    }

    override func viewDidAppear() {
        installLiveResizeObserverIfNeeded()
        // Safety check: If data loaded very quickly (before window was attached), the reveal call might have been missed.
        // If window is still invisible but we have data, reveal it now.
        if let window = view.window, window.alphaValue == 0, !notesTableView.noteList.isEmpty {
            if let wc = window.windowController as? MainWindowController {
                wc.revealWindowWhenReady()
            }
        }

        if sessionFullScreenMode {
            view.window?.toggleFullScreen(nil)
        }
        if didOpenLaunchTarget {
            didOpenLaunchTarget = false
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.view.layoutSubtreeIfNeeded()
                self.updateSidebarColumnWidth()
                self.checkSidebarConstraint()
                self.checkTitlebarTopConstraint()
            }
            return
        }
        // A link that launched the app runs once, after the normal restore:
        // the request is cleared as it is taken, so reopening the window
        // (Command-W, then the Dock) no longer repeats it.
        var pendingLink: (() -> Void)?
        if let appDelegate = NSApplication.shared.delegate as? AppDelegate {
            if let urls = appDelegate.urls {
                appDelegate.urls = nil
                appDelegate.openNotes(urls: urls)
                applyEditorModePreferenceChange()
                return
            }
            if let query = appDelegate.searchQuery {
                appDelegate.searchQuery = nil
                pendingLink = { appDelegate.search(query: query) }
            } else if appDelegate.newName != nil || appDelegate.newContent != nil {
                let name = appDelegate.newName ?? ""
                let content = appDelegate.newContent ?? ""
                appDelegate.newName = nil
                appDelegate.newContent = nil
                pendingLink = { appDelegate.create(name: name, content: content) }
            } else if let goto = appDelegate.pendingGoto {
                appDelegate.pendingGoto = nil
                pendingLink = { appDelegate.RouteMiaoYanGoto(goto) }
            }
            if appDelegate.pendingHandoff != nil || appDelegate.isAwaitingHandoff {
                applyEditorModePreferenceChange()
                return
            }
        }
        handleForAppMode()
        applyEditorModePreferenceChange()

        if sessionPreviewMode || needRestorePreview {
            needRestorePreview = false
            enablePreview()
        }
        pendingLink?()

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.view.layoutSubtreeIfNeeded()
            self.updateSidebarColumnWidth()
            self.checkSidebarConstraint()
            self.checkTitlebarTopConstraint()
        }
    }

    private func installLiveResizeObserverIfNeeded() {
        guard liveResizeObserver == nil, let window = view.window else { return }
        liveResizeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didEndLiveResizeNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleWindowDidEndLiveResize()
            }
        }
    }

    private func removeLiveResizeObserver() {
        if let observer = liveResizeObserver {
            NotificationCenter.default.removeObserver(observer)
            liveResizeObserver = nil
        }
        needsPreviewLayoutAfterLiveResize = false
    }

    func handleForAppMode() {
        if UserDefaultsManagement.isSingleMode {
            toastInSingleMode()
        } else if UserDefaultsManagement.isFirstLaunch {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                self.showSidebar("")
            }
            UserDefaultsManagement.isFirstLaunch = false
            UserDefaultsManagement.hasFixedInitialization = true
        } else {
            ensureInitialProjectSelection()
        }
    }

    private func applyLegacySidebarWidthFixIfNeeded() {
        guard !UserDefaultsManagement.hasFixedInitialization else { return }
        guard !UserDefaultsManagement.isFirstLaunch else { return }
        view.layoutSubtreeIfNeeded()
        sidebarSplitView?.layoutSubtreeIfNeeded()
        if sidebarWidth > 0 {
            // Re-apply sidebar visibility to enforce width constraints
            setSidebarVisible(true)
        }
        UserDefaultsManagement.hasFixedInitialization = true
    }

    // MARK: - Selection Management

    /// Ensures a note is selected when none is currently selected (unified auto-select logic)
    /// - Parameters:
    ///   - preferLastSelected: If true, tries to restore last selected note before falling back to first note
    ///   - preserveScrollPosition: If true, skips forcing the note list to scroll the selected row into view
    func ensureNoteSelection(preferLastSelected: Bool = false, preserveScrollPosition: Bool = false) {
        guard notesTableView.selectedRow == -1,
            !notesTableView.noteList.isEmpty,
            !UserDefaultsManagement.isSingleMode
        else {
            return
        }

        var targetIndex = 0
        var restoredLastSelection = false

        if preferLastSelected,
            let lastURL = UserDefaultsManagement.lastSelectedURL,
            let lastNote = storage.getBy(url: lastURL),
            let index = notesTableView.getIndex(lastNote)
        {
            targetIndex = index
            restoredLastSelection = true
        }

        let shouldEnsureVisibility = !restoredLastSelection && !preserveScrollPosition
        notesTableView.selectRow(
            targetIndex,
            ensureVisible: shouldEnsureVisibility,
            suppressSideEffects: restoredLastSelection
        )
        if restoredLastSelection {
            notesTableView.restoreScrollPosition(ensureSelectionVisible: false)
        }
    }

    func persistCurrentViewState() {
        guard !UserDefaultsManagement.isSingleMode else { return }
        if let sidebar = storageOutlineView {
            let selectedRow = sidebar.selectedRow
            // The Opened row is gone at the next launch, so it is not kept.
            if selectedRow >= 0, (sidebar.item(atRow: selectedRow) as? SidebarItem)?.type != .Opened {
                UserDefaultsManagement.lastProject = sidebar.rowIgnoringOpened(selectedRow)

                if let item = sidebar.item(atRow: selectedRow) as? SidebarItem {
                    UserDefaultsManagement.lastProjectPath = item.type == .Category ? item.project?.url.path : nil
                    UserDataService.instance.lastType = item.type.rawValue
                    UserDataService.instance.lastProject = item.project?.url
                    UserDataService.instance.lastName = item.name
                }
            }
        }

        // Save the currently displayed note URL
        // Check both EditTextView.note and table selection for robustness
        if let currentNote = EditTextView.note {
            UserDefaultsManagement.lastSelectedURL = currentNote.url
        } else if let selectedNote = notesTableView.getSelectedNote() {
            UserDefaultsManagement.lastSelectedURL = selectedNote.url
        }

        notesTableView.saveScrollPosition()
    }

    private func ensureInitialProjectSelection() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            // Skip if a project is already selected
            guard self.storageOutlineView.selectedRow == -1 else { return }

            var targetIndex: Int?

            // Try to find the project by URL first (more reliable after reordering)
            if let lastProjectURL = UserDataService.instance.lastProject,
                let items = self.storageOutlineView.sidebarItems
            {
                if let index = items.firstIndex(where: { ($0 as? SidebarItem)?.project?.url == lastProjectURL }) {
                    targetIndex = index
                }
            }

            // Fallback to index-based selection if URL matching fails
            if targetIndex == nil {
                let lastProjectIndex = UserDefaultsManagement.lastProject
                if let items = self.storageOutlineView.sidebarItems,
                    items.indices.contains(lastProjectIndex)
                {
                    targetIndex = lastProjectIndex
                } else if let items = self.storageOutlineView.sidebarItems, !items.isEmpty {
                    targetIndex = 0
                }
            }

            if let index = targetIndex {
                self.storageOutlineView.selectRowIndexes([index], byExtendingSelection: false)

                // Fix: Manually trigger delegate if view is hidden (suppressed notifications)
                // This ensures updateTable is called to populate the note list even in Focus Mode
                if self.storageOutlineView.isHidden || self.storageOutlineView.frame.width == 0 {
                    self.storageOutlineView.outlineViewSelectionDidChange(
                        Notification(name: NSOutlineView.selectionDidChangeNotification, object: self.storageOutlineView)
                    )
                }
            }
        }
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        // Early return if outlets not yet initialized (prevents crash during app launch/accessibility checks)
        guard notesTableView != nil, storageOutlineView != nil, editArea != nil else {
            // Most main-menu items target the stand-in ViewController in the
            // storyboard's Application scene, whose outlets are always nil, so
            // this guard used to enable every one of them: Command-N during a
            // presentation, Rename and Delete with nothing selected. The window's
            // own controller decides instead.
            if let main = ViewController.shared(), main !== self, main.notesTableView != nil {
                return main.validateMenuItem(menuItem)
            }
            return true
        }

        if menuItem.action == #selector(openInTerminal(_:)) {
            if let si = getSidebarItem(), si.isTrash() { return false }
            // Enable when a valid sidebar project is selected (covers single-mode and
            // Finder-open flows where storageUrl may be nil but a project path exists)
            if let si = getSidebarItem(), !si.isTrash(), si.project != nil { return true }
            return UserDefaultsManagement.storageUrl != nil
        }

        if menuItem.action == #selector(exportMiaoYanPPT(_:)) {
            return isMiaoYanPPT(needToast: false)
        }

        if menuItem.action == #selector(toggleMagicPPT(_:)) {
            return notesTableView.selectedRow != -1
        }

        if menuItem.action == #selector(toggleTOC(_:)) {
            // Slides have none (the reveal.js template has no TOC).
            return !sessionMagicPPTMode
        }

        let canUseMenu = UserDefaultsManagement.canUseMenu
        if let title = menuItem.menu?.identifier?.rawValue {
            switch title {
            case "miaoyanMenu":
                if menuItem.identifier?.rawValue == "cleanAttachmentsMenu" {
                    return canUseMenu
                }
            case "fileMenu":
                if menuItem.action == #selector(closeSingleMode(_:))
                    || menuItem.identifier?.rawValue == "fileMenu.closeSingleMode"
                {
                    return canUseMenu && UserDefaultsManagement.isSingleMode
                }
                if ["fileMenu.new", "fileMenu.searchAndCreate", "fileMenu.quickOpen", "fileMenu.open", "fileMenu.openRecent", "fileMenu.import"].contains(menuItem.identifier?.rawValue) {
                    return canUseMenu
                }
                if notesTableView.selectedRow == -1 {
                    return false
                }
            case "folderMenu":
                if ["folderMenu.newFolder", "folderMenu.showInFinder", "folderMenu.renameFolder"].contains(menuItem.identifier?.rawValue) {
                    return canUseMenu
                }
                guard let p = getSidebarProject(), !p.isTrash else {
                    return false
                }
            case "findMenu":
                // Not gated on canUseMenu: Command-F searches the preview during
                // a presentation, so the menu items stay usable there too.
                if ["findMenu.find", "findMenu.findAndReplace", "findMenu.next", "findMenu.prev"].contains(menuItem.identifier?.rawValue), notesTableView.selectedRow > -1 {
                    return true
                }
                let isPreviewSearchVisible = editArea.markdownView?.isSearchBarVisible ?? false
                return editArea.isSearchBarVisible || isPreviewSearchVisible || editArea.hasFocus()
            default:
                break
            }
        }
        return true
    }

    // swiftlint:disable:next cyclomatic_complexity
    private func configureLayout() {
        guard let parent = formatButton?.superview else { return }

        // Adjust parent width to accommodate new buttons
        for constraint in parent.constraints {
            if constraint.firstAttribute == .width && constraint.constant == 140 {
                constraint.constant = 200
                break
            }
        }

        formatButton.toolTip = I18n.str("Format")
        previewButton.toolTip = I18n.str("Toggle Preview")
        presentationButton.toolTip = I18n.str("Presentation")
        // Image-only buttons: VoiceOver read each of them as just "button".
        formatButton.setAccessibilityLabel(formatButton.toolTip)
        previewButton.setAccessibilityLabel(previewButton.toolTip)
        presentationButton.setAccessibilityLabel(presentationButton.toolTip)
        toggleListButton?.setAccessibilityLabel(I18n.str("Toggle Note List"))
        toggleSplitButton?.setAccessibilityLabel(I18n.str("Toggle Split View"))
        addProjectButton?.toolTip = I18n.str("New Folder")
        addProjectButton?.setAccessibilityLabel(I18n.str("New Folder"))
        if let newNoteButton = search?.superview?.subviews.compactMap({ $0 as? NSButton })
            .first(where: { $0.action == #selector(fileMenuNewNote(_:)) })
        {
            newNoteButton.toolTip = I18n.str("New")
            newNoteButton.setAccessibilityLabel(I18n.str("New"))
        }

        // Unify button sizes and let newer systems render their own chrome.
        let toolbarButtons = [formatButton, previewButton, presentationButton, toggleListButton, toggleSplitButton].compactMap { $0 }
        for btn in toolbarButtons {
            // The storyboard gives Preview and Presentation a cell that draws
            // its image by state (changeContents, lightByContents), which
            // ignores contentTintColor: the eye stayed grey in preview.
            btn.setButtonType(.momentaryPushIn)
            btn.contentTintColor = .secondaryLabelColor
            Theme.configureChromeIconButton(btn)

            for constraint in btn.constraints {
                if constraint.firstAttribute == .width {
                    constraint.constant = 20
                } else if constraint.firstAttribute == .height {
                    constraint.constant = 20
                }
            }
        }

        // Set custom icons and Initial Tint State (Must be done AFTER generic styling)
        if let image = NSImage(named: "icon_format") {
            image.isTemplate = true
            formatButton.image = image
        }
        if let image = NSImage(named: "icon_preview") {
            image.isTemplate = true
            previewButton.image = image
            applyToolbarButtonState(previewButton, isActive: sessionPreviewMode, activeTint: Theme.accentColor, inactiveTint: Theme.inactiveIconColor)
        }
        if let image = NSImage(named: "icon_presentation") {
            image.isTemplate = true
            presentationButton.image = image
            applyToolbarButtonState(presentationButton, isActive: sessionPresentationMode, activeTint: Theme.accentColor, inactiveTint: Theme.inactiveIconColor)
        }

        // Create toggleSplitButton first (relative to formatButton to avoid overlap)
        if toggleSplitButton == nil {
            let button = NSButton()
            button.translatesAutoresizingMaskIntoConstraints = false
            button.bezelStyle = .texturedRounded
            button.isBordered = false

            // Use custom icon (Static split icon for both states per user request)
            if let image = NSImage(named: "icon_editor_split") {
                image.isTemplate = true
                button.image = image
            }

            button.target = self
            button.action = #selector(toggleSplitMode(_:))
            button.contentTintColor = .secondaryLabelColor
            button.toolTip = I18n.str("Toggle Split Mode")
            Theme.configureChromeIconButton(button)

            toggleSplitButton = button
        }

        // Create toggleListButton first (leftmost position)
        if toggleListButton == nil {
            let listButton = NSButton()
            listButton.translatesAutoresizingMaskIntoConstraints = false
            listButton.bezelStyle = .texturedRounded
            listButton.isBordered = false
            listButton.imagePosition = .imageOnly

            // Use custom icon
            if let image = NSImage(named: "icon_sidebar_left") {
                image.isTemplate = true
                listButton.image = image
            }

            listButton.target = self
            listButton.action = #selector(toggleLayoutCycle(_:))
            listButton.contentTintColor = .secondaryLabelColor
            listButton.toolTip = I18n.str("Toggle Note List")
            Theme.configureChromeIconButton(listButton)

            parent.addSubview(listButton)
            listButton.wantsLayer = true
            listButton.layer?.zPosition = 100

            // Position: align to parent leading edge with proper spacing
            NSLayoutConstraint.activate([
                listButton.centerYAnchor.constraint(equalTo: formatButton.centerYAnchor),
                listButton.leadingAnchor.constraint(equalTo: parent.leadingAnchor, constant: 8),
                listButton.widthAnchor.constraint(equalToConstant: 20),
                listButton.heightAnchor.constraint(equalToConstant: 20),
            ])
            toggleListButton = listButton
        }

        // Setup constraints for toggleSplitButton after both buttons are created
        if let splitButton = toggleSplitButton, let listButton = toggleListButton {
            parent.addSubview(splitButton)

            // Ensure splitButton also has 20x20 constraints if they weren't set in the loop above
            // (The loop above might have run before toggleSplitButton was assigned to the property)
            NSLayoutConstraint.activate([
                splitButton.widthAnchor.constraint(equalToConstant: 20),
                splitButton.heightAnchor.constraint(equalToConstant: 20),
            ])

            // Recommended Order: List -> Format -> Split -> Preview -> Presentation

            // Clear existing horizontal constraints for all buttons
            let allButtons = [listButton, formatButton, splitButton, previewButton, presentationButton]
            for btn in allButtons {
                guard let btn = btn else { continue }
                for constraint in parent.constraints {
                    if let target = constraint.firstItem as? NSButton, target == btn {
                        if constraint.firstAttribute == .leading || constraint.firstAttribute == .trailing {
                            constraint.isActive = false
                        }
                    }
                    if let target = constraint.secondItem as? NSButton, target == btn {
                        if constraint.firstAttribute == .leading || constraint.firstAttribute == .trailing {
                            constraint.isActive = false
                        }
                    }
                }
            }

            // Align from Right (Trailing) to match Text Content Alignment
            // Margin = 24 (Matches default textContainerInset width)
            // Gap = 12 (6, then 8, then 12: the maintainer's pick of 10, 12 and
            // 14 rendered in the window, 2026-11-17)

            let gap: CGFloat = 12
            // 5. Presentation (Rightmost)
            NSLayoutConstraint.activate([
                presentationButton.centerYAnchor.constraint(equalTo: formatButton.centerYAnchor),
                presentationButton.trailingAnchor.constraint(equalTo: parent.trailingAnchor, constant: -24),
            ])

            // 4. Preview
            NSLayoutConstraint.activate([
                previewButton.centerYAnchor.constraint(equalTo: formatButton.centerYAnchor),
                previewButton.trailingAnchor.constraint(equalTo: presentationButton.leadingAnchor, constant: -gap),
                previewButton.widthAnchor.constraint(equalToConstant: 20),
                previewButton.heightAnchor.constraint(equalToConstant: 20),
            ])

            // 3. Split
            NSLayoutConstraint.activate([
                splitButton.centerYAnchor.constraint(equalTo: formatButton.centerYAnchor),
                splitButton.trailingAnchor.constraint(equalTo: previewButton.leadingAnchor, constant: -gap),
                splitButton.widthAnchor.constraint(equalToConstant: 20),
                splitButton.heightAnchor.constraint(equalToConstant: 20),
            ])

            // 2. Format
            NSLayoutConstraint.activate([
                formatButton.trailingAnchor.constraint(equalTo: splitButton.leadingAnchor, constant: -gap)
            ])

            // 1. List (Leftmost)
            NSLayoutConstraint.activate([
                listButton.trailingAnchor.constraint(equalTo: formatButton.leadingAnchor, constant: -gap),
                listButton.widthAnchor.constraint(equalToConstant: 20),
                listButton.heightAnchor.constraint(equalToConstant: 20),
            ])
        }

        // Finalize Sidebar Action Buttons (New Note & Add Project) sizes to 20x20
        addProjectButton.imageScaling = .scaleProportionallyUpOrDown
        Theme.configureChromeIconButton(addProjectButton)
        for constraint in addProjectButton.constraints {
            if constraint.firstAttribute == .width || constraint.firstAttribute == .height {
                constraint.constant = 20
            }
        }

        for subview in notesListCustomView.subviews {
            if let btn = subview as? NSButton, btn.image?.name() == "newNote" {
                btn.imageScaling = .scaleProportionallyUpOrDown
                Theme.configureChromeIconButton(btn)
                for constraint in btn.constraints {
                    if constraint.firstAttribute == .width || constraint.firstAttribute == .height {
                        constraint.constant = 20
                    }
                }
            }
        }

        titleLabel.isHidden = true
        updateTitle(newTitle: "")
        DispatchQueue.main.async {
            self.editArea.updateTextContainerInset()
        }
        editArea.isEditable = false
        editArea.layoutManager?.defaultAttachmentScaling = .scaleProportionallyDown
        search.font = UserDefaultsManagement.searchFont
        editArea.defaultParagraphStyle = NSTextStorage.getParagraphStyle()
        var typingAttrs: [NSAttributedString.Key: Any] = [
            .font: UserDefaultsManagement.noteFont!,
            .paragraphStyle: NSTextStorage.getParagraphStyle(),
        ]
        // Add letter spacing if enabled
        if UserDefaultsManagement.editorLetterSpacing != 0 {
            typingAttrs[.kern] = UserDefaultsManagement.editorLetterSpacing
        }
        editArea.typingAttributes = typingAttrs
        titleLabel.font = UserDefaultsManagement.titleFont.titleBold()
        // The note's title in the ink every other title uses; the field's
        // default was pure black, and pure white in dark (2026-11-17).
        titleLabel.textColor = Theme.Ink.primary
        setTableRowHeight()
        // Set up delegate and data source before loading data
        storageOutlineView.delegate = storageOutlineView
        storageOutlineView.dataSource = storageOutlineView
        storageOutlineView.sidebarItems = Sidebar().getList()
        storageOutlineView.reloadData()
        storageOutlineView.selectionHighlightStyle = .none
        // Ensure proper display after data is set
        storageOutlineView.needsDisplay = true
        resumeColumnAutosave()
        // Assign an autosave name so the sidebar outline view keeps its expansion state
        storageOutlineView.autosaveExpandedItems = true
        storageOutlineView.autosaveName = "SidebarOutlineView"
        OverlayScrollers.apply(to: notesScrollView)
        notesScrollView.hasHorizontalScroller = false
        notesScrollView.horizontalScrollElasticity = .none
        OverlayScrollers.apply(to: sidebarScrollView)
        sidebarScrollView.horizontalScroller = .none
        sidebarScrollView.hasHorizontalScroller = false
        sidebarScrollView.autohidesScrollers = true
        // Match notesScrollView: the sidebar is left-aligned and must never
        // scroll sideways. Without this the column width drifting wider than
        // the pane (seen intermittently after a light/dark switch) lets the
        // content rubber-band horizontally.
        sidebarScrollView.horizontalScrollElasticity = .none
        // Keep the sidebar column width in sync with its parent view
        if let column = storageOutlineView.tableColumns.first {
            column.resizingMask = .autoresizingMask
            column.minWidth = 50
            column.maxWidth = 1000
        }
        // Prevent horizontal scrolling in notes list during live resize
        notesTableView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        if let column = notesTableView.tableColumns.first {
            column.resizingMask = .autoresizingMask
        }
        // Configure split view for editor content
        configureEditorContentSplitView()
        ensurePanelsVisibleAtStartup()
        applyModernChromeStyling()
    }

    func applyModernChromeStyling() {
        view.applyMiaoYanPaneBackground()
        notesListCustomView.applyMiaoYanPaneBackground()
        outlineHeader.applyMiaoYanPaneBackground()
        projectHeaderView.applyMiaoYanPaneBackground()

        // The sidebar's own paper comes from StorageView behind it. The
        // outline runs 8pt up under the header, over the brand row's empty
        // top, and stays clear so the new-folder button there shows. The
        // header cannot simply sit above the outline: in that order AppKit
        // drew no sidebar rows at all (2026-11-04).
        storageOutlineView.backgroundColor = .clear
        notesTableView.backgroundColor = Theme.paneBackgroundColor

        [sidebarScrollView, notesScrollView].forEach { scrollView in
            scrollView?.drawsBackground = false
            scrollView?.contentView.drawsBackground = false
            scrollView?.contentView.backgroundColor = .clear
        }

        titleLabel.drawsBackground = false
        titleLabel.backgroundColor = .clear
        if let cell = titleLabel.cell as? NSTextFieldCell {
            cell.drawsBackground = false
            cell.backgroundColor = .clear
        }

        [formatButton, previewButton, presentationButton, toggleListButton, toggleSplitButton, addProjectButton].forEach {
            Theme.configureChromeIconButton($0)
        }
        for subview in notesListCustomView.subviews {
            if let button = subview as? NSButton {
                Theme.configureChromeIconButton(button)
            }
        }
        updateToolbarButtonTints()

        (sidebarSplitView as? ThemedSplitView)?.applyDividerColor()
        splitView.applyDividerColor()
    }

    private func configureEditorContentSplitView() {
        guard let editAreaScrollParent = editAreaScroll.superview else { return }

        // Create EditorContentSplitView with proper frame
        let splitViewFrame = editAreaScroll.frame
        let contentSplitView = EditorContentSplitView(frame: splitViewFrame)
        contentSplitView.delegate = contentSplitView
        contentSplitView.autoresizingMask = [.width, .height]

        // Create preview container scroll view with same frame as editor.
        // MPreviewView (WKWebView) is pinned to previewScroll.bounds and draws
        // its own WebKit scrollbar; keeping AppKit scrollers off avoids a
        // spurious full-height NSScroller flashing on preview switches or resizes.
        let previewScroll = EditorScrollView(frame: splitViewFrame)
        previewScroll.autoresizingMask = [.width, .height]
        previewScroll.hasVerticalScroller = false
        previewScroll.hasHorizontalScroller = false
        previewScroll.autohidesScrollers = true
        previewScroll.drawsBackground = false
        OverlayScrollers.apply(to: previewScroll)

        // Remove storyboard min-width constraint so split panes can evenly share space
        let minWidthConstraints = editAreaScroll.constraints.filter {
            $0.identifier == "1Ss-OK-0sm" || ($0.firstAttribute == .width && $0.relation == .greaterThanOrEqual && $0.secondItem == nil)
        }
        NSLayoutConstraint.deactivate(minWidthConstraints)

        // Replace editAreaScroll in hierarchy
        editAreaScroll.removeFromSuperview()
        editAreaScrollParent.addSubview(contentSplitView)

        // Pin split view to fill the editor container so both panes get real frames
        contentSplitView.translatesAutoresizingMaskIntoConstraints = false
        let topAnchor = titleBarView?.bottomAnchor ?? editAreaScrollParent.topAnchor
        NSLayoutConstraint.activate([
            contentSplitView.leadingAnchor.constraint(equalTo: editAreaScrollParent.leadingAnchor),
            contentSplitView.topAnchor.constraint(equalTo: topAnchor),
            contentSplitView.bottomAnchor.constraint(equalTo: editAreaScrollParent.bottomAnchor),
        ])

        // Reset editAreaScroll frame and autoresizing
        editAreaScroll.frame = splitViewFrame
        editAreaScroll.autoresizingMask = [.width, .height]

        // Add both scroll views to split view using addArrangedSubview (required for NSSplitView)
        contentSplitView.addArrangedSubview(editAreaScroll)
        contentSplitView.addArrangedSubview(previewScroll)
        previewScroll.isHidden = true

        // Store references
        self.editorContentSplitView = contentSplitView
        self.previewScrollView = previewScroll

        contentSplitView.onResize = { [weak self] in
            self?.handleEditorContentResize()
        }
        contentSplitView.onDisplayMode = { [weak self] mode in
            self?.editArea.isBesidePreview = mode == .sideBySide
            self?.outline.refresh()
            self?.checkTitlebarTopConstraint()
        }
        outline.install(beside: contentSplitView, titleBar: titleBarView, emptyView: emptyEditAreaView, in: editAreaScrollParent)

        // Set initial mode to editor only
        contentSplitView.setDisplayMode(.editorOnly, animated: false)
    }

    func flushBeforeStorageSwitch() {
        if let activeNote = EditTextView.note, shouldUseEditorTextContent {
            editArea.saveTextStorageContent(to: activeNote)
        }
        storage.flushPendingSaves()
    }

    func openSingleLocation(_ url: URL) {
        let started = url.startAccessingSecurityScopedResource()
        defer { if started { url.stopAccessingSecurityScopedResource() } }
        if let libraryPath = UserDefaultsManagement.storageUrl?.resolvingSymlinksInPath().path,
            url.resolvingSymlinksInPath().path == libraryPath
        {
            if UserDefaultsManagement.isSingleMode {
                exitSingleMode()
            }
            return
        }
        let siblings = AppDelegate.siblingNoteFiles(of: url)
        UserDefaultsManagement.beginSingleMode(for: url)
        reloadForSingleMode(originalFileURL: url, siblingFiles: siblings)
        toastInSingleMode()
    }

    func reloadForSingleMode(originalFileURL: URL? = nil, siblingFiles: [URL]? = nil) {
        // A controller without its window (the storyboard's menu stand-in)
        // has nothing to reload, and its nil outlets used to trap here (#572).
        guard storageOutlineView != nil, notesTableView != nil else { return }
        flushBeforeStorageSwitch()
        searchQueue.cancelAllOperations()
        search?.stringValue = ""
        editArea?.clear()
        storage.reconfigureForSingleMode(originalFileURL: originalFileURL, siblingFiles: siblingFiles)
        finishStorageSwitch()
    }

    /// Leaves external folder/file mode in place without restarting the app.
    func exitSingleMode() {
        guard storageOutlineView != nil, notesTableView != nil, UserDefaultsManagement.isSingleMode else { return }
        flushBeforeStorageSwitch()
        searchQueue.cancelAllOperations()
        search?.stringValue = ""
        editArea?.clear()
        UserDefaultsManagement.clearSingleMode()
        storage.reconfigureForLibrary()
        finishStorageSwitch()
    }

    private func finishStorageSwitch() {
        if sessionMagicPPTMode {
            disableMiaoYanPPT()
        } else if sessionPresentationMode {
            disablePresentation()
        }
        if popover.isShown {
            popover.close()
        }
        UserDataService.instance.resetLastSidebar()
        WikilinkIndex.shared.rebuildFromAllNotes(in: storage)
        storageOutlineView.sidebarItems = Sidebar().getList()
        storageOutlineView.reloadData()
        storageOutlineView.deselectAll(nil)
        fsManager?.restart()
        configureNotesList()
    }

    func configureNotesList() {
        UserDefaultsManagement.migrateLegacySidebarRow()
        var lastSidebarItem = UserDefaultsManagement.lastProject
        var shouldSelectSidebarItem = true
        var targetProject: Project?
        var targetSidebarItem: SidebarItem?
        let singleModeUrl =
            UserDefaultsManagement.singleModeURL
            ?? URL(fileURLWithPath: UserDefaultsManagement.singleModePath).resolvingSymlinksInPath()
        let isSingleModeDirectory =
            UserDefaultsManagement.isSingleMode && FileManager.default.directoryExists(atUrl: singleModeUrl)

        if isSingleModeDirectory,
            let items = storageOutlineView.sidebarItems,
            let allIndex = items.firstIndex(where: { ($0 as? SidebarItem)?.type == .All })
        {
            lastSidebarItem = allIndex
            targetSidebarItem = items[allIndex] as? SidebarItem
        }

        // Issue #455: In Single Mode, we must find the correct project containing the file
        if UserDefaultsManagement.isSingleMode, !isSingleModeDirectory {
            let items = storageOutlineView.sidebarItems
            let allIndex = items?.firstIndex(where: { ($0 as? SidebarItem)?.type == .All })
            if let project = storage.getProjectBy(url: singleModeUrl) {
                targetProject = project

                if let items,
                    let index = items.firstIndex(where: { ($0 as? SidebarItem)?.project == project })
                {
                    lastSidebarItem = index
                    targetSidebarItem = items[index] as? SidebarItem
                } else if let items, let allIndex {
                    // The root directory is not listed as a Category row; highlight All Notes.
                    lastSidebarItem = allIndex
                    targetSidebarItem = items[allIndex] as? SidebarItem
                } else {
                    shouldSelectSidebarItem = false
                }
            } else if let items, let allIndex {
                lastSidebarItem = allIndex
                targetSidebarItem = items[allIndex] as? SidebarItem
            } else {
                lastSidebarItem = 0
            }
        }

        // A folder is restored by path, expanding the folders above it, so a
        // subfolder comes back and a reordered sidebar does not shift it.
        if targetSidebarItem == nil, targetProject == nil, !UserDefaultsManagement.isSingleMode,
            let path = UserDefaultsManagement.lastProjectPath,
            let row = storageOutlineView.revealRow(forProjectPath: path),
            let item = storageOutlineView.item(atRow: row) as? SidebarItem
        {
            targetSidebarItem = item
            lastSidebarItem = row
        }

        if targetSidebarItem == nil,
            targetProject == nil,
            let items = storageOutlineView.sidebarItems,
            items.indices.contains(lastSidebarItem)
        {
            targetSidebarItem = items[lastSidebarItem] as? SidebarItem
            // Row 0 meant All Notes before the brand row took it.
            if targetSidebarItem?.isSelectable() == false,
                let allIndex = items.firstIndex(where: { ($0 as? SidebarItem)?.type == .All })
            {
                lastSidebarItem = allIndex
                targetSidebarItem = items[allIndex] as? SidebarItem
            }
        }

        var projects = targetProject.map { [$0] }
        if projects == nil, let project = targetSidebarItem?.project {
            projects = [project]
        }

        updateTable(sidebarItem: targetSidebarItem, projects: projects) {
            // Set sidebar selection after table update to properly trigger selection change
            if shouldSelectSidebarItem,
                (0..<self.storageOutlineView.numberOfRows).contains(lastSidebarItem)
            {
                // Use a small delay to ensure table is fully loaded before selection
                let capturedSidebarItem = lastSidebarItem
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    // Prevent overwriting user selection if they have already switched projects
                    if self.storageOutlineView.selectedRow != -1 && self.storageOutlineView.selectedRow != capturedSidebarItem {
                        return
                    }

                    // If we are already on the correct item, do nothing.
                    // Setting skipSidebarSelection = true here would be a bug because selectRowIndexes won't trigger
                    // the delegate if the selection doesn't change, leaving the flag stuck at true.
                    if self.storageOutlineView.selectedRow == capturedSidebarItem {
                        return
                    }

                    UserDataService.instance.skipSidebarSelection = true
                    self.storageOutlineView.selectRowIndexes([capturedSidebarItem], byExtendingSelection: false)
                }
            }
            if UserDefaultsManagement.isSingleMode {
                self.showSidebar("")
                self.selectSingleModeNote(for: singleModeUrl)
            } else if self.notesTableView.selectedRow == -1, !self.notesTableView.noteList.isEmpty {
                self.ensureNoteSelection(preferLastSelected: true)
            }

            self.storageOutlineView.isLaunch = false

            // Trigger window fade-in now that data is loaded and initial Note is selected
            if let windowController = self.view.window?.windowController as? MainWindowController {
                windowController.revealWindowWhenReady()
            }
        }
    }

    private func configureEditor() {
        editArea.usesFindBar = false
        editArea.isIncrementalSearchingEnabled = true
        editArea.isAutomaticLinkDetectionEnabled = false
        editArea.isAutomaticQuoteSubstitutionEnabled = false
        editArea.isAutomaticDataDetectionEnabled = false
        editArea.isAutomaticTextReplacementEnabled = false
        editArea.isAutomaticDashSubstitutionEnabled = false
        editArea.textStorage?.delegate = editArea.textStorage
        editArea.followWidthForTables()
        editArea?.linkTextAttributes = [
            .foregroundColor: Theme.highlightColor
        ]
        editArea.viewDelegate = self
    }

    private func configureShortcuts() {
        KeyboardShortcuts.onKeyUp(for: .activateWindow) { [self] in
            activeShortcut()
        }
        NSEvent.addLocalMonitorForEvents(matching: NSEvent.EventTypeMask.keyDown) { event in
            guard event.window === self.view.window else { return event }
            let responder = NSApp.mainWindow?.firstResponder
            let fromList = responder is NotesTableView || responder is SidebarProjectView
            let passThrough = self.handleKeyDown(with: event)
            // Handled keys still pass on (#491: swallowing them broke Command-C
            // on macOS Tahoe). Return from the list or sidebar is the exception:
            // it has just moved focus, and delivering it to the new first
            // responder would type a newline into the note.
            if !passThrough, event.keyCode == kVK_Return, fromList {
                return nil
            }
            return event
        }
    }

    private func configureDelegates() {
        editArea.delegate = self
        search.vcDelegate = self
        search.delegate = search
        search.tagStrip.install(under: search, above: notesScrollView)
        search.tagStrip.onChoose = { [weak self] in self?.search.choose(tag: $0) }
        sidebarSplitView.delegate = self
        storageOutlineView.viewDelegate = self
    }

    /// Files opened from Finder show beside the library instead of
    /// replacing it: one outside the library goes under Opened, one inside it
    /// opens in All Notes. The last of them is selected.
    func openFromFinder(_ urls: [URL]) {
        guard storageOutlineView != nil, notesTableView != nil else { return }
        var target: Note?
        for url in urls {
            if let note = storage.openFromFinder(url) { target = note }
        }
        guard let note = target else {
            if storageOutlineView.isLaunch {
                configureNotesList()
            }
            return
        }
        storageOutlineView.reloadSidebar()

        let type: SidebarItemType = note.project.isExternal ? .Opened : .All
        guard let row = storageOutlineView.rowForSidebarSelection(type: type, projectURL: nil, name: nil),
            let item = storageOutlineView.item(atRow: row) as? SidebarItem
        else { return }
        if storageOutlineView.selectedRow != row {
            UserDataService.instance.skipSidebarSelection = true
            storageOutlineView.selectRowIndexes([row], byExtendingSelection: false)
        }
        search.stringValue = ""
        updateTable(sidebarItem: item, suppressAutoSelection: true) { [weak self] in
            // The sidebar's handler resets the flag; when its redundant-
            // selection check returns first, nothing else would.
            UserDataService.instance.skipSidebarSelection = false
            guard let self else { return }
            // A launch by a double-clicked file skips configureNotesList,
            // which otherwise ends the launch state and shows the window.
            let opensAtLaunch = self.storageOutlineView.isLaunch
            if opensAtLaunch {
                self.storageOutlineView.isLaunch = false
                (self.view.window?.windowController as? MainWindowController)?.revealWindowWhenReady()
            }
            guard let index = self.notesTableView.getIndex(note) else { return }
            self.notesTableView.selectForExplicitFill(index)
            self.notesTableView.scrollRowToVisible(row: index, animated: false)
            self.editArea.fill(note: note, options: .silent)
            self.revealEditor()
            // viewDidAppear returns before it restores the saved preview for
            // such a launch, so the body stayed blank until preview was
            // toggled twice (#584). The file is selected now, so the preview
            // shows it rather than the last note.
            if opensAtLaunch, self.sessionPreviewMode {
                self.enablePreview()
            }
            self.requestOpenedFolderAccess(for: note)
        }
    }

    /// Folders whose access was declined this run, so reopening a file from
    /// them does not ask again.
    private var declinedOpenedFolders = Set<String>()

    /// The App Store build is sandboxed and may read only the file Finder
    /// opened, so images beside it came out as broken icons (#582). An open
    /// panel on the note's folder is the one way the user can grant the
    /// rest; it shows only when the note has local images the app cannot
    /// read, never in the GitHub build.
    private func requestOpenedFolderAccess(for note: Note) {
        storage.askToReadFolder(
            of: note, in: view.window, declined: declinedOpenedFolders,
            declinedFolder: { [weak self] in self?.declinedOpenedFolders.insert($0) },
            granted: { [weak self] in self?.refillEditArea(previewOnly: true, keepPreviewPage: true) })
    }

    private func selectSingleModeNote(for url: URL) {
        if !FileManager.default.directoryExists(atUrl: url) {
            guard let note = storage.getBy(url: url) else { return }
            DispatchQueue.main.async {
                guard let index = self.notesTableView.getIndex(note) else { return }
                self.notesTableView.selectForExplicitFill(index)
                self.notesTableView.scrollRowToVisible(row: index, animated: false)
                self.editArea.fill(note: note, options: .silent)
                self.revealEditor()
            }
        } else {
            DispatchQueue.main.async {
                if let firstNote = self.notesTableView.noteList.first {
                    self.notesTableView.selectForExplicitFill(0)
                    self.notesTableView.scrollRowToVisible(row: 0, animated: false)
                    self.editArea.fill(note: firstNote, options: .silent)
                } else {
                    self.updateEmptyEditArea()
                }
                self.revealEditor()
            }
        }
    }

    // MARK: - Actions
    // MARK: - Sidebar Layout Manager
    var selectRowTimer = Timer()
    // MARK: Share Service
    public static func shared() -> ViewController? {
        guard let delegate = NSApplication.shared.delegate as? AppDelegate else {
            return nil
        }
        return delegate.mainWindowController?.window?.contentViewController as? ViewController
    }

    // MARK: - NSTextViewDelegate
    func commitMarkedTextIfNeeded(from textView: EditTextView) {
        guard textView == editArea,
            !textView.isActivelyComposingIME,
            let note = EditTextView.note,
            textView.storageNote === note,
            textView.string != note.content.string
        else { return }
        persistEditedBuffer(from: textView, to: note)
    }

    func textDidChange(_ notification: Notification) {
        guard let textView = notification.object as? EditTextView,
            let note = EditTextView.note,
            textView == editArea
        else { return }

        // Do not persist or debounce uncommitted IME composition (e.g. Pinyin
        // letters before candidate selection).
        guard !textView.isActivelyComposingIME else { return }

        // Tripwire: the buffer being edited must belong to the note we are
        // about to persist. The pre-#543 version of this guard compared
        // EditTextView.note against itself and could never fire; comparing
        // against the storage owner catches a real desync (preview-family
        // modes move EditTextView.note without refilling textStorage).
        guard textView.storageNote === note else {
            let mismatch = NSError(
                domain: "com.tw93.miaoyan.race",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "textStorage owner drift in textDidChange"])
            AppDelegate.trackError(mismatch, context: "ViewController.textDidChange.ownerGuard")
            return
        }

        persistEditedBuffer(from: textView, to: note)
    }

    /// An edit belongs to the note whose text it is in. Asked through the
    /// window, a task ticked behind a preview went to the list's undo, and
    /// Command-Z made it again in whatever note was open by then.
    func undoManager(for view: NSTextView) -> UndoManager? {
        guard let editor = view as? EditTextView, editor.isEditable, let note = editor.storageNote else { return view.window?.undoManager }
        return note.undoManager
    }

    private func persistEditedBuffer(from textView: EditTextView, to note: Note) {
        invalidateEditorLineCache()

        // Block FS events so the debounced disk write does not trigger
        // reloadNote, which would overwrite in-progress editor content
        // (especially destructive during Chinese IME composition).
        blockFSUpdates()

        // Performance: use debounced save instead of immediate file I/O
        editArea.saveTextStorageContent(to: note)
        note.save(content: note.content)

        // Performance optimization: use lightweight updateContent with adaptive debounce
        // A task ticked on the page is already drawn there.
        if sessionPreviewMode || sessionMagicPPTMode, !textView.isTickedFromPage {
            previewUpdateTimer?.invalidate()

            // Adaptive debounce: longer delay for longer documents to reduce Markdown parsing overhead
            let lineCount = note.content.string.utf8.reduce(1) { $1 == 10 ? $0 + 1 : $0 }
            let debounceInterval: TimeInterval = {
                if lineCount < 500 {
                    return 0.3  // Short documents: 300ms
                } else if lineCount < 1500 {
                    return 0.6  // Medium documents: 600ms
                } else {
                    return 1.0  // Long documents: 1000ms (ramfs.md falls here)
                }
            }()

            previewUpdateTimer = Timer.scheduledTimer(withTimeInterval: debounceInterval, repeats: false) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self = self else { return }
                    guard let currentNote = EditTextView.note, currentNote === note else { return }
                    // Use updateContent for incremental updates (same as split view mode)
                    self.editArea.markdownView?.updateContent(note: note)
                }
            }
        }
    }

    func revealEditor() {
        if editAreaScroll.alphaValue < 1 {
            editAreaScroll.alphaValue = 1
        }
        if titleLabel.alphaValue < 1 {
            titleLabel.alphaValue = 1
        }
    }

    /// Dismisses the topmost in-window overlay for `⌘W` / File > Close.
    /// Returns `true` when an overlay handled the close so the window stays open.
    func dismissTopmostOverlayForClose() -> Bool {
        if let panel = quickOpenPanel, panel.isVisible {
            panel.dismiss()
            return true
        }
        if popover.isShown {
            popover.performClose(nil)
            return true
        }
        if let webView = editArea.markdownView, webView.isSearchBarVisible {
            webView.hideSearchBar()
            return true
        }
        if editArea.isSearchBarVisible {
            editArea.hideSearchBar()
            return true
        }
        if outline.isShown {
            outline.close()
            return true
        }
        return false
    }
}
