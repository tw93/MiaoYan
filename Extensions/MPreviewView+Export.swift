import AppKit
import Carbon.HIToolbox
import MiaoYanCore
import ObjectiveC.runtime
import PDFKit
import UniformTypeIdentifiers
import WebKit

/// The window an export reports to: the note it exports, the title the
/// export files are named after, its progress and result toasts, and what
/// to undo after a PPT export. The main window answers.
@MainActor
protocol ExportHost: AnyObject {
    var exportNote: Note? { get }
    var exportTitle: String { get }
    func toastPersistent(message: String)
    func toastUpdate(message: String)
    func toastDismiss()
    func toastExport(status: Bool)
    /// The file is written at `url`; ends the export as `toastExport` does.
    func toastExported(to url: URL)
    /// Restores the state an export changed (busy flag, the mode it switched
    /// into). `toastExport` calls it; a cancelled save panel calls it alone.
    func endExport()
    func finishPPTExport()
}

@MainActor
enum ExportHosts {
    /// The main window. Replaced in tests.
    static var current: () -> ExportHost? = { ViewController.shared() }

    /// The host and the note to export. A note removed while the export
    /// waited for the preview leaves none; the export then fails here and
    /// ends, or the host stayed busy until relaunch. A deck export also
    /// drops its print layout and leaves the slides it opened.
    static func target(deck: Bool = false) -> (host: ExportHost, note: Note)? {
        guard let host = current() else {
            if deck { UserDefaultsManagement.isOnExportPPT = false }
            return nil
        }
        guard let note = host.exportNote else {
            if deck {
                UserDefaultsManagement.isOnExportPPT = false
                host.finishPPTExport()
            }
            host.toastExport(status: false)
            return nil
        }
        return (host, note)
    }
}

// MARK: - Export Extensions
@MainActor
extension MPreviewView {

    fileprivate(set) static var isExporting = false
    private static var exportStartTime: Date?
    private static var exportRunToken = UUID()
    private static let exportTimeout: TimeInterval = 30.0

    /// Takes the one export slot, or says the export failed while another
    /// holds it. Every export takes it the same way: the PDF one used to set
    /// the flag without looking, so a PDF finishing in the middle of a PNG
    /// let a third export start over the PNG's altered page. A slot held
    /// past the timeout is taken as stuck.
    private static func claimExport(_ vc: ExportHost) -> Bool {
        if isExporting, let start = exportStartTime, Date().timeIntervalSince(start) <= exportTimeout {
            vc.toastExport(status: false)
            return false
        }
        isExporting = true
        exportStartTime = Date()
        exportRunToken = UUID()
        return true
    }

    // MARK: - Image Export Preparation
    func performExport(
        viewController: ExportHost,
        exportAction: @escaping (@escaping () -> Void) -> Void
    ) {
        guard Self.claimExport(viewController) else { return }
        let runToken = Self.exportRunToken

        // Show progress toast immediately
        viewController.toastPersistent(message: "\(I18n.str("Exporting...")) 0%")

        // Setup timeout protection
        // An export that never calls back still gives the preview back:
        // its print styles off and its videos in place.
        let timeoutWorkItem = DispatchWorkItem { [weak self, weak viewController] in
            if Self.isExporting, Self.exportRunToken == runToken {
                Self.isExporting = false
                Self.exportStartTime = nil
                Self.exportRunToken = UUID()
                self?.removePrintStyles()
                self?.evaluateJavaScript(VideoPoster.restoreScript, completionHandler: nil)
                self?.hasPreparedPPTExport = false
                viewController?.toastDismiss()
                viewController?.toastExport(status: false)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.exportTimeout, execute: timeoutWorkItem)

        let resetExportFlag = { [weak self] in
            guard Self.exportRunToken == runToken else { return }
            Self.isExporting = false
            Self.exportStartTime = nil
            Self.exportRunToken = UUID()
            timeoutWorkItem.cancel()
            self?.removePrintStyles()
            self?.evaluateJavaScript(VideoPoster.restoreScript, completionHandler: nil)
            self?.hasPreparedPPTExport = false
        }

        // A PNG snapshots the live DOM. Every export must prepare it again:
        // cleanup removes export styles, even when the note has not changed.
        viewController.toastUpdate(message: "\(I18n.str("Exporting...")) 10%")
        waitForWebViewReady { [weak self] ready in
            guard Self.isExporting, Self.exportRunToken == runToken else { return }
            guard ready, let self else {
                resetExportFlag()
                viewController.toastDismiss()
                viewController.toastExport(status: false)
                return
            }

            viewController.toastUpdate(message: "\(I18n.str("Exporting...")) 20%")
            self.injectPrintStylesIfNeeded(
                adjustLayout: false,
                forceLightMode: false
            ) { [weak self] in
                guard Self.isExporting, Self.exportRunToken == runToken else { return }
                guard let self else {
                    resetExportFlag()
                    viewController.toastDismiss()
                    viewController.toastExport(status: false)
                    return
                }

                viewController.toastUpdate(message: "\(I18n.str("Exporting...")) 30%")
                // A snapshot leaves the preview's videos blank: each goes
                // out as its poster or first frame, and is put back after.
                Task { @MainActor [weak self] in
                    guard Self.isExporting, Self.exportRunToken == runToken else { return }
                    guard let self else {
                        resetExportFlag()
                        return
                    }
                    _ = await VideoPoster.swap(in: self) { LocalMediaSchemeHandler.file(for: $0) }
                    guard Self.isExporting, Self.exportRunToken == runToken else { return }
                    self.waitForImagesLoaded(
                        progressUpdate: { message in
                            guard Self.isExporting, Self.exportRunToken == runToken else { return }
                            viewController.toastUpdate(message: message)
                        },
                        completion: { [weak self] in
                            guard Self.isExporting, Self.exportRunToken == runToken else { return }
                            guard let self else {
                                resetExportFlag()
                                viewController.toastDismiss()
                                viewController.toastExport(status: false)
                                return
                            }

                            viewController.toastUpdate(message: "\(I18n.str("Exporting...")) 85%")
                            self.evaluateJavaScript("document.documentElement.outerHTML.toString()") { htmlResult, _ in
                                guard Self.isExporting, Self.exportRunToken == runToken else { return }
                                let renderedHTML = htmlResult as? String ?? ""

                                if renderedHTML.count < 50 {
                                    print("Export Error: Rendered HTML is too short/invalid")
                                    resetExportFlag()
                                    viewController.toastDismiss()
                                    viewController.toastExport(status: false)
                                    return
                                }
                                viewController.toastUpdate(message: "\(I18n.str("Exporting...")) 95%")

                                self.getContentDimensions { height, width in
                                    guard Self.isExporting, Self.exportRunToken == runToken else { return }
                                    guard height > 0 && width > 0 else {
                                        print("Export Error: Invalid dimensions h:\(height) w:\(width)")
                                        resetExportFlag()
                                        viewController.toastExport(status: false)
                                        return
                                    }

                                    exportAction(resetExportFlag)
                                }
                            }
                        }
                    )
                }
            }
        }
    }

    // MARK: - Style Injection
    /// How the column sits in an export. A PNG captures the page as it is on
    /// screen, so text centred for the window goes back to the left edge.
    static func exportLayoutCSS(adjustLayout: Bool) -> String {
        guard adjustLayout else {
            return UserDefaultsManagement.centersText ? "#write { margin-left: 0 !important; }" : ""
        }
        return """
                   #write {
                       max-width: 90% !important;
                       width: 100% !important;
                       margin: 0 auto !important;
                       padding-top: 20px !important;
                       padding-bottom: 20px !important;
                   }
            """
    }

    private func injectPrintStylesIfNeeded(
        applyToScreen: Bool = true,
        adjustLayout: Bool = true,
        forceLightMode: Bool = true,
        completion: @escaping () -> Void
    ) {
        if UserDefaultsManagement.magicPPT || UserDefaultsManagement.isOnExportPPT {
            completion()
            return
        }

        let baseCSS: String
        if forceLightMode {
            baseCSS = HtmlManager.lightModeExportCSS()
        } else {
            baseCSS =
                UserDataService.instance.isDark
                ? HtmlManager.darkModeExportCSS()
                : HtmlManager.lightModeExportCSS()
        }
        let mediaCSS =
            applyToScreen
            ? baseCSS
            : baseCSS.replacingOccurrences(of: "@media print, screen", with: "@media print")
        let layoutCSS = Self.exportLayoutCSS(adjustLayout: adjustLayout)
        // A snapshot cannot scroll, so the preview's table wrapper gives way here
        // the same way it does on paper: the table goes back to fitting the
        // column, which is what the PNG captured before the wrapper existed.
        // An open footnote popover is fixed over the page; print hides it
        // and so does a snapshot.
        let exportLayoutCSS = """
               \(layoutCSS)
               .toc-hover-trigger,
               .toc-pin-btn,
               #toc-red-dot-hint,
               .footnote-popover,
               .toc-nav {
                   display: none !important;
                   pointer-events: none !important;
               }
               .table-scroll {
                   overflow: visible !important;
               }
               .heti table {
                   min-width: 0 !important;
                   width: 100% !important;
                   table-layout: fixed !important;
               }
            """
        // Remove trailing whitespace and closing brace from mediaCSS to insert exportLayoutCSS inside the media query
        let trimmedMediaCSS = mediaCSS.trimmingCharacters(in: .whitespacesAndNewlines).dropLast()
        // The hover link beside headings never goes out, whichever media the
        // capture renders with.
        let sheet = "\(trimmedMediaCSS)\n\(exportLayoutCSS)\n}\n.heading-anchor { display: none !important; }\n"
        let printCSS = """
                (function() {
                    var style = document.createElement('style');
                    style.id = 'miaoyan-export-style';
                    style.textContent = \(HtmlManager.jsStringLiteral(sheet));
                    document.head.appendChild(style);
                    void document.body.offsetHeight;
                    return true;
                })();
            """

        evaluateJavaScript(printCSS) { _, _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + UIDelay.short) {
                completion()
            }
        }
    }

    private func removePrintStyles() {
        let removeScript = """
            var s = document.getElementById('miaoyan-export-style'); if (s) s.remove();
            if (window.Reveal) {
                document.documentElement.classList.remove('print-pdf');
                document.body.classList.remove('print-pdf');
                if (typeof Reveal.layout === 'function') Reveal.layout();
            }
            """
        evaluateJavaScript(removeScript, completionHandler: nil)
    }

    /// Puts the note's title above the page for a snapshot export, unless
    /// the note opens with its own level-one heading, which then is the
    /// title, as in HTML export and the paginated PDF (PdfExportController).
    static func exportTitleScript(title: String) -> String {
        """
        (function() {
            var container = document.getElementById('write') || document.body;
            var first = container && container.firstElementChild;
            if (!container || (first && first.tagName === 'H1')) return;
            if (document.getElementById('export-generated-title')) return;
            var h1 = document.createElement('h1');
            h1.innerText = \(HtmlManager.jsStringLiteral(title));
            h1.id = 'export-generated-title';
            h1.style.cssText = 'font-size: 2em; font-weight: bold; margin-bottom: 24px; padding-bottom: 12px; border-bottom: 1px solid #eee; display: block;';
            container.insertBefore(h1, container.firstChild);
        })();
        """
    }

    /// Keeps the page's selection and find highlights aside and clears them, for a snapshot.
    static let selectionClearScript = """
        var s = window.getSelection(); window.__miaoyanExportRanges = [];
        for (var i = 0; i < s.rangeCount; i++) window.__miaoyanExportRanges.push(s.getRangeAt(i));
        s.removeAllRanges();
        window.__miaoyanExportHighlights = [];
        if (window.CSS && CSS.highlights) {
            ['miaoyan-find', 'miaoyan-find-current'].forEach(function(name) {
                if (CSS.highlights.has(name)) window.__miaoyanExportHighlights.push([name, CSS.highlights.get(name)]);
                CSS.highlights.delete(name);
            });
        }
        """

    /// Gives back what `selectionClearScript` kept aside.
    static let selectionRestoreScript = """
        (function() {
            var found = window.__miaoyanExportHighlights; delete window.__miaoyanExportHighlights;
            (found || []).forEach(function(entry) { CSS.highlights.set(entry[0], entry[1]); });
            var kept = window.__miaoyanExportRanges; delete window.__miaoyanExportRanges;
            if (!kept || !kept.length) return;
            var s = window.getSelection(); s.removeAllRanges();
            kept.forEach(function(r) { s.addRange(r); });
        })();
        """

    private func hideTOCTriggersForExport() {
        let script = """
                (function() {
                    var selectors = ['.toc-hover-trigger', '.toc-pin-btn', '#toc-red-dot-hint', '.toc-nav'];
                    selectors.forEach(function(sel) {
                        document.querySelectorAll(sel).forEach(function(el) {
                            el.dataset.exportOriginalDisplay = el.style.display || '';
                            el.style.display = 'none';
                            el.style.pointerEvents = 'none';
                        });
                    });
                })();
            """
        evaluateJavaScript(script, completionHandler: nil)
    }

    private func restoreTOCTriggers() {
        let script = """
                (function() {
                    var selectors = ['.toc-hover-trigger', '.toc-pin-btn', '#toc-red-dot-hint', '.toc-nav'];
                    selectors.forEach(function(sel) {
                        document.querySelectorAll(sel).forEach(function(el) {
                            if (typeof el.dataset.exportOriginalDisplay !== 'undefined') {
                                el.style.display = el.dataset.exportOriginalDisplay;
                                delete el.dataset.exportOriginalDisplay;
                            } else {
                                el.style.display = '';
                            }
                            el.style.pointerEvents = '';
                        });
                    });
                })();
            """
        evaluateJavaScript(script, completionHandler: nil)
    }
    // MARK: - Export Methods
    public func exportPdf() {
        guard let (vc, note) = ExportHosts.target() else { return }

        // Reveal.js-backed PPT export must reload with `?print-pdf` so every
        // slide prints onto its own page instead of collapsing into one slide.
        if UserDefaultsManagement.magicPPT || UserDefaultsManagement.isOnExportPPT {
            UserDefaultsManagement.isOnExportPPT = true
            slideBeforeExport = nil
            evaluateJavaScript("(() => { const at = Reveal.getIndices(); return [at.h, at.v || 0]; })()") { [weak self] at, _ in
                self?.slideBeforeExport = at as? [Int]
            }
            load(note: note)
            exportPPTOptimized(awaitingPrintPage: true)
            return
        }

        guard Self.claimExport(vc) else { return }
        vc.toastPersistent(message: "\(I18n.str("Exporting...")) 0%")
        exportPdfViaPrintOperation(note: note, viewController: vc)
    }

    /// The deck as it was presented before `exportPdf` turned it into print
    /// pages, open at the same slide.
    func showSlidesAfterExport() {
        guard let note = displayedNote else { return }
        let slide = slideBeforeExport
        slideBeforeExport = nil
        load(note: note)
        guard let slide, slide.count == 2 else { return }
        runWhenPreviewReady { [weak self] in
            self?.evaluateJavaScript("Reveal.slide(\(slide[0]), \(slide[1]));", completionHandler: nil)
        }
    }

    private static var editorPdfController: PdfExportController?

    /// A PDF of the note in the editor: its page is loaded, its diagrams drawn
    /// and its media waited for in the print window alone.
    static func exportPdfFromEditor() {
        guard let (vc, note) = ExportHosts.target(), claimExport(vc) else { return }
        vc.toastPersistent(message: "\(I18n.str("Exporting...")) 20%")
        let controller = PdfExportController(
            note: note, html: editorPdfHTML(for: note, title: vc.exportTitle),
            baseURL: HtmlManager.previewBundleURL(), viewController: vc)
        editorPdfController = controller
        controller.run { success in
            finishPrintExport(success: success, viewController: vc)
            editorPdfController = nil
        }
    }

    /// The preview's own page, light whatever the app is, links between notes
    /// included.
    static func editorPdfHTML(for note: Note, title: String) -> String {
        let rendered =
            previewHTML(
                markdown: note.getPrettifiedContent(), useGithubLineBreak: UserDefaultsManagement.editorLineBreak == "Github",
                imagesStorage: note.project.url) ?? ""
        let css = HtmlManager.previewStyle(notePage: true)
        return (try? HtmlManager.htmlFromTemplate(rendered, css: css, currentName: title, forceLightMode: true, notePage: true)) ?? ""
    }

    private func exportPdfViaPrintOperation(note: Note, viewController vc: ExportHost) {
        vc.toastUpdate(message: "\(I18n.str("Exporting...")) 20%")

        self.evaluateJavaScript("document.documentElement.outerHTML") { [weak self] html, _ in
            guard let self else {
                vc.toastDismiss()
                vc.toastExport(status: false)
                Self.isExporting = false
                return
            }

            let renderedHTML = (html as? String) ?? ""
            guard renderedHTML.count > 50 else {
                vc.toastDismiss()
                vc.toastExport(status: false)
                Self.isExporting = false
                return
            }

            vc.toastUpdate(message: "\(I18n.str("Exporting...")) 40%")

            let baseURL = HtmlManager.previewBundleURL()
            let controller = PdfExportController(note: note, html: renderedHTML, baseURL: baseURL, viewController: vc)

            objc_setAssociatedObject(self, &AssociatedKeys.pdfExportController, controller, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)

            controller.run { [weak self] success in
                Self.finishPrintExport(success: success, viewController: vc)
                if let self {
                    objc_setAssociatedObject(self, &AssociatedKeys.pdfExportController, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
                }
            }
        }
    }

    /// On success the PDF was handed to `saveToDownloadsWithFilename`, which
    /// shows the result toast once its background write has finished (or
    /// falls back to the save panel). Toasting here too said "Saved" before
    /// the file existed and showed it twice.
    static func finishPrintExport(success: Bool, viewController vc: ExportHost) {
        vc.toastDismiss()
        if !success {
            vc.toastExport(status: false)
        }
        isExporting = false
    }

    /// Drop every piece of state exportPdfViaSnapshot might have toggled on
    /// the live preview / export pipeline. Called from each early-return
    /// branch so a failed PPT export never leaves the live preview stuck
    /// in print-pdf styling, with isExporting / hasPreparedPPTExport set,
    /// or with the next user export blocked for 30s by the stuck flag.
    private func cleanupAfterPPTExport() {
        evaluateJavaScript(
            "var t = document.getElementById('export-generated-title'); if(t) t.remove();",
            completionHandler: nil)
        removePrintStyles()
        evaluateJavaScript(
            """
            document.documentElement.classList.remove('print-pdf');
            document.body.classList.remove('print-pdf');
            """, completionHandler: nil)
        evaluateJavaScript(
            """
            (function() {
                var tocNav = document.querySelector('.toc-nav');
                var tocTrigger = document.querySelector('.toc-hover-trigger');
                if (tocNav) tocNav.style.display = '';
                if (tocTrigger) tocTrigger.style.display = '';
            })();
            """, completionHandler: nil)
        hasPreparedPPTExport = false
        Self.isExporting = false
    }

    private func exportPdfViaSnapshot(note: Note, viewController vc: ExportHost) {
        self.preparePPTExportIfNeeded()

        vc.toastUpdate(message: "\(I18n.str("Exporting...")) 10%")

        self.injectPrintStylesIfNeeded(
            applyToScreen: false
        ) { [weak self] in
            guard let self else {
                // self deallocated mid-export. We can't restore the live
                // preview's DOM, but we must clear the static export lock
                // or the next 30s of exports will be silently rejected.
                Self.isExporting = false
                vc.toastDismiss()
                vc.toastExport(status: false)
                return
            }

            vc.toastUpdate(message: "\(I18n.str("Exporting...")) 30%")

            self.evaluateJavaScript("window.scrollTo(0,0)", completionHandler: nil)

            self.waitForImagesLoaded(
                progressUpdate: { message in
                    vc.toastUpdate(message: message)
                },
                completion: { [weak self] in
                    guard let self else {
                        Self.isExporting = false
                        vc.toastDismiss()
                        vc.toastExport(status: false)
                        return
                    }

                    vc.toastUpdate(message: "\(I18n.str("Exporting...")) 90%")

                    let titleScript = Self.exportTitleScript(title: note.getExportTitle())
                    self.evaluateJavaScript(titleScript) { _, _ in
                        self.evaluateJavaScript(
                            """
                            (function() {
                                var tocNav = document.querySelector('.toc-nav');
                                var tocTrigger = document.querySelector('.toc-hover-trigger');
                                if (tocNav) tocNav.style.display = 'none';
                                if (tocTrigger) tocTrigger.style.display = 'none';
                            })();
                            """, completionHandler: nil)

                        self.evaluateJavaScript(Self.pdfHeadingExtractionScript) { [weak self] extractResult, _ in
                            guard let self else {
                                Self.isExporting = false
                                vc.toastDismiss()
                                vc.toastExport(status: false)
                                return
                            }
                            let extracted = Self.parseHeadingExtractResult(extractResult)
                            let printedFrom = self.url

                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                                let pdfConfig = WKPDFConfiguration()

                                vc.toastUpdate(message: "\(I18n.str("Exporting...")) 95%")

                                self.createPDF(configuration: pdfConfig) { [weak self] result in
                                    guard let self else {
                                        Self.isExporting = false
                                        vc.toastDismiss()
                                        vc.toastExport(status: false)
                                        return
                                    }
                                    self.cleanupAfterPPTExport()
                                    vc.toastDismiss()

                                    switch result {
                                    case .success(let data):
                                        let title = note.getExportTitle()
                                        Task { @MainActor in
                                            let finalData = await PdfFinisher.finishInBackground(
                                                pdfData: data, title: title, marks: extracted, page: printedFrom, pageNumbers: false)
                                            Self.saveToDownloadsWithFilename(data: finalData, extension: "pdf", filename: title, viewController: vc)
                                        }
                                    case .failure:
                                        vc.toastExport(status: false)
                                    }
                                }
                            }
                        }
                    }
                }
            )
        }
    }

    private static var activeImageExportController: ImageExportController?

    /// Offscreen tiled PNG export: works directly from Edit, Split, or Preview
    /// without flashing or resizing the main window, and stitches vertical tiles
    /// so long notes never hit the 16,384px Metal texture limit.
    public static func exportImageOffscreen() {
        guard let (vc, note) = ExportHosts.target() else { return }
        guard claimExport(vc) else { return }

        vc.toastPersistent(message: "\(I18n.str("Exporting...")) 10%")
        let title = note.getExportTitle()
        let controller = ImageExportController(note: note, title: title, baseURL: HtmlManager.previewBundleURL(), host: vc)
        activeImageExportController = controller
        controller.run { data in
            activeImageExportController = nil
            vc.toastDismiss()
            isExporting = false
            exportStartTime = nil
            guard let data else {
                vc.toastExport(status: false)
                return
            }
            saveToDownloadsWithFilename(data: data, extension: "png", filename: title, viewController: vc)
        }
    }

    public func exportImage() {
        Self.exportImageOffscreen()
    }

    static let attachmentLinksOffScript = """
        document.querySelectorAll('a[href^="miaoyan://attachment/"]').forEach(function(a) {
            a.dataset.exportHref = a.getAttribute('href');
            a.removeAttribute('href');
        });
        true;
        """

    static let attachmentLinksOnScript = """
        document.querySelectorAll('a[data-export-href]').forEach(function(a) {
            a.setAttribute('href', a.dataset.exportHref);
            delete a.dataset.exportHref;
        });
        """

    /// Prints the deck once its page is ready (`deckReadyScript`).
    /// `awaitingPrintPage` says the caller has just reloaded the page for the
    /// export, which reloads itself again with `?print-pdf`; until then the
    /// page on screen is the one before.
    public func exportPPTOptimized(awaitingPrintPage: Bool) {
        guard let (vc, note) = ExportHosts.target(deck: true) else { return }
        guard Self.claimExport(vc) else {
            UserDefaultsManagement.isOnExportPPT = false
            vc.finishPPTExport()
            return
        }
        let releaseSlot = {
            Self.isExporting = false
            Self.exportStartTime = nil
            Self.exportRunToken = UUID()
        }

        // Show progress toast immediately
        vc.toastPersistent(message: "\(I18n.str("Exporting...")) 0%")

        self.hideTOCTriggersForExport()
        self.preparePPTExportIfNeeded()

        vc.toastUpdate(message: "\(I18n.str("Exporting...")) 20%")

        // Wait for the deck: its page, reveal and every diagram.
        self.waitForWebViewReady(script: Self.deckReadyScript(awaitingPrintPage: awaitingPrintPage)) { [weak self] ready in
            guard ready, let self = self else {
                releaseSlot()
                UserDefaultsManagement.isOnExportPPT = false
                vc.toastDismiss()
                vc.finishPPTExport()
                vc.toastExport(status: false)
                return
            }

            vc.toastUpdate(message: "\(I18n.str("Exporting...")) 60%")

            Task { @MainActor [weak self] in
                guard let self = self else {
                    releaseSlot()
                    UserDefaultsManagement.isOnExportPPT = false
                    vc.toastDismiss()
                    vc.finishPPTExport()
                    vc.toastExport(status: false)
                    return
                }
                _ = await VideoPoster.swap(in: self) { LocalMediaSchemeHandler.file(for: $0) }

                // As in the paginated PDF (`PdfFinisher.pageLinks`), a link to
                // one of the note's own files goes out as plain text.
                _ = try? await self.evaluateJavaScript(Self.attachmentLinksOffScript)

                let pdfConfig = WKPDFConfiguration()
                pdfConfig.rect = .null

                vc.toastUpdate(message: "\(I18n.str("Exporting...")) 80%")

                self.createPDF(configuration: pdfConfig) { [weak self] result in
                    releaseSlot()
                    guard let self = self else {
                        UserDefaultsManagement.isOnExportPPT = false
                        vc.toastDismiss()
                        vc.finishPPTExport()
                        vc.toastExport(status: false)
                        return
                    }

                    // Cleanup state
                    UserDefaultsManagement.isOnExportPPT = false
                    self.hasPreparedPPTExport = false
                    self.evaluateJavaScript(VideoPoster.restoreScript, completionHandler: nil)
                    self.evaluateJavaScript(Self.attachmentLinksOnScript, completionHandler: nil)
                    self.evaluateJavaScript(
                        """
                        document.documentElement.classList.remove('print-pdf');
                        document.body.classList.remove('print-pdf');
                        """, completionHandler: nil)
                    self.restoreTOCTriggers()
                    vc.toastDismiss()

                    vc.finishPPTExport()

                    switch result {
                    case .success(let data):
                        let filename = note.getExportTitle() + "_PPT"
                        let repaired = PdfTextRepair.repair(data)
                        Self.saveToDownloadsWithFilename(data: repaired, extension: "pdf", filename: filename, viewController: vc)
                    case .failure:
                        vc.toastExport(status: false)
                    }
                }
            }
        }
    }

    /// HTML export renders the note directly and needs no preview view, so
    /// it works right after a new note is created, before any preview exists.
    public static func exportHtml() {
        guard let (vc, note) = ExportHosts.target() else { return }

        guard claimExport(vc) else { return }

        // The export flag must be on before the stylesheet is built, or the
        // export layout (fixed width, padding, export CSS) is never chosen.
        UserDefaultsManagement.isOnExportHtml = true
        defer { UserDefaultsManagement.isOnExportHtml = false }
        note.ensureContentLoaded()
        let rawBody = note.cleanMetaData(content: note.content.string)
        let markdown = WikilinkEditing.flattenForExport(in: rawBody)
        let css = HtmlManager.previewStyle(notePage: true)
        let useGithubLineBreak = UserDefaultsManagement.editorLineBreak == "Github"
        // A saved .html is opened from a file too, where YouTube shows Error
        // 153 without a Referer, so its frames go through the same relay as
        // the live preview (PDF, PNG and PPT export render that preview).
        let rendered =
            renderMarkdownHTML(markdown: markdown, useGithubLineBreak: useGithubLineBreak, documentLanguage: LanguageType.current.documentLanguage)
            .map(PreviewMedia.relayedYouTubeFrames) ?? markdown
        let page = (try? HtmlManager.htmlFromTemplate(rendered, css: css, currentName: vc.exportTitle, notePage: true)) ?? rendered
        let imagesStorage = note.project.url
        let filename = note.getExportTitle()

        // Reading and base64-encoding every local image blocked the main
        // thread for image-heavy notes; the template itself holds no images.
        Task { @MainActor in
            let completeHtml = await Task.detached(priority: .userInitiated) {
                HtmlManager.embedLocalImages(in: page, imagesStorage: imagesStorage)
            }.value
            isExporting = false
            exportStartTime = nil
            saveToDownloadsWithFilename(data: Data(completeHtml.utf8), extension: "html", filename: filename, viewController: vc)
        }
    }

    private static var activeWordExportController: WordExportController?

    /// Word (`.docx`) export renders the note offscreen in light mode and
    /// needs no open preview pane, so it works straight from Edit, Split, or
    /// Preview mode without disturbing dark mode or scroll position.
    public static func exportWord() {
        guard let (vc, note) = ExportHosts.target() else { return }
        guard claimExport(vc) else { return }

        vc.toastPersistent(message: "\(I18n.str("Exporting...")) 15%")
        let title = note.getExportTitle()
        let controller = WordExportController(note: note, title: title, baseURL: HtmlManager.previewBundleURL(), host: vc)
        activeWordExportController = controller
        controller.run { data in
            activeWordExportController = nil
            vc.toastDismiss()
            isExporting = false
            exportStartTime = nil
            guard let data else {
                vc.toastExport(status: false)
                return
            }
            saveToDownloadsWithFilename(data: data, extension: "docx", filename: title, viewController: vc)
        }
    }

    private func handleImageExportSuccess(image: NSImage, note: Note, viewController: ExportHost) {
        guard let tiffData = image.tiffRepresentation,
            let bitmapImage = NSBitmapImageRep(data: tiffData),
            let imageData = bitmapImage.representation(using: .png, properties: [:])
        else {
            viewController.toastExport(status: false)
            return
        }

        Self.saveToDownloadsWithFilename(data: imageData, extension: "png", filename: note.getExportTitle(), viewController: viewController)
    }

    // (obsolete) previously used helper methods removed after direct HTML export refactor

    /// How many half-second checks PNG export gives images and diagrams: 10s,
    /// as PDF export waits. At 3s a CDN image still loading went out as its
    /// grey box and turning arc.
    static let imageExportChecks = 20

    private func waitForImagesLoaded(progressUpdate: ((String) -> Void)? = nil, completion: @escaping () -> Void) {
        let checkImagesScript = HtmlManager.checkImagesScript
        var checkCount = 0
        let maxChecks = Self.imageExportChecks

        func checkImages() {
            checkCount += 1

            // Update progress message (30% to 80% range for image loading)
            if let progressUpdate = progressUpdate {
                let percent = min(30 + Int((Double(checkCount) / Double(maxChecks)) * 50), 80)
                progressUpdate("\(I18n.str("Exporting...")) \(percent)%")
            }

            if checkCount >= maxChecks {
                // What has not loaded goes out bare rather than as loading.
                evaluateJavaScript("(function() { \(HtmlManager.clearLoadingLookScript) return true; })()") { _, _ in
                    completion()
                }
                return
            }

            evaluateJavaScript(checkImagesScript) { result, _ in
                if let allImagesLoaded = result as? Bool, allImagesLoaded {
                    // Images loaded, show final progress
                    if let progressUpdate = progressUpdate {
                        progressUpdate("\(I18n.str("Exporting...")) 82%")
                    }
                    // Add additional delay to ensure layout and rendering are complete
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        completion()
                    }
                } else {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        checkImages()
                    }
                }
            }
        }

        checkImages()
    }

    /// True once the deck can print: the page has loaded (after the
    /// export's `?print-pdf` reload when one is awaited), reveal is ready and
    /// has laid out its PDF pages, DiagramHandler has set the slides'
    /// diagrams up and none is still drawing. A fixed 1.2s wait before a check of
    /// `readyState` alone printed Mermaid slides still blank.
    static func deckReadyScript(awaitingPrintPage: Bool) -> String {
        """
        (function() {
            if (document.readyState !== 'complete') return false;
            if (!document.body || document.body.offsetHeight === 0) return false;
            if (!window.Reveal) return false;
            if (\(awaitingPrintPage) && !/print-pdf/i.test(window.location.search)) return false;
            if (typeof Reveal.isReady === 'function' && !Reveal.isReady()) return false;
            // The print page lays the slides out as pages off the page and
            // puts them back a frame later; until then no diagram is counted.
            if (/print-pdf/i.test(window.location.search) && !document.querySelector('.reveal .pdf-page')) return false;
            // reveal is ready a timer before its ready event sets the diagrams up.
            if (!window.DiagramHandler || !DiagramHandler.slidesInitialized) return false;
            if ((\(HtmlManager.pendingDiagramsExpression)) > 0) return false;
            // Force print-friendly layout when exporting PPT
            if (!document.documentElement.classList.contains('print-pdf')) {
                document.documentElement.classList.add('print-pdf');
                document.body.classList.add('print-pdf');
            }
            if (typeof Reveal.layout === 'function') {
                Reveal.layout();
            }
            return true;
        })()
        """
    }

    /// The image export's check: the page has loaded and laid out.
    static let pageReadyScript = """
            (function() {
                if (document.readyState !== 'complete') return false;
                if (document.body.offsetHeight === 0) return false;
                if (window.Reveal) {
                    // Force print-friendly layout when exporting PPT
                    if (!document.documentElement.classList.contains('print-pdf')) {
                        document.documentElement.classList.add('print-pdf');
                        document.body.classList.add('print-pdf');
                    }
                    if (typeof Reveal.layout === 'function') {
                        Reveal.layout();
                    }
                }
                return true;
            })()
        """

    private func waitForWebViewReady(
        script readyScript: String = pageReadyScript, maxRetries: Int = 150, completion: @escaping (_ ready: Bool) -> Void
    ) {
        func checkReady(remaining: Int) {
            guard remaining > 0 else {
                completion(false)
                return
            }
            evaluateJavaScript(readyScript) { result, _ in
                if let isReady = result as? Bool, isReady {
                    // Additional small delay for final layout stabilization
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        completion(true)
                    }
                } else {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                        checkReady(remaining: remaining - 1)
                    }
                }
            }
        }

        checkReady(remaining: maxRetries)
    }

    // MARK: - Legacy Support
    // Removed old export result handlers - now integrated into unified export system

    // MARK: - File Save Methods
    static func saveToDownloadsWithFilename(data: Data, extension: String, filename: String, viewController vc: ExportHost) {

        // The write runs off the main thread and hands back only its outcome,
        // so the host never leaves the main actor.
        Task {
            let saved = await Task.detached(priority: .utility) { () -> Result<URL, Error>? in
                guard let downloadsURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else {
                    return nil
                }

                var fileURL = downloadsURL.appendingPathComponent(filename + "." + `extension`)

                // Check if file exists and create unique name if needed
                if FileManager.default.fileExists(atPath: fileURL.path) {
                    let formatter = DateFormatter()
                    formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
                    let timestamp = formatter.string(from: Date())
                    let uniqueFilename = "\(filename)_\(timestamp)"
                    fileURL = downloadsURL.appendingPathComponent(uniqueFilename + "." + `extension`)
                }

                do {
                    try data.write(to: fileURL, options: .atomic)
                    return .success(fileURL)
                } catch {
                    return .failure(error)
                }
            }.value

            switch saved {
            case .success(let url):
                vc.toastExported(to: url)
            case .failure:
                // Fallback: use save panel for sandboxed environments (e.g., App Store)
                Self.presentSavePanel(data: data, filename: filename, extension: `extension`, viewController: vc)
            case nil:
                vc.toastExport(status: false)
            }
        }
    }

    private static func presentSavePanel(data: Data, filename: String, extension: String, viewController: ExportHost) {
        let savePanel = NSSavePanel()
        savePanel.nameFieldStringValue = "\(filename).\(`extension`)"
        savePanel.allowedContentTypes = [UTType(filenameExtension: `extension`) ?? .data]
        savePanel.canCreateDirectories = true

        savePanel.begin { result in
            if result == NSApplication.ModalResponse.OK, let url = savePanel.url {
                do {
                    try data.write(to: url, options: .atomic)
                    viewController.toastExported(to: url)
                } catch {
                    viewController.toastExport(status: false)
                }
            } else if result == NSApplication.ModalResponse.cancel {
                // Cancelling used to only hide the toast, leaving the export
                // busy until relaunch: no further exports, no note switching.
                viewController.toastDismiss()
                viewController.endExport()
            } else {
                viewController.toastExport(status: false)
            }
        }
    }

    private func getContentHeight(completion: @escaping (CGFloat?) -> Void) {
        // Robust height calculation using several DOM properties
        let js = "(function(){var b=document.body,e=document.documentElement;return Math.max(b.scrollHeight,b.offsetHeight,e.clientHeight,e.scrollHeight,e.offsetHeight);})()"
        evaluateJavaScript(js) { result, _ in
            let height: CGFloat? = {
                if let h = result as? CGFloat { return h }
                if let h = result as? Double { return CGFloat(h) }
                if let h = result as? Int { return CGFloat(h) }
                return nil
            }()

            completion(height)
        }
    }

    private func getContentDimensions(completion: @escaping (_ height: CGFloat, _ width: CGFloat) -> Void) {
        // Special handling for PPT/reveal exports to avoid only capturing the first slide
        if UserDefaultsManagement.magicPPT || UserDefaultsManagement.isOnExportPPT {
            let js = """
                    (function() {
                        var slidesRoot = document.querySelector('.reveal .slides');
                        var config = window.Reveal && typeof Reveal.getConfig === 'function'
                            ? Reveal.getConfig()
                            : { height: 700, width: 960 };
                        var revealHeight = config.height || 700;
                        var revealWidth = config.width || 960;
                        var totalSlides = window.Reveal && typeof Reveal.getTotalSlides === 'function'
                            ? Reveal.getTotalSlides()
                            : 0;
                        var estimatedHeight = totalSlides > 0 ? totalSlides * revealHeight * 1.2 : 0;
                        var contentHeight = slidesRoot ? Math.max(slidesRoot.scrollHeight, slidesRoot.offsetHeight, estimatedHeight) : Math.max(document.body.scrollHeight, estimatedHeight);
                        var contentWidth = slidesRoot ? Math.max(slidesRoot.scrollWidth, slidesRoot.offsetWidth, revealWidth) : Math.max(document.body.scrollWidth, revealWidth);
                        return { h: contentHeight, w: contentWidth };
                    })();
                """
            evaluateJavaScript(js) { result, _ in
                if let dict = result as? [String: Any],
                    let hVal = dict["h"] as? Double,
                    let wVal = dict["w"] as? Double
                {
                    completion(CGFloat(hVal), CGFloat(wVal))
                    return
                }
                // Fallback if bridging fails
                self.getContentDimensionsFallback(completion: completion)
            }
            return
        }

        getContentDimensionsFallback(completion: completion)
    }

    // Prepare Reveal.js layout for accurate PDF capture
    private func preparePPTExportIfNeeded() {
        guard UserDefaultsManagement.magicPPT || UserDefaultsManagement.isOnExportPPT else {
            return
        }
        guard !hasPreparedPPTExport else { return }
        hasPreparedPPTExport = true

        let script = """
                (function() {
                    document.documentElement.classList.add('print-pdf');
                    document.body.classList.add('print-pdf');
                    if (window.Reveal) {
                        if (typeof Reveal.configure === 'function') {
                            Reveal.configure({ pdfMaxPagesPerSlide: 1 });
                        }
                        if (typeof Reveal.layout === 'function') {
                            Reveal.layout();
                        }
                    }
                })();
            """
        evaluateJavaScript(script, completionHandler: nil)
    }

    private func getContentDimensionsFallback(completion: @escaping (_ height: CGFloat, _ width: CGFloat) -> Void) {
        // Compute height first, then width to keep bridging simple and reliable
        getContentHeight { height in
            let h = height ?? self.bounds.height
            let jsWidth = "(function(){var b=document.body,e=document.documentElement;return Math.max(b.scrollWidth,b.offsetWidth,e.clientWidth,e.scrollWidth,e.offsetWidth);})()"
            self.evaluateJavaScript(jsWidth) { result, _ in
                var w: CGFloat = self.bounds.width
                if let ww = result as? CGFloat { w = ww } else if let ww = result as? Double { w = CGFloat(ww) } else if let ww = result as? Int { w = CGFloat(ww) }
                completion(h, w)
            }
        }
    }

    // MARK: - PDF Outline (heading bookmarks)

    struct PdfHeading {
        let level: Int
        let text: String
        let y: Double
    }

    /// Where an in-page link (`href="#id"`) leads: the element with that
    /// id, by the first line of its text and its offset in the page.
    struct PdfAnchor {
        let id: String
        let text: String
        let y: Double
    }

    struct HeadingExtractResult {
        let items: [PdfHeading]
        let totalHeight: Double
        var anchors: [PdfAnchor] = []
    }

    static let pdfHeadingExtractionScript = """
        (function() {
            var root = document.getElementById('write') || document.body;
            var total = Math.max(
                document.body ? document.body.scrollHeight : 0,
                document.documentElement ? document.documentElement.scrollHeight : 0
            );
            var list = [];
            root.querySelectorAll('h1, h2, h3, h4, h5, h6').forEach(function(h) {
                var rect = h.getBoundingClientRect();
                var text = (h.innerText || h.textContent || '').trim();
                if (!text) return;
                list.push({
                    level: parseInt(h.tagName.substring(1), 10),
                    text: text,
                    y: rect.top + window.scrollY
                });
            });
            // Where each in-page link leads, so the PDF can jump there.
            var anchors = [], seen = {};
            root.querySelectorAll('a[href^="#"]').forEach(function(a) {
                var id = a.getAttribute('href').slice(1);
                try { id = decodeURIComponent(id); } catch (e) {}
                if (!id || seen[id]) return;
                // As a click in the preview finds it: an id, a name, or the
                // GitHub-style slug of a heading (#getting-started).
                var target = document.getElementById(id) || document.getElementsByName(id)[0] ||
                    (window.MiaoYanCommon && MiaoYanCommon._slugTargets && MiaoYanCommon._slugTargets.get(id.toLowerCase()));
                if (!target) return;
                seen[id] = true;
                var line = (target.innerText || target.textContent || '').trim().split('\\n')[0].trim();
                anchors.push({ id: id, text: line, y: target.getBoundingClientRect().top + window.scrollY });
            });
            return { total: total, items: list, anchors: anchors };
        })();
        """

    static func parseHeadingExtractResult(_ raw: Any?) -> HeadingExtractResult {
        guard let dict = raw as? [String: Any] else {
            return HeadingExtractResult(items: [], totalHeight: 0)
        }
        let total = doubleValue(dict["total"])
        let rawItems = dict["items"] as? [[String: Any]] ?? []
        let items: [PdfHeading] = rawItems.compactMap { item in
            guard let level = item["level"] as? Int,
                let text = item["text"] as? String,
                !text.isEmpty,
                level >= 1, level <= 6
            else { return nil }
            return PdfHeading(level: level, text: text, y: doubleValue(item["y"]))
        }
        let anchors: [PdfAnchor] = (dict["anchors"] as? [[String: Any]] ?? []).compactMap { item in
            guard let id = item["id"] as? String, !id.isEmpty else { return nil }
            return PdfAnchor(id: id, text: item["text"] as? String ?? "", y: doubleValue(item["y"]))
        }
        return HeadingExtractResult(items: items, totalHeight: total, anchors: anchors)
    }

    private static func doubleValue(_ any: Any?) -> Double {
        if let v = any as? Double { return v }
        if let v = any as? Int { return Double(v) }
        if let v = any as? CGFloat { return Double(v) }
        if let v = any as? NSNumber { return v.doubleValue }
        return 0
    }

    // Stored property emulation for extensions
    private var hasPreparedPPTExport: Bool {
        get {
            (objc_getAssociatedObject(self, &AssociatedKeys.preparedPPTExport) as? Bool) ?? false
        }
        set {
            objc_setAssociatedObject(self, &AssociatedKeys.preparedPPTExport, newValue, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        }
    }

    @MainActor
    private enum AssociatedKeys {
        static var preparedPPTExport: UInt8 = 0
        static var pdfExportController: UInt8 = 0
    }
}

/// Captures a note as a 2x Retina PNG offscreen using vertical tiles so long
/// notes never exceed WebKit's 16,384px Metal texture limit and the main
/// window never flashes or resizes.
@MainActor
final class ImageExportController: NSObject {
    private let note: Note
    private let title: String
    private let baseURL: URL
    private weak var host: ExportHost?

    private var window: NSWindow?
    private var webView: WKWebView?
    private var navigationDelegate: Delegate?
    private var completion: ((Data?) -> Void)?
    private var indexURL: URL?
    private var timeoutWorkItem: DispatchWorkItem?
    private var finished = false
    private var hasLoaded = false
    private var mediaWaitAttempts = 0

    static let exportWidth: CGFloat = 860
    static let maxTileHeight: CGFloat = 4096
    static let maxDocumentHeight: CGFloat = 60_000
    private static let exportScale: CGFloat = 2.0
    private static let mediaWaitMaxAttempts = 80
    private static let exportTimeout: TimeInterval = 30.0
    static var loadLimit: TimeInterval = 12.0

    init(note: Note, title: String, baseURL: URL, host: ExportHost?) {
        self.note = note
        self.title = title
        self.baseURL = baseURL
        self.host = host
        super.init()
    }

    func run(completion: @escaping (Data?) -> Void) {
        self.completion = completion
        scheduleTimeout()
        buildOffscreenWebView()
        loadHTML()
    }

    private func scheduleTimeout() {
        let item = DispatchWorkItem { [weak self] in
            self?.finish(with: nil)
        }
        timeoutWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.exportTimeout, execute: item)
    }

    private func buildOffscreenWebView() {
        let userContent = WKUserContentController()
        let config = WKWebViewConfiguration()
        config.userContentController = userContent
        config.websiteDataStore = WKWebsiteDataStore.default()
        config.suppressesIncrementalRendering = false
        let prefs = WKWebpagePreferences()
        prefs.allowsContentJavaScript = true
        config.defaultWebpagePreferences = prefs
        LocalMediaSchemeHandler.install(on: config)

        let frame = NSRect(origin: .zero, size: NSSize(width: Self.exportWidth, height: 1200))
        let web = WKWebView(frame: frame, configuration: config)
        web.setValue(false, forKey: "drawsBackground")
        let isDark = UserDataService.instance.isDark
        web.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        let delegate = Delegate(owner: self)
        web.navigationDelegate = delegate
        self.navigationDelegate = delegate
        self.webView = web

        let win = NSWindow(
            contentRect: frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        win.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        win.isReleasedWhenClosed = false
        win.alphaValue = 0
        win.isOpaque = false
        win.backgroundColor = .clear
        win.contentView = web
        win.orderFrontRegardless()
        self.window = win
    }

    private func loadHTML() {
        _ = HtmlManager.ensurePreviewResourcesAvailable()
        let rendered =
            MPreviewView.previewHTML(
                markdown: note.getPrettifiedContent(),
                useGithubLineBreak: UserDefaultsManagement.editorLineBreak == "Github",
                imagesStorage: note.project.url) ?? ""
        let css = HtmlManager.previewStyle(notePage: true)
        let html = (try? HtmlManager.htmlFromTemplate(rendered, css: css, currentName: title, forceLightMode: false, notePage: true)) ?? ""
        guard html.count > 50 else {
            finish(with: nil)
            return
        }
        let url = baseURL.appendingPathComponent("image-export-\(UUID().uuidString).html")
        do {
            try html.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            finish(with: nil)
            return
        }
        indexURL = url
        webView?.loadFileURL(url, allowingReadAccessTo: baseURL)
        if let webView {
            StalledExportLoad.watch(webView, after: Self.loadLimit, keepsImages: true) { [weak self] in
                self?.didFinishNavigation()
            }
        }
    }

    fileprivate func didFinishNavigation() {
        guard !finished, !hasLoaded else { return }
        hasLoaded = true
        host?.toastUpdate(message: "\(I18n.str("Exporting...")) 30%")
        Task { @MainActor [weak self] in
            guard let self, !self.finished, let web = self.webView else { return }
            _ = await VideoPoster.swap(in: web) { LocalMediaSchemeHandler.file(for: $0) }
            guard !self.finished else { return }
            self.injectStylesAndWait()
        }
    }

    fileprivate func didFailNavigation() {
        finish(with: nil)
    }

    private func injectStylesAndWait() {
        guard !finished, let web = webView else {
            finish(with: nil)
            return
        }
        let isDark = UserDataService.instance.isDark
        let baseCSS = isDark ? HtmlManager.darkModeExportCSS() : HtmlManager.lightModeExportCSS()
        let trimmedBase = baseCSS.trimmingCharacters(in: .whitespacesAndNewlines).dropLast()
        let extraCSS = """
            #write {
                max-width: 760px !important;
                width: 100% !important;
                margin: 0 auto !important;
                padding: 32px 44px 40px !important;
                box-sizing: border-box !important;
            }
            html, body {
                overflow-x: hidden !important;
            }
            .toc-hover-trigger, .toc-pin-btn, #toc-red-dot-hint, .footnote-popover, .toc-nav, .heading-anchor {
                display: none !important;
                pointer-events: none !important;
            }
            .table-scroll { overflow: visible !important; }
            .heti table { min-width: 0 !important; width: 100% !important; table-layout: fixed !important; }
            """
        let sheet = "\(trimmedBase)\n\(extraCSS)\n}\n"
        let setupScript = """
            (function() {
                var style = document.createElement('style');
                style.id = 'miaoyan-image-export-style';
                style.textContent = \(HtmlManager.jsStringLiteral(sheet));
                document.head.appendChild(style);
                \(HtmlManager.unlazyImagesScript)
                \(MPreviewView.exportTitleScript(title: title))
                void document.body.offsetHeight;
                return true;
            })();
            """
        web.evaluateJavaScript(setupScript) { [weak self] _, _ in
            self?.waitForMedia()
        }
    }

    private func waitForMedia() {
        guard !finished, let web = webView else {
            finish(with: nil)
            return
        }
        web.evaluateJavaScript(PdfExportController.mediaReadyScript) { [weak self] result, _ in
            guard let self, !self.finished else { return }
            let ready = (result as? Bool) == true
            if ready || self.mediaWaitAttempts >= Self.mediaWaitMaxAttempts {
                self.host?.toastUpdate(message: "\(I18n.str("Exporting...")) 75%")
                web.evaluateJavaScript("(function() { \(HtmlManager.clearLoadingLookScript) \(PdfExportController.hideUndrawnVideosScript) return true; })()") { [weak self] _, _ in
                    self?.captureTiledPNG()
                }
            } else {
                self.mediaWaitAttempts += 1
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
                    self?.waitForMedia()
                }
            }
        }
    }

    private func captureTiledPNG() {
        guard !finished, let web = webView, let win = window else {
            finish(with: nil)
            return
        }
        Task { @MainActor [weak self] in
            guard let self, !self.finished else { return }
            let heightJS = "(function(){var b=document.body,e=document.documentElement;return Math.ceil(Math.max(b.scrollHeight,b.offsetHeight,e.scrollHeight,e.offsetHeight));})()"
            let rawHeight = (try? await web.evaluateJavaScript(heightJS)) as? NSNumber
            let totalHeight = min(Self.maxDocumentHeight, max(1, CGFloat(rawHeight?.doubleValue ?? 0)))
            let width = Self.exportWidth
            let viewportHeight = min(totalHeight, Self.maxTileHeight)

            let viewportSize = NSSize(width: width, height: viewportHeight)
            win.setContentSize(viewportSize)
            web.frame = NSRect(origin: .zero, size: viewportSize)
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !self.finished else { return }

            let pixelWidth = Int((width * Self.exportScale).rounded())
            let pixelHeight = Int((totalHeight * Self.exportScale).rounded())
            guard pixelWidth > 0, pixelHeight > 0 else {
                self.finish(with: nil)
                return
            }

            var tiles: [CaptureTile] = []
            var offsetY: CGFloat = 0
            while offsetY < totalHeight {
                guard !self.finished else { return }
                let tileHeight = min(Self.maxTileHeight, totalHeight - offsetY)
                let scrollJS = "(function(){ window.scrollTo(0, \(Double(offsetY))); void document.body.offsetHeight; return window.scrollY || document.documentElement.scrollTop || 0; })()"
                let actualYNum = (try? await web.evaluateJavaScript(scrollJS)) as? NSNumber
                let actualY = CGFloat(actualYNum?.doubleValue ?? Double(offsetY))
                try? await Task.sleep(nanoseconds: 80_000_000)

                let config = WKSnapshotConfiguration()
                config.rect = CGRect(x: 0, y: max(0, offsetY - actualY), width: width, height: tileHeight)
                config.afterScreenUpdates = true
                config.snapshotWidth = NSNumber(value: Double(width * Self.exportScale))

                let snapshot = try? await web.takeSnapshot(configuration: config)
                guard let nsImage = snapshot,
                    let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil)
                else {
                    self.finish(with: nil)
                    return
                }
                tiles.append(CaptureTile(offsetY: offsetY, tileHeight: tileHeight, image: cgImage))
                offsetY += tileHeight
            }

            self.host?.toastUpdate(message: "\(I18n.str("Exporting...")) 95%")
            let scale = Self.exportScale
            let pngData = await Task.detached(priority: .userInitiated) {
                Self.stitchPNG(tiles: tiles, pixelWidth: pixelWidth, pixelHeight: pixelHeight, totalHeight: totalHeight, scale: scale)
            }.value
            self.finish(with: pngData)
        }
    }

    struct CaptureTile: @unchecked Sendable {
        let offsetY: CGFloat
        let tileHeight: CGFloat
        let image: CGImage
    }

    nonisolated static func stitchPNG(
        tiles: [CaptureTile],
        pixelWidth: Int,
        pixelHeight: Int,
        totalHeight: CGFloat,
        scale: CGFloat
    ) -> Data? {
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil,
                width: pixelWidth,
                height: pixelHeight,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        else { return nil }

        for tile in tiles {
            let drawY = (totalHeight - tile.offsetY - tile.tileHeight) * scale
            let drawHeight = tile.tileHeight * scale
            let rect = CGRect(x: 0, y: drawY, width: CGFloat(pixelWidth), height: drawHeight)
            context.draw(tile.image, in: rect)
        }
        guard let stitched = context.makeImage() else { return nil }
        let rep = NSBitmapImageRep(cgImage: stitched)
        return rep.representation(using: .png, properties: [:])
    }

    private func finish(with data: Data?) {
        guard !finished else { return }
        finished = true
        timeoutWorkItem?.cancel()
        timeoutWorkItem = nil
        teardown()
        let callback = completion
        completion = nil
        callback?(data)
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

    private final class Delegate: NSObject, WKNavigationDelegate {
        weak var owner: ImageExportController?
        init(owner: ImageExportController) { self.owner = owner }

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
