import Carbon.HIToolbox
import QuartzCore
import WebKit

public typealias MPreviewViewClosure = () -> Void

// MARK: - Protocol Definition
@MainActor
protocol MPreviewScrollDelegate: AnyObject {
    func previewDidScroll(line: CGFloat)
}

@MainActor
class MPreviewView: WKWebView, WKUIDelegate {
    private var scrollObserverInjected = false
    internal var isUpdatingContent = false
    nonisolated(unsafe) private var contentUpdateWorkItem: DispatchWorkItem?
    private var originalRedrawPolicy: NSView.LayerContentsRedrawPolicy?
    private var contentUpdateVersion: UInt = 0
    private(set) var hasLoadedTemplate = false
    /// True between `load()` calling `loadFileURL` and `webView(_:didFinish:)`
    /// firing. While true, the WKWebView is in the middle of swapping its DOM
    /// for the bundled template, so any incremental DOM mutation we run will
    /// be wiped when the navigation lands. Used by `updateContent` to defer
    /// split-view paste/typing updates until the template is actually live.
    private var isLoadingTemplate = false
    /// Set by `updateContent` when it is invoked while `isLoadingTemplate`
    /// is true. The didFinish handler consumes it to re-run the update once
    /// the template DOM is ready, otherwise rapid paste after entering
    /// split mode leaves the right pane stuck on the pre-paste content.
    private var pendingPostLoadUpdateNote: Note?
    /// Closures queued by callers (e.g. enablePreview's makeFirstResponder
    /// and scrollToLine) that need the preview DOM to be ready first.
    /// Drained in webView(_:didFinish:). Replaces fixed asyncAfter timers
    /// that would either fire too early on slow loads or waste time on fast
    /// ones.
    private var postReadyCallbacks: [() -> Void] = []
    /// Closures waiting for the page to show one note (`runWhenShowing`).
    private var noteShownCallbacks: [(note: Note, block: () -> Void)] = []
    /// The note the newest `load(note:)` is bringing in. A page that finishes
    /// while it renders (the blank preload, on a Command-3 right after
    /// launch) keeps the closures waiting for it.
    private var loadingNote: Note?
    private var lastAutoFocusedSearch: (noteID: ObjectIdentifier, query: String)?
    /// The 1-based body line currently at the top of the standalone preview,
    /// reported by `scrollSyncScript` so Handoff advertises reading progress.
    private(set) var currentPreviewLine = 1
    /// Whether this preview is currently rendered as the right pane of
    /// MiaoYan's split editor. Tracked locally so we can re-apply the
    /// `body.miaoyan-split-mode` class on every webView(_:didFinish:),
    /// because each `load(note:)` rebuilds the bundled HTML and the body
    /// element starts out without our class. Driven by setSplitChrome.
    private var splitChromeEnabled = false
    /// The headings stand in a column beside the page, so the page hides its
    /// own panel. Kept for every page loaded meanwhile.
    private(set) var isOutlineDocked = false
    private(set) var canDockOutline = true
    private var lastRendererInitializationTime: TimeInterval = 0
    private var speakerNotesWindow: NSWindow?
    /// The page on screen is the slide template, which cannot take another
    /// note in place.
    private(set) var pageIsSlides = false
    /// The preview style the page on screen was built with. A settings change
    /// (font, size, width) gives a different one, and the page is loaded
    /// again rather than reused.
    private var pageStyle: String?
    /// The theme the page on screen is in: the one its template was built
    /// with, then whatever `updateAppearance` last switched it to.
    private var pageIsDark: Bool?
    static var hasCompletedInitialLoad = false
    private var loadCompletion: (() -> Void)?
    private var appDidBecomeActiveObserver: NSObjectProtocol?

    // MARK: - JavaScript Timing Constants

    private enum JavaScriptTiming {
        static let diagramInitDelay = 100  // milliseconds
    }

    @objcMembers
    private final class NavigationDelegateProxy: NSObject, WKNavigationDelegate {
        weak var owner: MPreviewView?

        init(owner: MPreviewView) {
            self.owner = owner
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let owner else {
                return .allow
            }
            return await owner.handleNavigationAction(navigationAction)
        }

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            owner?.isShowingEarlierPage = false
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            owner?.webView(webView, didFinish: navigation)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            owner?.webViewWebContentProcessDidTerminate(webView)
        }
    }

    private lazy var navigationProxy = NavigationDelegateProxy(owner: self)
    private weak var note: Note?
    /// Bumped by every load and in-place switch; only the newest may land.
    private(set) var loadEpoch = 0
    /// Column and row of the slide on screen when `exportPdf` took the page.
    var slideBeforeExport: [Int]?
    /// The note's text as the page shows it, which trails the note's own
    /// while an update is on its way.
    private(set) var renderedText: String?
    /// The page on screen is still the one before `renderedText`'s. Ends with
    /// the new page's first bytes, since an embedded page that never answers
    /// holds `didFinish` back for good.
    private(set) var isShowingEarlierPage = false
    private var closure: MPreviewViewClosure?
    public static var template: String?
    private static var bundleInitialized = false
    weak var scrollDelegate: MPreviewScrollDelegate?
    var displayedNote: Note? {
        note
    }

    init(frame: CGRect, note: Note, closure: MPreviewViewClosure?) {
        self.closure = closure
        let userContentController = WKUserContentController()
        userContentController.add(HandlerCheckbox(), name: "checkbox")
        userContentController.add(HandlerRevealBackgroundColor(), name: "revealBackgroundColor")
        userContentController.add(HandlerPreviewScroll(), name: "previewScroll")
        userContentController.add(HandlerTOCTip(), name: "tocTipClicked")
        userContentController.add(HandlerDockOutline(), name: "dockOutline")
        userContentController.add(HandlerImageSize(), name: "imageSize")
        userContentController.add(HandlerImageProbe(), name: "imageProbe")
        // Set before the page draws, so a fresh page never shows the legacy
        // track for a frame; didFinish and a later change keep it current.
        userContentController.addUserScript(
            WKUserScript(source: Self.thinScrollersScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))

        let configuration = WKWebViewConfiguration()
        configuration.userContentController = userContentController
        // macOS Sequoia beta: Simplified configuration to avoid sandbox conflicts
        configuration.websiteDataStore = WKWebsiteDataStore.default()
        // Allow incremental rendering to avoid feeling "stuck" before load finishes
        configuration.suppressesIncrementalRendering = false
        configuration.preferences.setValue(false, forKey: "javaScriptCanOpenWindowsAutomatically")
        let preferences = WKWebpagePreferences()
        preferences.allowsContentJavaScript = true
        configuration.defaultWebpagePreferences = preferences
        LocalMediaSchemeHandler.install(on: configuration)
        super.init(frame: frame, configuration: configuration)
        navigationDelegate = navigationProxy
        uiDelegate = self

        // Note: Frame is manually managed by EditTextView to avoid resize flicker
        // autoresizingMask is intentionally not set

        // Keep the same background color between native and web layers
        setValue(false, forKey: "drawsBackground")
        wantsLayer = true
        layer?.isOpaque = false
        // Use sRGB color space to avoid HDR tone mapping
        layer?.contentsFormat = .RGBA8Uint
        // Optimize layer rendering during resize
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        layer?.drawsAsynchronously = false
        if let hostingScrollView = subviews.compactMap({ $0 as? NSScrollView }).first {
            hostingScrollView.drawsBackground = false
            // 禁用弹性滚动
            hostingScrollView.hasVerticalScroller = false
            hostingScrollView.hasHorizontalScroller = false
            hostingScrollView.verticalScroller = nil
            hostingScrollView.horizontalScroller = nil
            hostingScrollView.hasVerticalRuler = false
            hostingScrollView.hasHorizontalRuler = false
            hostingScrollView.rulersVisible = false
            OverlayScrollers.apply(to: hostingScrollView)
            hostingScrollView.horizontalScrollElasticity = .none
            hostingScrollView.verticalScrollElasticity = .none
            hostingScrollView.contentView.drawsBackground = false
        } else if let clipView = subviews.compactMap({ $0 as? NSClipView }).first {
            clipView.drawsBackground = false
        }
        applyBackgroundColor(determineBackgroundColor())
        // Set webview appearance to match current theme
        self.appearance = UserDataService.instance.isDark ? NSAppearance(named: .darkAqua) : NSAppearance(named: .aqua)
        appDidBecomeActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleApplicationDidBecomeActive()
            }
        }

        NotificationCenter.default.addObserver(
            self, selector: #selector(overlayScrollersDidChange), name: OverlayScrollers.didChange, object: nil)

        Self.ensureBundlePreinitialized()
        load(note: note)
    }

    /// The page's scroll bars are WebKit's, which follow the system, so
    /// where it would draw the legacy track the page draws a thin thumb
    /// instead (`html.thin-scrollers` in base.css).
    static var thinScrollersScript: String {
        "document.documentElement.classList.toggle('thin-scrollers', \(OverlayScrollers.replacesLegacy));"
    }

    @objc private func overlayScrollersDidChange() {
        // The document-start script carries the value it was made with, so
        // it is made again, or the next reload opens with the old scroll bar
        // for a frame. It is the only user script this view adds.
        let controller = configuration.userContentController
        controller.removeAllUserScripts()
        controller.addUserScript(WKUserScript(source: Self.thinScrollersScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        evaluateJavaScript(Self.thinScrollersScript, completionHandler: nil)
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) {
        AppDelegate.trackError(NSError(domain: "InitError", code: 1, userInfo: [NSLocalizedDescriptionKey: "MPreviewView does not support NSCoder initialization"]), context: "MPreviewView.init")
        return nil
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            removeAppDidBecomeActiveObserver()
            closeSpeakerNotesWindow()
        }
    }

    func closeSpeakerNotesWindow() {
        speakerNotesWindow?.orderOut(nil)
        speakerNotesWindow?.close()
        speakerNotesWindow = nil
    }

    /// Reveal.js opens its speaker notes view with `window.open` when the
    /// presenter presses `S`. Allow that popup strictly while slides are on
    /// screen and only for local preview bundle URLs (or `about:blank`).
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        guard pageIsSlides || UserDefaultsManagement.magicPPT else { return nil }
        if let url = navigationAction.request.url {
            let scheme = url.scheme?.lowercased() ?? ""
            let isBlank = url.absoluteString == "about:blank"
            let previewRoot = HtmlManager.previewBundleURL().standardizedFileURL.path
            let isLocalBundle = scheme == "file" && url.standardizedFileURL.path.hasPrefix(previewRoot)
            guard isBlank || isLocalBundle else { return nil }
        }

        closeSpeakerNotesWindow()
        let width = max(560, windowFeatures.width?.doubleValue ?? 920)
        let height = max(420, windowFeatures.height?.doubleValue ?? 660)
        let frame = NSRect(x: 0, y: 0, width: width, height: height)
        let notesWebView = WKWebView(frame: frame, configuration: configuration)
        notesWebView.autoresizingMask = [.width, .height]

        let win = NSWindow(
            contentRect: frame,
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        win.title = I18n.str("Speaker Notes")
        win.isReleasedWhenClosed = false
        win.contentView = notesWebView
        win.center()
        win.makeKeyAndOrderFront(nil)
        speakerNotesWindow = win
        return notesWebView
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        // Cancel pending content update work items to prevent crashes
        contentUpdateWorkItem?.cancel()
    }

    override func viewWillStartLiveResize() {
        super.viewWillStartLiveResize()
        if originalRedrawPolicy == nil {
            originalRedrawPolicy = layerContentsRedrawPolicy
        }
        layerContentsRedrawPolicy = .duringViewResize
        needsDisplay = true
        layer?.setNeedsDisplay()
    }

    override func viewDidEndLiveResize() {
        super.viewDidEndLiveResize()
        if let originalRedrawPolicy {
            layerContentsRedrawPolicy = originalRedrawPolicy
            self.originalRedrawPolicy = nil
        } else {
            layerContentsRedrawPolicy = .onSetNeedsDisplay
        }
        needsDisplay = true
        layer?.setNeedsDisplay()
    }

    private func setupScrollObserver() {
        guard !scrollObserverInjected else { return }
        evaluateJavaScript(Self.scrollSyncScript, completionHandler: nil)
        scrollObserverInjected = true
    }

    /// Source-line anchor sync: queries data-sourcepos attributes emitted by cmark-gfm
    /// and builds a {line, top} index for binary-search interpolation (VS Code algorithm).
    nonisolated static let scrollSyncScript = """
            (function() {
                if (window.__miaoyanSync) { return; }
                var anchors = [];
                var rebuildTimer = null;
                var rafId = null;
                var lastReportedLine = -1;
                // Where the editor last put the page. A scroll event that
                // finds the page still there is that move's own echo, however
                // late it arrives, and is not reported back as a scroll.
                var placedAt = null;

                function rebuildAnchors() {
                    var els = document.querySelectorAll('[data-sourcepos]');
                    var raw = [];
                    for (var i = 0; i < els.length; i++) {
                        var el = els[i];
                        if (el.offsetHeight === 0) { continue; }
                        if (el.offsetParent === null && el !== document.body) { continue; }
                        if (el.closest && el.closest('.footnotes')) { continue; }
                        var attr = el.getAttribute('data-sourcepos');
                        if (!attr) { continue; }
                        var parts = attr.split('-');
                        var line = parseInt(parts[0], 10);
                        if (isNaN(line) || line < 1) { continue; }
                        var endLine = parts.length > 1 ? parseInt(parts[1], 10) : line;
                        if (isNaN(endLine) || endLine < line) { endLine = line; }
                        var rect = el.getBoundingClientRect();
                        var top = rect.top + window.scrollY;
                        raw.push({ line: line, endLine: endLine, top: top, bottom: rect.bottom + window.scrollY, tag: el.tagName });
                    }
                    raw.sort(function(a, b) { return a.line - b.line || a.top - b.top; });
                    var result = [];
                    var maxTop = -Infinity;
                    for (var k = 0; k < raw.length; k++) {
                        var item = raw[k];
                        if (item.top < maxTop - 1) { continue; }
                        var topVal = Math.max(item.top, maxTop === -Infinity ? item.top : maxTop);
                        maxTop = topVal;
                        result.push({ line: item.line, top: topVal });
                        var nextLine = k + 1 < raw.length ? raw[k + 1].line : Infinity;
                        if (item.endLine > item.line && (item.tag === 'PRE' || item.tag === 'TABLE' || k === raw.length - 1)) {
                            var sentinelLine = Math.min(item.endLine, nextLine - 1);
                            if (sentinelLine > item.line && item.bottom > maxTop + 1) {
                                maxTop = item.bottom;
                                result.push({ line: sentinelLine, top: item.bottom });
                            }
                        }
                    }
                    // The first block stands for the top of the page, so an
                    // editor at its first line shows the page from its edge.
                    for (var j = 0; j < result.length && result[j].line === result[0].line; j++) {
                        result[j].top = 0;
                    }
                    anchors = result;
                }

                function lineForScroll(scrollY) {
                    if (anchors.length === 0) { return 0; }
                    if (scrollY <= anchors[0].top) { return anchors[0].line; }
                    var last = anchors[anchors.length - 1];
                    if (scrollY >= last.top) { return last.line; }
                    var lo = 0, hi = anchors.length - 1;
                    while (lo + 1 < hi) {
                        var mid = (lo + hi) >> 1;
                        if (anchors[mid].top <= scrollY) { lo = mid; } else { hi = mid; }
                    }
                    var a = anchors[lo], b = anchors[hi];
                    if (b.top === a.top) { return a.line; }
                    return a.line + (b.line - a.line) * (scrollY - a.top) / (b.top - a.top);
                }

                function topForLine(line) {
                    var first = anchors[0], last = anchors[anchors.length - 1];
                    if (line <= first.line) { return first.top; }
                    if (line >= last.line) { return last.top; }
                    var lo = 0, hi = anchors.length - 1;
                    while (lo + 1 < hi) {
                        var mid = (lo + hi) >> 1;
                        if (anchors[mid].line <= line) { lo = mid; } else { hi = mid; }
                    }
                    var a = anchors[lo], b = anchors[hi];
                    var frac = (b.line === a.line) ? 0 : (line - a.line) / (b.line - a.line);
                    return a.top + (b.top - a.top) * frac;
                }

                // `endLine` is the line at the top of the editor when it is
                // scrolled to its end and `pull` how near that end it is, 0
                // to 1. A page whose tail is taller than the source (images,
                // tables, code) would stop short of its own end there, so
                // the part still missing is added as the editor closes in.
                function scrollToLine(line, endLine, pull, headroom) {
                    if (anchors.length === 0) { return false; }
                    var top = topForLine(line);
                    if (pull > 0 && typeof endLine === 'number') {
                        var doc = document.scrollingElement || document.documentElement;
                        var missing = Math.max(0, doc.scrollHeight - window.innerHeight) - topForLine(endLine);
                        if (missing > 0) { top += missing * Math.min(pull, 1); }
                    }
                    window.scrollTo(0, top - (headroom || 0));
                    placedAt = window.pageYOffset || 0;
                    return true;
                }

                function scheduleRebuild() {
                    if (rebuildTimer !== null) { clearTimeout(rebuildTimer); }
                    rebuildTimer = setTimeout(function() {
                        rebuildTimer = null;
                        rebuildAnchors();
                    }, 100);
                }

                window.__miaoyanSync = {
                    rebuild: function() { rebuildAnchors(); },
                    lineForScroll: lineForScroll,
                    currentLine: function(inset) { return lineForScroll((window.pageYOffset || 0) + inset); },
                    scrollToLine: scrollToLine
                };

                if (document.readyState === 'loading') {
                    document.addEventListener('DOMContentLoaded', rebuildAnchors);
                } else {
                    rebuildAnchors();
                }
                window.addEventListener('load', rebuildAnchors);
                if (typeof ResizeObserver !== 'undefined') {
                    new ResizeObserver(scheduleRebuild).observe(document.body);
                }

                window.addEventListener('scroll', function() {
                    if (rafId !== null) { cancelAnimationFrame(rafId); }
                    rafId = requestAnimationFrame(function() {
                        rafId = null;
                        var scrollY = window.pageYOffset || 0;
                        if (placedAt !== null && Math.abs(scrollY - placedAt) < 1) { return; }
                        placedAt = null;
                        var line = lineForScroll(scrollY);
                        if (Math.abs(line - lastReportedLine) > 0.1) {
                            window.webkit.messageHandlers.previewScroll.postMessage({ line: line });
                            lastReportedLine = line;
                        }
                    });
                }, { passive: true });
            })();
        """

    // MARK: - Appearance Helpers

    private func determineDarkTheme() -> Bool {
        switch UserDefaultsManagement.appearanceType {
        case .Light: return false
        case .Dark: return true
        case .System: return UserDataService.instance.isDark
        }
    }

    func determineBackgroundColor() -> NSColor {
        determineDarkTheme() ? Theme.previewDarkBackgroundColor : Theme.backgroundColor
    }

    /// The paper behind the page, in every layer that shows around it: the
    /// view's layer, the area under the page when it rubber-bands, and the
    /// hosting scroll and clip views.
    private func applyBackgroundColor(_ color: NSColor) {
        layer?.backgroundColor = color.cgColor
        // Fill under-page area with the same color to cover rubber-banding gaps (macOS 12+)
        setValue(color, forKey: "underPageBackgroundColor")
        if let hostingScrollView = subviews.compactMap({ $0 as? NSScrollView }).first {
            hostingScrollView.backgroundColor = color
            hostingScrollView.contentView.backgroundColor = color
        } else if let clipView = subviews.compactMap({ $0 as? NSClipView }).first {
            clipView.backgroundColor = color
        }
    }

    /// Follows a light or dark switch without loading the page again, so the
    /// reader stays where they were: the page switches every element the
    /// template marked and draws its diagrams again (`ThemeConfig.applyTheme`),
    /// and the native layers around it take the new paper.
    public func updateAppearance() {
        let isDark = determineDarkTheme()
        self.appearance = isDark ? NSAppearance(named: .darkAqua) : NSAppearance(named: .aqua)
        applyBackgroundColor(determineBackgroundColor())
        // The storyboard window asks twice for one switch (the editor's
        // appearance hook, then the window's observer); a loaded page already
        // in that theme does not draw its diagrams again.
        let pageIsLive = hasLoadedTemplate && !isLoadingTemplate
        if pageIsLive, pageIsDark == isDark { return }
        pageIsDark = pageIsLive ? isDark : nil
        evaluateJavaScript(Self.appearanceScript(isDark: isDark), completionHandler: nil)
    }

    /// Whether a light or dark switch can be made in the page on screen
    /// (`updateAppearance`) rather than by loading `note` again: the page is
    /// the note template, fully loaded, showing that note. The slide template
    /// is loaded again, because its diagrams and slide chrome keep the colours
    /// they were drawn with.
    func canUpdateAppearanceInPlace(showing note: Note) -> Bool {
        hasLoadedTemplate && !isLoadingTemplate && inPlaceNote == nil && !pageIsSlides
            && !UserDefaultsManagement.magicPPT && self.note === note
    }

    /// The page side of `updateAppearance`. The slide template has no
    /// ThemeConfig; it swaps its reveal theme and the body class instead.
    static func appearanceScript(isDark: Bool) -> String {
        """
        (function() {
            if (window.ThemeConfig && typeof ThemeConfig.applyTheme === 'function') {
                ThemeConfig.applyTheme(\(isDark));
                return;
            }
            var body = document.body;
            if (!body) return;
            body.classList.toggle('darkmode', \(isDark));
            var theme = document.getElementById('theme');
            if (theme) theme.href = theme.href.replace(/(white|night)\\.css$/, '\(isDark ? "night" : "white").css');
        })();
        """
    }

    // MARK: - Standard Find Actions

    @objc func performFindPanelAction(_ sender: Any?) {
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
            findNext()
        case .previous:
            findPrevious()
        default:
            showSearchBar()
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.keyCode == kVK_ANSI_F,
            event.modifierFlags.contains(.command),
            !event.modifierFlags.contains(.option),
            !event.modifierFlags.contains(.control)
        {
            showSearchBar()
            return true
        }

        if event.keyCode == kVK_ANSI_G,
            event.modifierFlags.contains(.command),
            !event.modifierFlags.contains(.option),
            !event.modifierFlags.contains(.control)
        {
            if event.modifierFlags.contains(.shift) {
                findPrevious()
            } else {
                findNext()
            }
            return true
        }

        if event.keyCode == kVK_Escape {
            if let vc = AppContext.shared.viewController {
                if vc.sessionMagicPPTMode {
                    DispatchQueue.main.async {
                        vc.disableMiaoYanPPT()
                    }
                    return true
                } else if vc.sessionPresentationMode {
                    DispatchQueue.main.async {
                        vc.disablePresentation()
                    }
                    return true
                }
            }
        }

        if event.keyCode == kVK_Space,
            let vc = AppContext.shared.viewController,
            vc.sessionMagicPPTMode
        {
            DispatchQueue.main.async {
                self.evaluateJavaScript("Reveal.next();", completionHandler: nil)
            }
            return false
        }

        if let vc = AppContext.shared.viewController, vc.sessionMagicPPTMode {
            return false
        }

        return false
    }

    func copySelectionToPasteboard() {
        let script = """
                (function() {
                    if (window.MiaoYanCommon && MiaoYanCommon.selectionPayload) {
                        return MiaoYanCommon.selectionPayload();
                    }
                    const selection = window.getSelection();
                    if (!selection || selection.rangeCount === 0) {
                        return { text: "", html: "" };
                    }
                    const text = selection.toString() || "";
                    const range = selection.getRangeAt(0).cloneContents();
                    const container = document.createElement('div');
                    container.appendChild(range);
                    return {
                        text: text,
                        html: container.innerHTML || ""
                    };
                })();
            """

        evaluateJavaScript(script) { result, _ in
            guard let payload = result as? [String: Any] else { return }
            let text = payload["text"] as? String ?? ""
            let html = payload["html"] as? String ?? ""
            guard !text.isEmpty else { return }

            let pasteboard = NSPasteboard.general
            var types: [NSPasteboard.PasteboardType] = [.string]
            if !html.isEmpty {
                types.append(.html)
            }
            pasteboard.declareTypes(types, owner: nil)
            pasteboard.setString(text, forType: .string)
            if !html.isEmpty {
                pasteboard.setString(html, forType: .html)
            }
        }
    }
    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        for menuItem in menu.items {
            if menuItem.identifier?.rawValue == "WKMenuItemIdentifierSpeechMenu" || menuItem.identifier?.rawValue == "WKMenuItemIdentifierTranslate" || menuItem.identifier?.rawValue == "WKMenuItemIdentifierSearchWeb"
                || menuItem.identifier?.rawValue == "WKMenuItemIdentifierShareMenu" || menuItem.identifier?.rawValue == "WKMenuItemIdentifierLookUp"
            {
                menuItem.isHidden = true
            }
        }
    }
    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        scrollObserverInjected = false
        Self.hasCompletedInitialLoad = true
        isLoadingTemplate = false
        closure?()

        // If a newer load(note:) is already rendering (for example the blank
        // preload finishing while the first real note is on its way), keep its
        // loadCompletion intact so we never reveal the superseded page.
        let isSupersededLoad = loadingNote != nil && loadingNote !== note
        let completionToRun: (() -> Void)?
        let completionEpoch = loadEpoch
        if isSupersededLoad {
            completionToRun = nil
        } else {
            completionToRun = loadCompletion
            loadCompletion = nil
        }

        evaluateJavaScript(Self.thinScrollersScript, completionHandler: nil)
        // Re-apply split-mode chrome on every fresh template. load(note:)
        // rebuilds the page from index.html so the body class set by an
        // earlier setSplitChrome call gets reset. Inject again here while
        // the cached state says we're still in split mode.
        if splitChromeEnabled {
            evaluateJavaScript(
                "document.documentElement.classList.add('miaoyan-split-mode'); document.body.classList.add('miaoyan-split-mode');",
                completionHandler: nil)
        }

        applyOutlineState()

        // Set up scroll observation after WebView is fully loaded
        setupScrollObserver()
        showTOCTipIfNeeded()

        // Drain any updateContent calls that arrived while the template was
        // still loading (typical: user pastes immediately after entering
        // split mode or after switching notes). Without this, the split
        // pane stays stuck on whatever the bundled template rendered with
        // the pre-paste note.content snapshot.
        if let pending = pendingPostLoadUpdateNote {
            pendingPostLoadUpdateNote = nil
            updateContent(note: pending, preserveScroll: false)
        }

        // Drain any post-ready callbacks queued by enablePreview etc.
        let callbacks = postReadyCallbacks
        postReadyCallbacks.removeAll()
        for cb in callbacks {
            cb()
        }
        drainNoteShownCallbacks()

        if let completionToRun {
            // Reveal after queued JS (thin-scrollers, split chrome, outline
            // state, and scrollToLine) has executed in WebKit's FIFO queue,
            // so the page never flashes at y=0 or with stale scrollbar chrome.
            evaluateJavaScript("void 0") { [weak self] _, _ in
                guard let self, self.loadEpoch == completionEpoch else { return }
                completionToRun()
            }
        }
    }

    /// Runs the closure once the preview DOM is ready. If we are already
    /// past `webView(_:didFinish:)` for the current template, the closure
    /// fires immediately on the main actor; otherwise it is queued and
    /// drained when didFinish lands. Replaces fixed asyncAfter delays
    /// scattered across mode-transition code.
    public func runWhenPreviewReady(_ block: @escaping () -> Void) {
        if hasLoadedTemplate && !isLoadingTemplate {
            block()
        } else {
            postReadyCallbacks.append(block)
        }
    }

    /// Runs the closure once the page shows `note`. A ready page can still
    /// hold the previous note, such as the blank one preloaded before the
    /// first preview, and a scroll run on it was lost when the note arrived,
    /// so the first Command-3 showed the top. Drained when a template load
    /// finishes and when an in-place switch lands; a closure for a note the
    /// page did not end up showing is dropped.
    public func runWhenShowing(_ note: Note, _ block: @escaping () -> Void) {
        if hasLoadedTemplate, !isLoadingTemplate, inPlaceNote == nil, self.note === note {
            block()
        } else {
            noteShownCallbacks.append((note, block))
        }
    }

    private func drainNoteShownCallbacks() {
        let waiting = noteShownCallbacks
        noteShownCallbacks.removeAll()
        if let loading = loadingNote, loading !== note {
            // Another page finished while the newest note still renders:
            // only the closures for that note wait on.
            noteShownCallbacks = waiting.filter { $0.note === loading }
            return
        }
        loadingNote = nil
        currentPreviewLine = 1
        for entry in waiting where entry.note === note {
            entry.block()
        }
        (window?.contentViewController as? ViewController)?.outline.previewDidMove()
        if !splitChromeEnabled, !UserDefaultsManagement.magicPPT, !UserDefaultsManagement.presentation,
            let currentNote = note
        {
            syncActiveListSearch(for: currentNote)
            MacHandoffCoordinator.shared.advertise(note: currentNote, bodyLine: currentPreviewLine, isEditing: false)
        }
    }

    func recordPreviewScroll(line: CGFloat) {
        let wholeLine = max(1, Int(line))
        let changed = wholeLine != currentPreviewLine
        currentPreviewLine = wholeLine
        scrollDelegate?.previewDidScroll(line: line)
        if changed, !splitChromeEnabled, !UserDefaultsManagement.magicPPT, !UserDefaultsManagement.presentation,
            let currentNote = displayedNote
        {
            MacHandoffCoordinator.shared.advertise(note: currentNote, bodyLine: wholeLine, isEditing: false)
        }
    }

    func syncActiveListSearch(for targetNote: Note? = nil) {
        guard !splitChromeEnabled, !UserDefaultsManagement.magicPPT, !UserDefaultsManagement.presentation,
            let currentNote = targetNote ?? displayedNote
        else { return }
        // A page still on its way is synced when it lands; marking it
        // handled now would skip the jump then.
        guard loadingNote !== currentNote, inPlaceNote !== currentNote else { return }
        let query = activeListSearchText() ?? ""
        let currentID = ObjectIdentifier(currentNote)
        guard lastAutoFocusedSearch?.noteID != currentID || lastAutoFocusedSearch?.query != query else { return }
        if query.isEmpty {
            if lastAutoFocusedSearch?.query.isEmpty == false {
                clearSearchHighlights()
            }
            lastAutoFocusedSearch = (currentID, "")
            return
        }
        lastAutoFocusedSearch = (currentID, query)
        scrollToActiveListSearchIfNeeded(for: currentNote, query: query)
    }

    /// Toggle the `body.miaoyan-split-mode` class so base.css can hide the
    /// WebKit-rendered scrollbar while the preview is the right pane of the
    /// split editor. The state is also persisted on `splitChromeEnabled` so
    /// `webView(_:didFinish:)` can re-apply it after every full template
    /// reload (note switch in split mode triggers a fresh load).
    public func setSplitChrome(_ enabled: Bool) {
        splitChromeEnabled = enabled
        let script =
            enabled
            ? "document.documentElement.classList.add('miaoyan-split-mode'); document.body.classList.add('miaoyan-split-mode');"
            : "document.documentElement.classList.remove('miaoyan-split-mode'); document.body.classList.remove('miaoyan-split-mode');"
        runWhenPreviewReady { [weak self] in
            self?.evaluateJavaScript(script, completionHandler: nil)
        }
    }

    /// Toggle the in-preview table-of-contents panel. The TOC itself lives in
    /// the preview's JavaScript (`window.MiaoYanTOC`, see common.js); this
    /// just drives it from the menu / keyboard. No-op in PPT mode where the
    /// reveal.js template has no TOC.
    public func toggleTOC() {
        runWhenPreviewReady { [weak self] in
            self?.evaluateJavaScript(
                "window.MiaoYanTOC && window.MiaoYanTOC.toggle();", completionHandler: nil)
        }
    }

    /// Opens the panel to stay.
    func pinTOC() {
        runWhenPreviewReady { [weak self] in
            self?.evaluateJavaScript("window.MiaoYanTOC && window.MiaoYanTOC.setPinned(true);", completionHandler: nil)
        }
    }

    func setOutline(docked: Bool, canDock: Bool) {
        guard docked != isOutlineDocked || canDock != canDockOutline else { return }
        isOutlineDocked = docked
        canDockOutline = canDock
        runWhenPreviewReady { [weak self] in self?.applyOutlineState() }
    }

    /// A page can load while the column opens or closes, and the page's
    /// button takes its name from the interface's language. The panel is
    /// unpinned too, or closing the column would uncover it.
    private func applyOutlineState() {
        evaluateJavaScript(
            """
            document.documentElement.classList.toggle('miaoyan-outline-docked', \(isOutlineDocked));
            if (\(isOutlineDocked)) { window.MiaoYanTOC && window.MiaoYanTOC.setPinned(false); }
            (() => {
              const dock = document.querySelector('.toc-dock-btn');
              if (!dock) return;
              dock.style.display = \(canDockOutline) ? '' : 'none';
              dock.title = \(HtmlManager.jsStringLiteral(I18n.str("Dock beside the Text")));
              dock.setAttribute('aria-label', dock.title);
            })();
            """, completionHandler: nil)
    }

    /// The body line at the top of the page, or just under it: a heading
    /// that was gone to stands a little below the edge and counts.
    func readTopLine(_ completion: @escaping @MainActor (CGFloat) -> Void) {
        guard hasLoadedTemplate, !isLoadingTemplate else { return }
        evaluateJavaScript("window.__miaoyanSync ? window.__miaoyanSync.currentLine(24) : 0") { value, _ in
            guard let line = (value as? NSNumber)?.doubleValue else { return }
            completion(CGFloat(line))
        }
    }

    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        AppDelegate.trackError(NSError(domain: "WKWebViewError", code: 1, userInfo: [NSLocalizedDescriptionKey: "WebContent process terminated"]), context: "MPreviewView.WebContentTerminated")

        // Reload the note on its way in when an in-place switch is still
        // rendering; `note` names the one it is replacing.
        if let note = inPlaceNote ?? self.note {
            self.load(note: note, force: true)
        }
    }

    func pauseAllMedia() {
        evaluateJavaScript(
            """
            document.querySelectorAll('video, audio').forEach(function(el) {
                try { el.pause(); } catch (_) {}
            });
            document.querySelectorAll('iframe').forEach(function(frame) {
                try {
                    frame.contentWindow.postMessage('{"event":"command","func":"pauseVideo","args":""}', '*');
                } catch (_) {}
            });
            """,
            completionHandler: nil)
    }

    func resetPreviewStateForReuse() {
        pauseAllMedia()
        closeSpeakerNotesWindow()
        // lastAutoFocusedSearch stays: coming back to preview on the same
        // note and search keeps the reading place instead of jumping to the
        // first match again on every switch.
        currentPreviewLine = 1
        contentUpdateVersion &+= 1
        contentUpdateWorkItem?.cancel()
        contentUpdateWorkItem = nil
        loadCompletion = nil
        isUpdatingContent = false
        scrollObserverInjected = false
        hasLoadedTemplate = false
        isLoadingTemplate = false
        pendingPostLoadUpdateNote = nil
        postReadyCallbacks.removeAll()
        noteShownCallbacks.removeAll()
        loadingNote = nil
        splitChromeEnabled = false
        note = nil
        stopLoading()
    }

    /// Whether a note's HTML holds any math delimiter. The bracket forms count
    /// too: they are math only in a note with no `$` math, and such a note has
    /// no `$`, so testing `$` alone left KaTeX uninitialized on a live update.
    nonisolated static func needsMathRendering(_ html: String) -> Bool {
        html.contains("$") || html.contains("\\(") || html.contains("\\[")
    }

    /// The script a live update runs: `html` is the note's rendered HTML,
    /// carried in as a JSON string literal.
    static func buildUpdateScript(html: String, initializeMath: Bool, initializeDiagrams: Bool, preserveScroll: Bool) -> String {
        var initScripts: [String] = []

        if initializeMath {
            initScripts.append(
                """
                    if (typeof renderMathInElement === 'function') {
                        // The whole page, not only the inserted blocks: an
                        // update in a burst skips math, and the catch-up that
                        // follows renders the same HTML and inserts nothing,
                        // so blocks from the burst would keep their raw TeX.
                        // Rendered formulas are skipped by their .katex class.
                        const renderMath = () => [container].forEach((target) => {
                            renderMathInElement(target, {
                                delimiters: [
                                    {left: "$$", right: "$$", display: true},
                                    {left: "$", right: "$", display: false},
                                    {left: "\\\\(", right: "\\\\)", display: false},
                                    {left: "\\\\[", right: "\\\\]", display: true}
                                ],
                                ignoredClasses: ['katex-display', 'katex', 'skip-math-dollar']
                            });
                        });

                        if ('requestIdleCallback' in window) {
                            requestIdleCallback(renderMath, { timeout: 100 });
                        } else {
                            setTimeout(renderMath, 0);
                        }
                    }
                """)
        }

        if initializeDiagrams {
            initScripts.append(
                """
                    if (window.DiagramHandler && typeof window.DiagramHandler.initializeAll === 'function') {
                        setTimeout(() => window.DiagramHandler.initializeAll(), \(JavaScriptTiming.diagramInitDelay));
                    }
                """)
        }

        let initialization = initScripts.joined(separator: "\n")

        return """
                (function() {
                    const container = document.querySelector('.markdown-body') || document.body;
                    if (!container) return;

                    const preserveScroll = \(preserveScroll ? "true" : "false");
                    let savedLine = 0;
                    let usedAnchorScroll = false;
                    // The blocks in view, top first, and where each sits. A
                    // block the update keeps is the same node afterwards, so
                    // holding the first kept one in place keeps the reader
                    // where they were, even when text above it grew or shrank.
                    // The top block alone was not enough: a sync from another
                    // device often rewrote it, and the line fallback below
                    // then landed on older text once lines were added above.
                    const inView = [];
                    if (preserveScroll && (window.pageYOffset || 0) > 0) {
                        for (const child of container.children) {
                            const rect = child.getBoundingClientRect();
                            if (rect.bottom <= 0) continue;
                            if (rect.top >= window.innerHeight) break;
                            inView.push({ node: child, top: rect.top });
                        }
                    }

                    if (preserveScroll && window.__miaoyanSync) {
                        savedLine = window.__miaoyanSync.lineForScroll(window.pageYOffset || 0);
                        usedAnchorScroll = true;
                    } else if (preserveScroll) {
                        // Fallback: ratio-based save when anchor index not yet built
                        const doc = document.scrollingElement || document.documentElement || document.body;
                        const maxScroll = Math.max(0, (doc.scrollHeight || document.body.scrollHeight) - window.innerHeight);
                        savedLine = maxScroll > 0 ? (window.pageYOffset || doc.scrollTop || 0) / maxScroll : 0;
                    }

                    // Only the blocks that changed are replaced (common.js
                    // patchContent), so the rest keep their loaded images,
                    // diagrams and formulas, and only new blocks are rendered:
                    // everything renderPage does at load (renderBlocks), then
                    // math and diagrams, so `$5 and $10` is escaped first.
                    const html = \(HtmlManager.jsStringLiteral(html));
                    const inserted = window.MiaoYanCommon && typeof window.MiaoYanCommon.patchContent === 'function'
                        ? window.MiaoYanCommon.patchContent(container, html)
                        : (container.innerHTML = html, Array.from(container.childNodes));
                    if (window.MiaoYanCommon && typeof window.MiaoYanCommon.renderBlocks === 'function') {
                        window.MiaoYanCommon.renderBlocks(inserted);
                    }
                    \(initialization)

                    const keptAnchor = inView.find((entry) => entry.node.isConnected);
                    if (preserveScroll && keptAnchor) {
                        window.scrollBy(0, keptAnchor.node.getBoundingClientRect().top - keptAnchor.top);
                        if (window.__miaoyanSync) window.__miaoyanSync.rebuild();
                    } else if (preserveScroll) {
                        requestAnimationFrame(() => {
                            if (usedAnchorScroll && window.__miaoyanSync) {
                                window.__miaoyanSync.rebuild();
                                window.__miaoyanSync.scrollToLine(savedLine);
                            } else if (!usedAnchorScroll) {
                                // Ratio fallback
                                const newDoc = document.scrollingElement || document.documentElement || document.body;
                                const newMaxScroll = Math.max(0, (newDoc.scrollHeight || document.body.scrollHeight) - window.innerHeight);
                                window.scrollTo(0, newMaxScroll * savedLine);
                            }
                        });
                    } else {
                        requestAnimationFrame(() => { window.scrollTo(0, 0); });
                    }
                })();
            """
    }

    // Internal so it can be used by extensions in other files
    func executeJavaScriptWhenReady(_ script: String, completion: (() -> Void)? = nil) {
        guard !script.isEmpty || completion != nil else { return }
        evaluateJavaScript("document.readyState") { [weak self] complete, _ in
            guard let self = self, complete != nil else { return }
            if let completion {
                completion()
            } else {
                self.evaluateJavaScript(script, completionHandler: nil)
            }
        }
    }
    public func slideTo(index: Int) {
        // Wait for the preview's WKNavigation to actually finish rather than
        // hard-coding 1.0s. Reveal.js is reachable as soon as the bundle
        // navigation lands; the previous fixed timer either fired before
        // Reveal was defined (silently failed) or wasted ~700ms after it.
        runWhenPreviewReady { [weak self] in
            self?.evaluateJavaScript("Reveal.slide(\(index));", completionHandler: nil)
        }
    }
    /// Scrolls the page to a source line of the note's body, which may fall
    /// part way down a line. `end` is the split editor's own end: the line at
    /// its top when scrolled all the way down, and how near that it is now.
    /// Puts a heading's line near the top, `headroom` under the edge. The
    /// page does not report its own moves, so the place is noted here, and
    /// leaving the preview goes to it.
    func scrollToLine(_ line: CGFloat, headroom: CGFloat) {
        recordPreviewScroll(line: line)
        evaluateJavaScript("window.__miaoyanSync && window.__miaoyanSync.scrollToLine(\(Double(line)), null, 0, \(Double(headroom)));", completionHandler: nil)
    }

    public func scrollToLine(_ line: CGFloat, fallbackRatio: CGFloat? = nil, end: (line: CGFloat, pull: CGFloat)? = nil) {
        guard let script = Self.scrollToLineScript(line, fallbackRatio: fallbackRatio, end: end) else { return }
        evaluateJavaScript(script) { _, error in
            #if DEBUG
                if let error = error { print("[ScrollSync] scrollToLine error: \(error.localizedDescription)") }
            #endif
        }
    }

    /// The script `scrollToLine` runs, or nil for a line that is no number.
    nonisolated static func scrollToLineScript(_ line: CGFloat, fallbackRatio: CGFloat? = nil, end: (line: CGFloat, pull: CGFloat)? = nil) -> String? {
        guard line.isFinite else { return nil }
        let clampedFallback = fallbackRatio.map { Double(max(min($0, 1), 0)) }
        let fallback = clampedFallback.map { String($0) } ?? "null"
        let tail = end.flatMap { $0.line.isFinite && $0.pull.isFinite ? ", \(Double($0.line)), \(Double($0.pull))" : nil } ?? ""
        return """
                (function() {
                    const fallbackRatio = \(fallback);
                    const canUseLineSync = window.__miaoyanSync && typeof window.__miaoyanSync.scrollToLine === 'function';
                    const didScroll = canUseLineSync ? window.__miaoyanSync.scrollToLine(\(Double(line))\(tail)) : false;
                    if (!didScroll && fallbackRatio !== null) {
                        const doc = document.scrollingElement || document.documentElement || document.body;
                        const maxScroll = Math.max(0, (doc.scrollHeight || document.body.scrollHeight) - window.innerHeight);
                        window.scrollTo(0, maxScroll * fallbackRatio);
                    }
                })();
            """
    }
    // MARK: - Undo

    /// Edit > Undo with the preview focused undoes the note's typing, through
    /// the window's routing (`EditTextView.windowUndoManager`).
    private var noteUndoManager: UndoManager? {
        guard let window else { return nil }
        return window.delegate?.windowWillReturnUndoManager?(window)
    }

    @objc func undo(_ sender: Any?) {
        noteUndoManager?.undo()
    }

    @objc func redo(_ sender: Any?) {
        noteUndoManager?.redo()
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        EditTextView.validateUndo(item, undo: #selector(undo(_:)), redo: #selector(redo(_:)), manager: noteUndoManager)
            ?? super.validateUserInterfaceItem(item)
    }

    private func handleNavigationAction(_ navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = navigationAction.request.url else {
            return .allow
        }

        if url.scheme == AppDelegate.HandledSchemes.miaoyan.rawValue,
            url.host == AppDelegate.MiaoYanRoutes.attachment.rawValue
        {
            // Only a click in the note itself opens a file: a redirect gets
            // here on its own, and a web page the note embeds can click its
            // own links from a script.
            if navigationAction.navigationType == .linkActivated, navigationAction.sourceFrame.isMainFrame,
                let currentNote = displayedNote ?? note
            {
                if let link = HtmlManager.relativeLink(in: url) {
                    AppDelegate.openRelativeLink(link, in: currentNote)
                } else if let file = HtmlManager.noteAttachmentURL(forAttachmentLink: url, noteFolder: currentNote.project.url) {
                    AppDelegate.openAttachment(file)
                }
            }
            return .cancel
        }

        let isWeb = ["http", "https"].contains(url.scheme?.lowercased() ?? "")
        switch navigationAction.navigationType {
        case .linkActivated:
            guard isWeb || navigationAction.sourceFrame.isMainFrame else { return .cancel }
            if isFootNotes(url: url) {
                return .cancel
            }
            if AppDelegate.openGuideLinkInProcess(url) || AppDelegate.openAppLinkInProcess(url) {
                return .cancel
            }
            if let currentNote = displayedNote ?? note,
                let file = HtmlManager.noteAttachmentURL(for: url, noteFolder: currentNote.project.url)
            {
                AppDelegate.openAttachment(file)
                return .cancel
            }
            if url.isFileURL {
                AppDelegate.openAttachment(url)
                return .cancel
            }
            NSWorkspace.shared.open(url)
            return .cancel
        default:
            // The preview never leaves the note: a `<meta refresh>` in it
            // would put a web page, scripts and all, in the note's place.
            if isWeb, navigationAction.targetFrame?.isMainFrame == true { return .cancel }
            return .allow
        }
    }
    public func load(note: Note, force: Bool = false, completion: (() -> Void)? = nil) {
        self.loadCompletion = completion
        loadingNote = note
        // Mark the template-load window. updateContent will defer until this
        // clears in webView(_:didFinish:) so split-view edits made during the
        // load don't get wiped by the bundle's DOM replacement.
        isLoadingTemplate = true
        // Drop any deferred update that was queued for a different note;
        // we're about to load a new template that supersedes it.
        if let pending = pendingPostLoadUpdateNote, pending !== note {
            pendingPostLoadUpdateNote = nil
        }
        // Renders run off the main thread and a small note finishes before a
        // large one; only the newest load may land, or arrowing quickly from
        // a long note left the preview on it while the list showed another.
        deferQueuedImageProbes(movingTo: note)
        loadEpoch &+= 1
        let epoch = loadEpoch
        inPlaceNote = nil
        // A content update already in flight was for the previous document;
        // letting it finish would set `note` back to the note it started on.
        contentUpdateVersion &+= 1
        Task { @MainActor [weak self, note] in
            guard let self else { return }
            let markdownString = note.getPrettifiedContent()
            let text = note.content.string
            let imagesStorage = note.project.url
            let css = HtmlManager.previewStyle()
            self.pageStyle = css
            let useGithubLineBreak = UserDefaultsManagement.editorLineBreak == "Github"
            let isMagicPPT = UserDefaultsManagement.magicPPT
            self.pageIsSlides = isMagicPPT

            // Move markdown rendering and image processing to background thread
            let rendered: (processedHtml: String, deck: MarkdownSlides.DeckHTML?)? = await Task.detached {
                if isMagicPPT {
                    let deck = MarkdownSlides.renderDeckHTML(
                        markdown: markdownString,
                        useGithubLineBreak: useGithubLineBreak,
                        documentLanguage: LanguageType.current.documentLanguage
                    ) { slideHTML in
                        PreviewMedia.relayedYouTubeFrames(HtmlManager.processImages(in: slideHTML, imagesStorage: imagesStorage))
                    }
                    let processedMarkdown = HtmlManager.processImagesInMarkdown(markdownString, imagesStorage: imagesStorage)
                    return (processedMarkdown, deck)
                }
                guard let html = Self.previewHTML(markdown: markdownString, useGithubLineBreak: useGithubLineBreak, imagesStorage: imagesStorage) else {
                    return nil
                }
                return (html, nil)
            }.value
            guard epoch == self.loadEpoch else { return }

            guard let rendered else {
                self.hasLoadedTemplate = false
                self.isLoadingTemplate = false
                // Drop queued post-ready callbacks so they don't fire against
                // the next, unrelated template (slideTo with a stale index,
                // makeFirstResponder on a webview that displays a different
                // note).
                self.postReadyCallbacks.removeAll()
                self.noteShownCallbacks.removeAll()
                self.loadingNote = nil
                self.pendingPostLoadUpdateNote = nil
                AppDelegate.trackError(
                    NSError(
                        domain: "MarkdownRenderError", code: 1,
                        userInfo: [NSLocalizedDescriptionKey: "Failed to render markdown in load"]),
                    context: "MPreviewView.load")
                self.loadHTMLString("<html><body><p>Failed to load preview</p></body></html>", baseURL: nil)
                return
            }

            do {
                // The title label shows the note's own title.
                let currentName = AppContext.shared.viewController?.titleLabel.stringValue ?? note.getTitleWithoutLabel()
                var pageHTMLString = try HtmlManager.htmlFromTemplate(
                    rendered.processedHtml, css: css, currentName: currentName, preRenderedSlides: rendered.deck)
                // From the first paint, or centred text would jump to the
                // left once the page had loaded beside the editor.
                let classes = [(self.splitChromeEnabled, "miaoyan-split-mode"), (self.isOutlineDocked, "miaoyan-outline-docked")]
                    .filter(\.0).map(\.1)
                if !classes.isEmpty, let tag = pageHTMLString.range(of: "<html") {
                    pageHTMLString.replaceSubrange(tag, with: "<html class=\"\(classes.joined(separator: " "))\"")
                }
                guard let indexURL = HtmlManager.createTemporaryBundle(pageHTMLString: pageHTMLString) else {
                    throw PreviewError.temporaryBundleCreationFailed
                }
                // The page reads only its own folder: local images and
                // videos come through LocalMediaSchemeHandler. With read
                // access to `/`, a sandboxed build's network process was
                // refused the page itself and every note came out blank (#578).
                self.loadFileURL(indexURL, allowingReadAccessTo: indexURL.deletingLastPathComponent())
                self.hasLoadedTemplate = true
                self.pageIsDark = UserDataService.instance.isDark
                self.note = note
                self.renderedText = text
                self.isShowingEarlierPage = true
            } catch {
                self.hasLoadedTemplate = false
                self.isLoadingTemplate = false
                self.postReadyCallbacks.removeAll()
                self.noteShownCallbacks.removeAll()
                self.loadingNote = nil
                self.pendingPostLoadUpdateNote = nil
                AppDelegate.trackError(error, context: "MPreviewView.load")
                self.loadHTMLString("<html><body><p>Failed to load preview</p></body></html>", baseURL: nil)
            }
        }
    }

    /// Whether another note can open in the page already on screen.
    var canShowNoteInPlace: Bool {
        hasLoadedTemplate && !isLoadingTemplate && !pageIsSlides && !UserDefaultsManagement.magicPPT
            && !UserDefaultsManagement.isOnExportHtml && !UserDefaultsManagement.isOnExportPPT
            && !Self.isExporting && pageStyle == HtmlManager.previewStyle()
    }

    /// Whether the page was built with the settings in force now. A page whose
    /// load has not started yet will be.
    var pageStyleIsCurrent: Bool {
        pageStyle == nil || pageStyle == HtmlManager.previewStyle()
    }

    /// Gives the page on screen the settings in force now, with the line the
    /// reader is on kept at the top. False when the page cannot take them
    /// (still loading, slides, an export, another note) and must load again.
    func restyle(showing note: Note) -> Bool {
        guard hasLoadedTemplate, !isLoadingTemplate, inPlaceNote == nil, self.note === note, !pageIsSlides,
            !UserDefaultsManagement.magicPPT, !UserDefaultsManagement.isOnExportHtml, !UserDefaultsManagement.isOnExportPPT,
            !Self.isExporting
        else { return false }
        let css = HtmlManager.previewStyle()
        pageStyle = css
        evaluateJavaScript(Self.restyleScript(css: css), completionHandler: nil)
        // How a line break reads is in the HTML, not the style.
        updateContent(note: note)
        return true
    }

    static func restyleScript(css: String) -> String {
        """
        (function(css) {
            var style = document.getElementById('note-style');
            if (!style) { return false; }
            var sync = window.__miaoyanSync;
            var line = sync && window.pageYOffset > 0 ? sync.currentLine(0) : null;
            style.textContent = css;
            if (line !== null) {
                sync.rebuild();
                sync.scrollToLine(line);
            }
            return true;
        })(\(HtmlManager.jsStringLiteral(css)));
        """
    }

    /// Header probes still queued for the note on screen would hold the next
    /// note's images behind them, up to 15s each on a dead host; they move to
    /// the back of the queue.
    private func deferQueuedImageProbes(movingTo next: Note) {
        guard let shown = inPlaceNote ?? note, shown !== next else { return }
        Task { await RemoteImageProbe.shared.deferQueued() }
    }

    /// The note an in-place switch is rendering. Until it lands `note` still
    /// names the page on screen, so an update for that page has to cancel the
    /// switch, or going back to it mid-render let the other note replace it.
    private var inPlaceNote: Note?

    /// The script that shows `html` in the page already on screen. The first-run
    /// TOC badge is fixed on the body, so it goes with the note it pointed at,
    /// or it stayed over a note that has no TOC.
    static func showNoteScript(html: String) -> String {
        "(document.getElementById('toc-red-dot-hint') || {remove() {}}).remove(); "
            + "window.MiaoYanCommon && typeof MiaoYanCommon.showNote === 'function' ? MiaoYanCommon.showNote(\(HtmlManager.jsStringLiteral(html))) : false"
    }

    /// Opens `note` in the page already on screen (common.js `showNote`)
    /// instead of loading the template again: the scripts stay parsed and
    /// the previous note stays visible until the next one replaces it, so
    /// moving through notes in preview has no blank frame in between. Falls
    /// back to a full load when the page cannot take it.
    public func showNoteInPlace(_ note: Note, completion: (() -> Void)? = nil) {
        deferQueuedImageProbes(movingTo: note)
        loadEpoch &+= 1
        let epoch = loadEpoch
        contentUpdateVersion &+= 1
        pendingPostLoadUpdateNote = nil
        loadingNote = nil
        inPlaceNote = note
        Task { @MainActor [weak self, note] in
            guard let self else { return }
            let markdownString = note.getPrettifiedContent()
            let text = note.content.string
            let imagesStorage = note.project.url
            let useGithubLineBreak = UserDefaultsManagement.editorLineBreak == "Github"
            let html = await Task.detached {
                Self.previewHTML(markdown: markdownString, useGithubLineBreak: useGithubLineBreak, imagesStorage: imagesStorage)
            }.value
            guard epoch == self.loadEpoch else { return }
            guard let html else {
                self.inPlaceNote = nil
                self.load(note: note, force: true, completion: completion)
                return
            }
            let script = Self.showNoteScript(html: html)
            let shown = (try? await self.evaluateJavaScript(script)) as? Bool == true
            guard epoch == self.loadEpoch else { return }
            self.inPlaceNote = nil
            if shown {
                self.note = note
                self.renderedText = text
                completion?()
                self.drainNoteShownCallbacks()
            } else {
                self.load(note: note, force: true, completion: completion)
            }
        }
    }

    // Lightweight content update for split view (preserves scroll position)
    public func updateContent(note: Note, preserveScroll: Bool = true) {
        Task { @MainActor [weak self, note] in
            guard let self else { return }
            self.contentUpdateVersion &+= 1
            let updateVersion = self.contentUpdateVersion

            self.contentUpdateWorkItem?.cancel()
            self.contentUpdateWorkItem = nil

            if self.inPlaceNote != nil {
                self.inPlaceNote = nil
                self.loadEpoch &+= 1
            }

            if let currentNote = self.note, currentNote !== note {
                self.isUpdatingContent = false
                self.load(note: note, force: true)
                return
            }

            // Defer if the template is still loading. Running the incremental
            // DOM mutation now would either no-op (no .markdown-body yet) or
            // be overwritten when the bundle's index.html navigation lands.
            // didFinish picks up pendingPostLoadUpdateNote and re-runs us
            // against the freshly-rendered DOM with the latest note.content
            // (which by then includes whatever the user just pasted/typed).
            if self.isLoadingTemplate || !self.hasLoadedTemplate {
                self.pendingPostLoadUpdateNote = note
                self.isUpdatingContent = false
                return
            }

            self.isUpdatingContent = true

            let markdownString = note.getPrettifiedContent()
            let text = note.content.string
            let imagesStorage = note.project.url
            let useGithubLineBreak = UserDefaultsManagement.editorLineBreak == "Github"

            // Rendered with media resolved in the same pass, as a load does.
            let htmlString = await Task.detached {
                Self.previewHTML(markdown: markdownString, useGithubLineBreak: useGithubLineBreak, imagesStorage: imagesStorage)
            }.value

            guard let htmlString else {
                AppDelegate.trackError(
                    NSError(
                        domain: "MarkdownRenderError", code: 1,
                        userInfo: [NSLocalizedDescriptionKey: "Failed to render markdown in updateContent"]),
                    context: "MPreviewView.updateContent"
                )
                self.isUpdatingContent = false
                self.contentUpdateWorkItem = nil
                self.load(note: note, force: true)
                return
            }
            guard updateVersion == self.contentUpdateVersion else {
                self.isUpdatingContent = false
                return
            }

            // Detect special content on unescaped HTML to avoid false positives
            let needsMath = Self.needsMathRendering(htmlString)
            let needsDiagrams =
                htmlString.contains("language-mermaid")
                || htmlString.contains("language-plantuml")
                || htmlString.contains("language-markmap")

            let now = Date().timeIntervalSince1970
            let rendererPlan = Self.specialRendererPlan(
                needsRenderers: needsMath || needsDiagrams,
                preserveScroll: preserveScroll,
                now: now,
                lastInitialization: self.lastRendererInitializationTime
            )
            let shouldInitializeSpecialRenderers = rendererPlan.initialize
            if shouldInitializeSpecialRenderers {
                self.lastRendererInitializationTime = now
            }
            // The update below replaces the DOM with raw HTML, so a skipped
            // KaTeX or Mermaid pass would leave the last edit's formulas and
            // diagrams unrendered until the next keystroke. Run once more
            // when the window ends, unless a newer update gets there first.
            if let delay = rendererPlan.catchUpAfter {
                Task { @MainActor [weak self, note] in
                    try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                    guard let self, updateVersion == self.contentUpdateVersion else { return }
                    self.updateContent(note: note)
                }
            }

            let phase1Script = Self.buildUpdateScript(
                html: htmlString,
                initializeMath: shouldInitializeSpecialRenderers && needsMath,
                initializeDiagrams: shouldInitializeSpecialRenderers && needsDiagrams,
                preserveScroll: preserveScroll
            )

            do {
                _ = try await self.evaluateJavaScript(phase1Script)
            } catch {
                AppDelegate.trackError(error, context: "MPreviewView.updateContent.phase1")
                self.isUpdatingContent = false
                self.contentUpdateWorkItem = nil
                self.load(note: note, force: true)
                return
            }

            self.renderedText = text
            self.setupScrollObserver()
            self.refreshSearch()

            guard updateVersion == self.contentUpdateVersion else {
                self.isUpdatingContent = false
                return
            }
            self.note = note
            self.isUpdatingContent = false
            self.contentUpdateWorkItem = nil
        }
    }

    /// The note's HTML as every preview path shows it: rendered, with local
    /// image and video paths resolved, videos held to `preload="none"` and
    /// YouTube frames sent through `PreviewMedia.youTubeRelay`.
    /// A live update used to resolve them only when the note had an image, so
    /// a note with a local video and no image lost its player on the first
    /// edit: the patch swapped in the raw tag, relative to the cache page.
    nonisolated static func previewHTML(markdown: String, useGithubLineBreak: Bool, imagesStorage: URL) -> String? {
        renderMarkdownHTML(markdown: markdown, useGithubLineBreak: useGithubLineBreak, documentLanguage: LanguageType.current.documentLanguage).map {
            PreviewMedia.relayedYouTubeFrames(HtmlManager.processImages(in: $0, imagesStorage: imagesStorage))
        }
    }

    /// KaTeX and Mermaid run at most once per `rendererInterval` while
    /// typing. A skipped update gets a catch-up delay that lands just past
    /// the end of the interval, so the last edit is always rendered.
    nonisolated static let rendererInterval: TimeInterval = 0.8

    nonisolated static func specialRendererPlan(
        needsRenderers: Bool, preserveScroll: Bool, now: TimeInterval, lastInitialization: TimeInterval
    ) -> (initialize: Bool, catchUpAfter: TimeInterval?) {
        guard needsRenderers else { return (false, nil) }
        let elapsed = now - lastInitialization
        if !preserveScroll || elapsed > rendererInterval { return (true, nil) }
        return (false, max(0, rendererInterval - elapsed) + 0.05)
    }

    private func isFootNotes(url: URL) -> Bool {
        let webkitPreviewDir = HtmlManager.previewBundleURL().absoluteString

        let urlString = url.absoluteString
        if urlString.starts(with: webkitPreviewDir) && urlString.contains("#") {
            if let hashRange = urlString.range(of: "#") {
                let anchor = String(urlString[hashRange.upperBound...])
                if !anchor.isEmpty {
                    let javascript = "document.getElementById('\(anchor)').offsetTop"
                    evaluateJavaScript(javascript) { [weak self] result, _ in
                        if let offset = result as? CGFloat {
                            self?.evaluateJavaScript("window.scrollTo(0,\(offset))", completionHandler: nil)
                        }
                    }
                    return true
                }
            }
        }
        return false
    }
    enum PreviewError: Error {
        case markdownRenderFailed
        case viewControllerUnavailable
        case htmlTemplateError
        case temporaryBundleCreationFailed

        var localizedDescription: String {
            switch self {
            case .markdownRenderFailed:
                return "Failed to render markdown content"
            case .viewControllerUnavailable:
                return "View controller not available"
            case .htmlTemplateError:
                return "Failed to create HTML template"
            case .temporaryBundleCreationFailed:
                return "Failed to create temporary bundle"
            }
        }
    }

    private static func ensureBundlePreinitialized() {
        Task { @MainActor in
            guard !bundleInitialized else { return }
            _ = HtmlManager.ensurePreviewResourcesAvailable()
            Self.bundleInitialized = true
        }
    }

    @MainActor
    private func handleApplicationDidBecomeActive() {
        if UserDefaultsManagement.appearanceType == .System {
            let liveDark = (window?.effectiveAppearance ?? NSApp.effectiveAppearance).isDark
            if AppEnvironment.current.userData.isDark != liveDark {
                AppEnvironment.current.userData.isDark = liveDark
                updateAppearance()
            }
        }
        guard hasLoadedTemplate else { return }
        guard HtmlManager.ensurePreviewResourcesAvailable() else { return }
        guard let note = inPlaceNote ?? note else { return }
        load(note: note, force: true)
    }

    @MainActor
    private func removeAppDidBecomeActiveObserver() {
        guard let appDidBecomeActiveObserver else { return }
        NotificationCenter.default.removeObserver(appDidBecomeActiveObserver)
        self.appDidBecomeActiveObserver = nil
    }

    // MARK: - TOC Hint
    /// A one-time badge beside the TOC trigger. It counts as shown only once
    /// it is on screen: the trigger is hidden in a note with fewer than two
    /// headings or a narrow window, so the badge waits for a note that has a
    /// TOC. It sits on the page rather than inside the trigger, whose rest
    /// opacity (0.12) and auto-hide made a badge inside it unreadable.
    func showTOCTipIfNeeded() {
        guard !UserDefaultsManagement.hasShownTOCTip else { return }
        executeJavaScriptWhenReady(Self.tocTipScript)
    }

    static let tocTipScript = """
            (function() {
                var tries = 0;
                function place() {
                    var toc = window.MiaoYanTOC;
                    var trigger = document.querySelector('.toc-hover-trigger');
                    if (!trigger || !toc || !toc.available || !toc.available()) {
                        // initTOC runs a moment after the page loads.
                        if (++tries < 10) setTimeout(place, 150);
                        return;
                    }
                    if (document.getElementById('toc-red-dot-hint')) return;

                    var dark = document.body.classList.contains('darkmode');
                    var dot = document.createElement('div');
                    dot.id = 'toc-red-dot-hint';
                    dot.innerText = 'TOC';
                    dot.style.cssText = [
                        'position: fixed', 'top: 86px', 'right: 32px', 'z-index: 1000',
                        'padding: 2px 6px', 'border-radius: 8px', 'cursor: pointer',
                        'font-size: 9px', 'font-weight: 600', 'letter-spacing: 0.02em',
                        'background: ' + (dark ? '#54C59F' : '#1C5D33'),
                        'color: ' + (dark ? '#1E1D1B' : '#FDFCF9')
                    ].join(';');
                    document.body.appendChild(dot);
                    var handlers = window.webkit && window.webkit.messageHandlers;
                    if (handlers && handlers.tocTipClicked) handlers.tocTipClicked.postMessage('shown');

                    function dismiss() {
                        dot.remove();
                        trigger.removeEventListener('mouseenter', dismiss);
                    }
                    dot.addEventListener('click', function(e) {
                        e.stopPropagation();
                        dismiss();
                        toc.toggle();
                    }, { once: true });
                    trigger.addEventListener('mouseenter', dismiss);
                }
                place();
            })();
        """
}
