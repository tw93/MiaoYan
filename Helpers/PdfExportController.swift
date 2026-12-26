import AppKit
import PDFKit
import WebKit

/// The paper a PDF and a Word file are laid out on, by the Mac's region.
enum ExportPaper: String {
    case a4, letter

    static func preferred(region: String? = Locale.current.regionCode) -> ExportPaper {
        ["US", "CA", "MX"].contains(region?.uppercased() ?? "") ? .letter : .a4
    }

    /// In points.
    var size: NSSize {
        switch self {
        case .a4: return NSSize(width: 595.2, height: 841.8)
        case .letter: return NSSize(width: 612, height: 792)
        }
    }
}

// Drives a single paginated PDF export end-to-end using an offscreen WKWebView + NSPrintOperation.
//
// Why offscreen: WKWebView.printOperation(with:) crashes with "WKPrintingView frame not initialized"
// when called against a web view whose layout is under split-view pressure. A dedicated webview in a
// hidden NSWindow sidesteps that entirely.
//
// Why runModal (not run()): synchronous NSPrintOperation.run() is documented to blank or crash for
// WKWebView. runModal gives WebKit a runloop tick to set up WKPrintingView before knowsPageRange:.
//
// Why explicit op.view.frame: AppKit does not auto-size WKPrintingView; the crash above fires unless
// we assign a non-zero frame between printOperation(with:) and runModal.
//
// See Apple DevForums 705138 for the canonical recipe.
@MainActor
final class PdfExportController: NSObject {
    private let note: Note
    private let html: String
    private let baseURL: URL
    private weak var viewController: ExportHost?

    private var window: NSWindow?
    private var webView: WKWebView?
    private var navigationDelegate: Delegate?
    private var completion: ((Bool) -> Void)?
    private var headings: MPreviewView.HeadingExtractResult = MPreviewView.HeadingExtractResult(items: [], totalHeight: 0)
    private var tempURL: URL?
    private var indexURL: URL?
    private var mediaWaitAttempts = 0
    private var hasLoaded = false
    /// Long enough for a slow embedded page, which prints once it is in.
    static var loadLimit: TimeInterval = 20
    private static let mediaWaitMaxAttempts = 80  // 80 * 120ms ≈ 9.6s
    private let paper = ExportPaper.preferred()
    var save: @MainActor (Data, String, ExportHost) -> Void = {
        MPreviewView.saveToDownloadsWithFilename(data: $0, extension: "pdf", filename: $1, viewController: $2)
    }

    init(note: Note, html: String, baseURL: URL, viewController: ExportHost) {
        self.note = note
        self.html = html
        self.baseURL = baseURL
        self.viewController = viewController
        super.init()
    }

    func run(completion: @escaping (Bool) -> Void) {
        self.completion = completion
        buildOffscreenWebView()
        loadHTML()
    }

    // MARK: - Setup

    private func buildOffscreenWebView() {
        let userContent = WKUserContentController()
        let config = WKWebViewConfiguration()
        config.userContentController = userContent
        config.websiteDataStore = WKWebsiteDataStore.default()
        config.suppressesIncrementalRendering = false
        let prefs = WKWebpagePreferences()
        prefs.allowsContentJavaScript = true
        config.defaultWebpagePreferences = prefs
        // The page is the preview's own HTML, whose local images and videos
        // load through the app (#578).
        LocalMediaSchemeHandler.install(on: config)

        let frame = NSRect(origin: .zero, size: paper.size)
        let web = WKWebView(frame: frame, configuration: config)
        web.setValue(false, forKey: "drawsBackground")
        let delegate = Delegate(owner: self)
        web.navigationDelegate = delegate
        self.navigationDelegate = delegate
        self.webView = web

        let win = Self.makeOffscreenWindow(contentRect: frame)
        win.contentView = web
        win.orderFrontRegardless()
        self.window = win
    }

    /// On-screen origin, fully transparent. WebKit needs the window to be composited to
    /// render images; an alpha-zero window satisfies that without flashing the screen the
    /// way makeKeyAndOrderFront + setIsVisible(false) briefly would.
    ///
    /// Always light: with the app on System in dark mode, or set to Dark, the window
    /// inherited dark, so the page matched `prefers-color-scheme: dark` and printed dark
    /// rules, borders and checkboxes on white paper.
    static func makeOffscreenWindow(contentRect: NSRect) -> NSWindow {
        let win = NSWindow(
            contentRect: contentRect,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        win.appearance = NSAppearance(named: .aqua)
        win.isReleasedWhenClosed = false
        win.alphaValue = 0
        win.isOpaque = false
        win.backgroundColor = .clear
        return win
    }

    private func loadHTML() {
        // Write HTML to a sibling of the preview bundle so <link> css and <img> relative paths
        // resolve the same way the live preview resolves them. loadFileURL grants sandbox access.
        let url = baseURL.appendingPathComponent("pdf-export-\(UUID().uuidString).html")
        do {
            try html.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            fail()
            return
        }
        indexURL = url
        // Read access to its own folder, as the live preview has (MPreviewView at the
        // loadFileURL call site): local images come through LocalMediaSchemeHandler, and with
        // `/` a sandboxed build's network process was refused the page itself (#578).
        webView?.loadFileURL(url, allowingReadAccessTo: baseURL)
        if let webView { StalledExportLoad.watch(webView, after: Self.loadLimit, keepsImages: true) { [weak self] in self?.didFinishNavigation() } }
    }

    // MARK: - Post-load pipeline

    fileprivate func didFinishNavigation() {
        guard !hasLoaded else { return }
        hasLoaded = true
        // Each video prints as its poster or first frame: in print it came
        // out as an empty box, or hidden when it had not drawn.
        Task { @MainActor [weak self] in
            guard let web = self?.webView else { return }
            _ = await VideoPoster.swap(in: web) { LocalMediaSchemeHandler.file(for: $0) }
            self?.injectPrintStylesAndTitle { [weak self] in
                self?.waitForMedia()
            }
        }
    }

    fileprivate func didFailNavigation() {
        fail()
    }

    private func injectPrintStylesAndTitle(completion: @escaping () -> Void) {
        guard let web = webView else {
            completion()
            return
        }
        let script = Self.printSetupScript(css: HtmlManager.paginatedPrintCSS(), title: note.getExportTitle())
        web.evaluateJavaScript(script) { _, _ in
            completion()
        }
    }

    /// True once every video without a poster has its first frame, or cannot
    /// have one: a dead `<source>` sets `networkState` to no-source, not `error`.
    static let videosSettledExpression = """
        Array.prototype.every.call(document.querySelectorAll('video:not([poster])'), function(v) {
            return v.readyState >= 2 || v.error || v.networkState === 3;
        })
        """

    /// A video with no poster and no frame would print as an empty box as tall
    /// as the picture it never got.
    static let hideUndrawnVideosScript = """
        document.querySelectorAll('video:not([poster])').forEach(function(video) {
            if (video.readyState < 2) video.style.display = 'none';
        });
        """

    /// A map is fitted to the width it was drawn at, and the print sheet
    /// takes away the page's side padding, so on paper its SVG is wider than
    /// the box the map was centred in and the map sat to the left. A viewBox
    /// lets the paper scale and centre it, and a narrower page would shrink
    /// it rather than cut its right side. The viewBox is fitted around the
    /// drawn map as markmap's own `fit()` would fit it in this box (0.92 of
    /// the box, at most twice its natural size): a map already drawn in the
    /// live preview arrives with the transform of that column, up to 1000px
    /// wide, and a viewBox of the A4 box left it off to one side and past
    /// the paper's edge. A map drawn fresh here comes out as before.
    static let markmapPaperScript = """
        document.querySelectorAll('.language-markmap svg').forEach(function(svg) {
            var box = svg.getBoundingClientRect();
            if (!(box.width > 0 && box.height > 0) || svg.hasAttribute('viewBox')) return;
            var viewBox = [0, 0, box.width, box.height];
            var g = svg.querySelector(':scope > g');
            var map = g && g.getBoundingClientRect();
            if (map && map.width > 0 && map.height > 0) {
                var drawn = g.transform && g.transform.baseVal.consolidate();
                var scale = drawn && drawn.matrix.a > 0 ? drawn.matrix.a : 1;
                var fit = Math.min(box.width * 0.92 / map.width, box.height * 0.92 / map.height, 2 / scale);
                var width = box.width / fit;
                var height = box.height / fit;
                var x = map.left - box.left + map.width / 2 - width / 2;
                var y = map.top - box.top + map.height / 2 - height / 2;
                viewBox = [x, y, width, height];
            }
            svg.setAttribute('viewBox', viewBox.join(' '));
        });
        """

    /// Scales wide display equations down to fit the printable column width
    /// so long KaTeX formulas never clip past the right paper margin.
    static let fitWideMathScript = """
        document.querySelectorAll('.katex-display').forEach(function(block) {
            var inner = block.querySelector('.katex');
            if (!inner) return;
            var available = block.clientWidth || (document.getElementById('write') || document.body).clientWidth;
            var needed = inner.scrollWidth;
            if (available > 0 && needed > available + 1) {
                var scale = Math.max(0.45, (available - 2) / needed);
                inner.style.transformOrigin = 'left center';
                inner.style.transform = 'scale(' + scale.toFixed(4) + ')';
                inner.style.display = 'inline-block';
                block.style.overflow = 'visible';
            }
        });
        """

    /// Adds the print sheet and the title, and swaps lazy images back to their
    /// real files: the offscreen print view never scrolls, so a placeholder
    /// would print as a blank box. The sheet and the title go in as JSON
    /// string literals. They used to sit in a template literal, and the
    /// backticks in the sheet's comments ended it early, so from V4.3.0 the
    /// whole script failed to parse: no print styles, and every image the
    /// reader had not scrolled to came out blank.
    static func printSetupScript(css: String, title: String) -> String {
        """
        (function() {
            var s = document.createElement('style');
            s.id = 'miaoyan-pdf-print-style';
            s.textContent = \(HtmlManager.jsStringLiteral(css));
            document.head.appendChild(s);

            // Paper is white whatever the window's appearance. A page copied
            // from a dark preview keeps the dark theme's code colours and
            // diagrams, which read dark on dark, until it switches and redraws.
            if (document.documentElement.classList.contains('darkmode') && window.ThemeConfig) {
                window.ThemeConfig.applyTheme(false);
                // The switch keeps a drawn PlantUML image until its light one
                // has loaded, which the wait below does not see, so the dark
                // image could print on white paper. Drawing it again puts the
                // light image on the page, which the image check waits for;
                // offline it fails and the block prints as source, as a light
                // preview's does.
                if (window.DiagramHandler && window.plantumlEncoder) {
                    document.querySelectorAll('code.language-plantuml[data-processed="true"]').forEach(function(code) {
                        window.DiagramHandler.processPlantumlElement(code);
                    });
                }
            }

            var container = document.getElementById('write') || document.body;
            // A note that opens with its own heading keeps it as the title,
            // as HTML export does, rather than printing two in a row.
            var first = container && container.firstElementChild;
            var hasHeading = first && first.tagName === 'H1';
            if (container && !hasHeading && !document.getElementById('export-generated-title')) {
                var h = document.createElement('h1');
                h.id = 'export-generated-title';
                h.innerText = \(HtmlManager.jsStringLiteral(title));
                // Styling lives in paginatedPrintCSS() under #export-generated-title.
                container.insertBefore(h, container.firstChild);
            }

            \(HtmlManager.unlazyImagesScript)

            var toc = document.querySelector('.toc-nav');
            var tocTrigger = document.querySelector('.toc-hover-trigger');
            if (toc) toc.style.display = 'none';
            if (tocTrigger) tocTrigger.style.display = 'none';
            var tocHint = document.getElementById('toc-red-dot-hint');
            if (tocHint) tocHint.remove();

            // Paper cannot play a video, and the player's controls would print
            // over its picture. One with no poster moves to its first frame.
            document.querySelectorAll('video').forEach(function(video) {
                video.removeAttribute('controls');
                video.removeAttribute('data-preload');
                if (video.hasAttribute('poster')) return;
                video.preload = 'metadata';
                video.addEventListener('loadedmetadata', function() {
                    video.currentTime = 0.001;
                }, { once: true });
                video.load();
            });

            void document.body.offsetHeight;
            return true;
        })();
        """
    }

    /// True once every image, video and diagram the print copy holds is ready.
    static let mediaReadyScript = """
        (function() {
            var imgs = Array.prototype.slice.call(document.images || []);
            var imgsReady = imgs.every(function(i) { return i.complete && i.naturalWidth > 0; });
            var videosReady = \(videosSettledExpression);
            return imgsReady && videosReady && (\(HtmlManager.pendingDiagramsExpression)) === 0;
        })();
        """

    private func waitForMedia() {
        guard let web = webView else {
            fail()
            return
        }
        // After un-lazy swap, every image has its real src. complete + naturalWidth>0 is
        // enough: it means the image finished downloading and is a valid bitmap. Skipping
        // img.decode() cuts a couple of seconds on note pages with many images.
        // The selectors we probe must match the markers DiagramHandler
        // actually sets (Resources/DownView.bundle/js/diagram-handler.js).
        // Previously we also queried .miaoyan-mermaid:not(.rendered) and
        // svg.mermaid-unrendered, neither of which exists in the bundle,
        // so they always passed and Mermaid pages could go to print before
        // the SVG was rendered.
        // - Mermaid: data-processed is set when the SVG is mounted
        // - PlantUML: data-processed is set synchronously *before* the
        //   <img>.src request resolves; the image check in mediaReadyScript is
        //   what actually proves the diagram is rendered
        // - Markmap: data-markmap-shown is set once the map is visible and
        //   its fit has settled, data-markmap-failed when it could not be drawn
        web.evaluateJavaScript(Self.mediaReadyScript) { [weak self] result, _ in
            guard let self else { return }
            let ready = (result as? Bool) ?? false
            if ready || self.mediaWaitAttempts >= Self.mediaWaitMaxAttempts {
                web.evaluateJavaScript(Self.hideUndrawnVideosScript + Self.markmapPaperScript + Self.fitWideMathScript) { [weak self] _, _ in
                    self?.extractHeadings()
                }
            } else {
                self.mediaWaitAttempts += 1
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
                    self?.waitForMedia()
                }
            }
        }
    }

    private func extractHeadings() {
        guard let web = webView else {
            fail()
            return
        }
        web.evaluateJavaScript(MPreviewView.pdfHeadingExtractionScript) { [weak self] result, _ in
            guard let self else { return }
            self.headings = MPreviewView.parseHeadingExtractResult(result)
            // One runloop tick so WebKit finalizes layout before print.
            DispatchQueue.main.async { [weak self] in
                self?.runPrint()
            }
        }
    }

    // MARK: - Print

    private func runPrint() {
        guard let web = webView, let win = window else {
            fail()
            return
        }

        let tempURL = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("miaoyan-pdf-\(UUID().uuidString).pdf")
        self.tempURL = tempURL

        let op = web.printOperation(with: Self.printInfo(paper: paper, savingTo: tempURL))
        op.showsPrintPanel = false
        op.showsProgressPanel = false
        // Required: AppKit does not auto-size WKPrintingView; assigning a non-zero frame here
        // prevents the "frame was not initialized properly before knowsPageRange:" crash.
        op.view?.frame = NSRect(origin: .zero, size: paper.size)

        op.runModal(
            for: win,
            delegate: self,
            didRun: #selector(printOperationDidRun(_:success:contextInfo:)),
            contextInfo: nil
        )
    }

    static func printInfo(paper: ExportPaper, savingTo url: URL) -> NSPrintInfo {
        let printInfo = NSPrintInfo()
        printInfo.paperSize = paper.size
        // 14mm top, 17mm bottom, 16mm sides. Tighter than the earlier 18/20/16/16 defaults so
        // the first-page title sits closer to the top without feeling cramped.
        printInfo.topMargin = 40
        printInfo.bottomMargin = 48
        printInfo.leftMargin = 45
        printInfo.rightMargin = 45
        printInfo.horizontalPagination = .fit
        printInfo.verticalPagination = .automatic
        printInfo.isHorizontallyCentered = false
        printInfo.isVerticallyCentered = false
        printInfo.jobDisposition = .save
        printInfo.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = url as NSURL
        return printInfo
    }

    // NSPrintOperation invokes this on a background thread when runModal finishes.
    // Mark nonisolated so Swift Concurrency doesn't trap the executor mismatch; hop to main
    // before touching any @MainActor state.
    @objc
    nonisolated
        private func printOperationDidRun(_ printOperation: NSPrintOperation, success: Bool, contextInfo: UnsafeMutableRawPointer?)
    {
        Task { @MainActor [weak self] in
            self?.handlePrintCompletion(success: success)
        }
    }

    /// `completion(true)` means the PDF was handed to the Downloads save,
    /// which reports the result itself once the write finishes.
    /// The file is read and finished off the main thread; the controller is
    /// held until then, and torn down after, since `indexURL` is compared
    /// with the PDF's links while it is finished.
    private func handlePrintCompletion(success: Bool) {
        guard success, viewController != nil, let url = tempURL else {
            fail()
            return
        }
        let title = note.getExportTitle()
        let marks = headings
        let page = indexURL
        Task { @MainActor in
            let finalData: Data? = await Task.detached(priority: .userInitiated) {
                guard let data = try? Data(contentsOf: url), data.count > 1024 else { return nil }
                return PdfFinisher.finish(pdfData: data, title: title, marks: marks, page: page, pageNumbers: true)
            }.value
            guard let finalData, let vc = self.viewController else {
                self.fail()
                return
            }
            self.save(finalData, title, vc)
            try? FileManager.default.removeItem(at: url)
            self.tempURL = nil
            self.teardown()
            self.completion?(true)
            self.completion = nil
        }
    }

    private func fail() {
        if let url = tempURL {
            try? FileManager.default.removeItem(at: url)
            tempURL = nil
        }
        teardown()
        completion?(false)
        completion = nil
    }

    private func teardown() {
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        window?.orderOut(nil)
        window?.contentView = nil
        window = nil
        webView = nil
        navigationDelegate = nil
        if let url = indexURL {
            try? FileManager.default.removeItem(at: url)
            indexURL = nil
        }
    }

    // Navigation delegate held off-self so the controller can remain @MainActor and stay clean.
    private final class Delegate: NSObject, WKNavigationDelegate {
        weak var owner: PdfExportController?
        init(owner: PdfExportController) { self.owner = owner }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            Task { @MainActor [weak owner] in owner?.didFinishNavigation() }
        }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            Task { @MainActor [weak owner] in owner?.didFailNavigation() }
        }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            Task { @MainActor [weak owner] in owner?.didFailNavigation() }
        }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            Task { @MainActor [weak owner] in owner?.didFailNavigation() }
        }
    }
}

/// Goes on with an export whose page is there but whose load does not end: an
/// embedded page, a `<picture>` or a CSS picture whose host neither answers nor
/// refuses holds `didFinish` for a minute. Asked again each second until the
/// load ends on its own, for a page still being read at first.
@MainActor
enum StalledExportLoad {
    /// `keepsImages` waits for plain images still on their way, for an export
    /// that prints the page and so has only the pictures the page has.
    static func watch(_ webView: WKWebView, after seconds: TimeInterval, keepsImages: Bool, goOn: @escaping @MainActor () -> Void) {
        let images = keepsImages ? "Array.prototype.every.call(document.images, (i) => i.complete || i.closest('picture'))" : "true"
        let script = """
            location.protocol !== 'file:' || document.readyState === 'loading' ? 'wait'
                : document.readyState === 'complete' ? 'loaded' : \(images) ? 'stalled' : 'wait'
            """
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak webView] in
            guard let webView else { return }
            webView.evaluateJavaScript(script) { [weak webView] result, _ in
                switch result as? String {
                case "stalled": goOn()
                case "loaded": break
                default:
                    guard let webView else { return }
                    watch(webView, after: 1, keepsImages: keepsImages, goOn: goOn)
                }
            }
        }
    }
}
