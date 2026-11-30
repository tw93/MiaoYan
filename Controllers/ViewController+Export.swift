import Cocoa
import MiaoYanCore
import SwiftUI
import WebKit

// MARK: - Export and Toast Surface
extension ViewController {
    func exportFile(type: String) {
        sessionIsExporting = true
        shouldRestorePreviewAfterExport = false

        if type == "Html" {
            sessionIsExportingHTML = true
            MPreviewView.exportHtml()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                self.sessionIsExporting = false
                self.sessionIsExportingHTML = false
            }
            return
        }

        if !shouldShowPreview {
            enablePreview()
            shouldRestorePreviewAfterExport = true
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            switch type {
            case "Image":
                self.editArea.markdownView?.exportImage()
            case "PDF":
                self.editArea.markdownView?.exportPdf()
            default:
                break
            }
        }
    }

    func presentShareCardSheet() {
        guard let note = notesTableView?.getSelectedNote(), let window = view.window else { return }
        MacShareCardSheet.present(for: note, in: window) { [weak self] message, isSuccess in
            self?.toast(message: message, style: isSuccess ? .success : .failure)
        }
    }

    public func toastExport(status: Bool) {
        if status {
            toast(message: I18n.str("Saved to Downloads"), style: .success)
        } else {
            toast(message: I18n.str("Export failed"), style: .failure)
        }
        endExport()
    }

    public func endExport() {
        sessionIsExporting = false
        sessionIsExportingPPT = false
        sessionIsExportingHTML = false
        shouldDisablePPTAfterExport = false
        if shouldRestorePreviewAfterExport {
            disablePreview()
            shouldRestorePreviewAfterExport = false
        }
    }

    public func toastNoTitle() {
        toast(message: I18n.str("No note has this title"), style: .failure)
    }

    public func toastMoreTitle() {
        toast(message: I18n.str("Several notes share this title. Showing search results"), style: .failure)
    }

    public func toastImageSet(name: String) {
        toast(message: String(format: I18n.str("Install and set up %@ first"), name), style: .failure)
    }
}

extension ViewController: ExportHost {
    var exportNote: Note? { notesTableView.getSelectedNote() }
    var exportTitle: String { titleLabel.stringValue }

    func finishPPTExport() {
        guard shouldDisablePPTAfterExport else { return }
        disableMiaoYanPPT()
        shouldDisablePPTAfterExport = false
    }
}

// MARK: - Kami Social Share Card Studio (Mac)

enum MacShareCardMode: String, CaseIterable, Identifiable {
    case long
    case cards
    var id: String { rawValue }
}

/// Kami's 9 warm social-card papers (`ShareImageRenderer.Paper` on iOS), kept
/// identical in contrast and hex values across Mac and iPhone.
enum MacShareCardPaper: String, CaseIterable, Identifiable {
    case paper, parchment, char, pine, ink, teal, olive, espresso, crimson
    var id: String { rawValue }

    struct Palette: Equatable {
        let bg: Int
        let fg: Int
        let accent: Int
        let muted: Int
        let line: Int
    }

    var palette: Palette {
        switch self {
        case .paper: return Palette(bg: 0xFDFCF9, fg: 0x27231D, accent: 0x1C5D33, muted: 0x6E6658, line: 0xE6E3DC)
        case .parchment: return Palette(bg: 0xF5F4ED, fg: 0x141413, accent: 0x1B365D, muted: 0x6B6A64, line: 0xD1D0CA)
        case .char: return Palette(bg: 0x1E1D1B, fg: 0xF2F0EA, accent: 0xD4C4A0, muted: 0xA8A49A, line: 0x403F3C)
        case .pine: return Palette(bg: 0x1C3A29, fg: 0xEEF0E6, accent: 0xB5CFA4, muted: 0x8FA593, line: 0x3E5747)
        case .ink: return Palette(bg: 0x1B365D, fg: 0xF3F1E8, accent: 0xB9C6D8, muted: 0x8E9DB3, line: 0x3E5473)
        case .teal: return Palette(bg: 0x134857, fg: 0xEEF2EF, accent: 0xA8D0CF, muted: 0x8FB0B4, line: 0x36636F)
        case .olive: return Palette(bg: 0x2B3326, fg: 0xECE8DA, accent: 0xBDB38C, muted: 0x9A9883, line: 0x4A5043)
        case .espresso: return Palette(bg: 0x3A2A20, fg: 0xF2E9DC, accent: 0xD9B48A, muted: 0xA8957F, line: 0x57493E)
        case .crimson: return Palette(bg: 0x5A1F17, fg: 0xF4EBE2, accent: 0xE6BCA6, muted: 0xBD968A, line: 0x734037)
        }
    }

    var swatchColor: NSColor { Self.nsColor(palette.bg) }
    var ringColor: NSColor { Self.nsColor(palette.accent) }

    static func nsColor(_ hex: Int) -> NSColor {
        NSColor(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1)
    }

    static func cssHex(_ hex: Int) -> String {
        String(format: "#%06x", hex)
    }
}

struct MacShareCardOptions: Equatable {
    var mode: MacShareCardMode = .long
    var paper: MacShareCardPaper = .paper
    var showsTitle = true
    var showsSignature = true
}

@MainActor
enum MacShareCardHTMLBuilder {
    static let birdSVG =
        #"<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round">"#
        + #"<path d="M16 7h.01"/><path d="M3.4 18H12a8 8 0 0 0 8-8V7a4 4 0 0 0-7.28-2.3L2 20"/><path d="m20 7 2 .5-2 .5"/><path d="M10 18v3"/><path d="M14 17.75V21"/><path d="M7 18a6 6 0 0 0 3.84-10.61"/></svg>"#

    static func build(title: String, markdown: String, assetRoot: URL, options: MacShareCardOptions) -> String {
        let useGithub = UserDefaultsManagement.editorLineBreak == "Github"
        let rawBody = renderMarkdownHTML(markdown: markdown, useGithubLineBreak: useGithub) ?? ""
        let resolvedBody = rewriteLocalAssetURLs(in: rawBody, assetRoot: assetRoot)
        let p = options.paper.palette
        let bg = MacShareCardPaper.cssHex(p.bg)
        let fg = MacShareCardPaper.cssHex(p.fg)
        let accent = MacShareCardPaper.cssHex(p.accent)
        let muted = MacShareCardPaper.cssHex(p.muted)
        let line = MacShareCardPaper.cssHex(p.line)
        let escapedTitle = escapeHTML(title)
        let fontStack = FontCatalog.fontStack(forStored: UserDefaultsManagement.previewFontName)
        let brandName = escapeHTML(I18n.str("MiaoYan"))
        let brandBadge = "<span class=\"card-brand\">\(birdSVG)<span>\(brandName)</span></span>"
        let titleHTML = options.showsTitle && !escapedTitle.isEmpty ? "<h1 class=\"card-doc-title\">\(escapedTitle)</h1>" : ""
        let sigHTML = options.showsSignature ? "<div class=\"card-sig\">\(brandBadge)</div>" : ""

        let isDarkPaper = options.paper != .paper && options.paper != .parchment
        let alertPaletteCSS =
            isDarkPaper
            ? """
            .markdown-alert-note { --alert-color: #6ea8fe; --alert-bg: rgba(110, 168, 254, 0.14); }
            .markdown-alert-tip { --alert-color: #63c778; --alert-bg: rgba(99, 199, 120, 0.14); }
            .markdown-alert-important { --alert-color: #c29ffa; --alert-bg: rgba(194, 159, 250, 0.14); }
            .markdown-alert-warning { --alert-color: #e3b341; --alert-bg: rgba(227, 179, 65, 0.14); }
            .markdown-alert-caution { --alert-color: #ff7b72; --alert-bg: rgba(255, 123, 114, 0.14); }
            """
            : """
            .markdown-alert-note { --alert-color: #0969da; --alert-bg: rgba(9, 105, 218, 0.06); }
            .markdown-alert-tip { --alert-color: #1a7f37; --alert-bg: rgba(26, 127, 55, 0.06); }
            .markdown-alert-important { --alert-color: #8250df; --alert-bg: rgba(130, 80, 223, 0.06); }
            .markdown-alert-warning { --alert-color: #9a6700; --alert-bg: rgba(154, 103, 0, 0.06); }
            .markdown-alert-caution { --alert-color: #cf222e; --alert-bg: rgba(207, 34, 46, 0.06); }
            """

        return """
            <!doctype html>
            <html><head><meta charset="utf-8">
            <style>
            :root { --bg: \(bg); --fg: \(fg); --accent: \(accent); --muted: \(muted); --line: \(line); }
            * { box-sizing: border-box; }
            html, body { margin: 0; padding: 0; width: 360px; background: var(--bg); color: var(--fg);
                font-family: \(fontStack);
                font-size: 15px; line-height: 1.66; -webkit-font-smoothing: antialiased; }
            #long-wrap { padding: 30px 28px 28px; }
            .card-page { width: 360px; height: 480px; padding: 30px 28px 24px; background: var(--bg);
                display: flex; flex-direction: column; justify-content: space-between; overflow: hidden; }
            .card-content { flex: 1; overflow: hidden; }
            .card-doc-title { font-size: 21px; line-height: 1.35; font-weight: 700; margin: 0 0 16px; color: var(--fg); }
            h1, h2, h3, h4 { color: var(--fg); line-height: 1.38; margin: 16px 0 8px; }
            h1 { font-size: 19px; } h2 { font-size: 17px; } h3, h4 { font-size: 15.5px; }
            p, ul, ol, pre, blockquote, table { margin: 0 0 12px; }
            ul, ol { padding-left: 20px; }
            li { margin-bottom: 4px; }
            a { color: var(--accent); text-decoration: none; }
            mark { background: rgba(232, 185, 49, 0.30); color: inherit; padding: 0.06em 0.24em; border-radius: 3px; }
            code { font-family: ui-monospace, SFMono-Regular, Menlo, monospace; font-size: 0.88em;
                background: rgba(127,127,127,0.12); padding: 2px 5px; border-radius: 4px; }
            pre { background: rgba(127,127,127,0.10); padding: 11px 13px; border-radius: 8px; overflow: hidden; white-space: pre-wrap; word-break: break-word; }
            pre code { background: none; padding: 0; }
            blockquote { position: relative; padding-left: 13px; color: var(--muted); }
            blockquote::before { content: ""; position: absolute; left: 0; top: 3px; bottom: 3px; width: 3px; border-radius: 1.5px; background: var(--line); }
            .markdown-alert { margin: 0 0 12px; padding: 8px 12px; border-radius: 6px;
                border-left: 3px solid var(--alert-color, var(--accent)); background: var(--alert-bg, rgba(127,127,127,0.08)); }
            .markdown-alert p { margin: 0 0 4px; }
            .markdown-alert p:last-child { margin-bottom: 0; }
            .markdown-alert .markdown-alert-title { display: flex; align-items: center; gap: 6px; font-weight: 600;
                font-size: 13.5px; color: var(--alert-color, var(--accent)); margin: 0 0 4px; }
            .markdown-alert .markdown-alert-icon { width: 14px; height: 14px; fill: currentColor; flex-shrink: 0; }
            \(alertPaletteCSS)
            hr { border: 0; border-top: 0.5px solid var(--line); margin: 14px 0; }
            img { max-width: 100%; height: auto; border-radius: 6px; display: block; margin: 10px 0; }
            table { width: 100%; border-collapse: collapse; font-size: 13px; }
            th, td { border: 0.5px solid var(--line); padding: 5px 8px; text-align: left; }
            .card-brand { display: inline-flex; align-items: center; gap: 5px; color: var(--accent); }
            .card-brand svg { width: 14px; height: 14px; flex: none; }
            .card-foot { display: flex; align-items: center; justify-content: space-between;
                padding-top: 10px; border-top: 0.5px solid var(--line); font-size: 12px; color: var(--muted); }
            .card-idx { font-variant-numeric: tabular-nums; }
            .card-sig { margin-top: 18px; padding-top: 10px; border-top: 0.5px solid var(--line);
                font-size: 12px; color: var(--muted); display: flex; justify-content: flex-end; }
            </style></head>
            <body>
            <div id="long-wrap">\(titleHTML)<div id="card-body">\(resolvedBody)</div>\(sigHTML)</div>
            </body></html>
            """
    }

    static func rewriteLocalAssetURLs(in html: String, assetRoot: URL) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"src="(\/?(?:i|files)\/[^"]+)""#) else {
            return html
        }
        let ns = html as NSString
        var out = html
        let matches = regex.matches(in: html, options: [], range: NSRange(location: 0, length: ns.length))
        for match in matches.reversed() {
            let rawRel = ns.substring(with: match.range(at: 1))
            let trimmed = rawRel.hasPrefix("/") ? String(rawRel.dropFirst()) : rawRel
            let decoded = trimmed.removingPercentEncoding ?? trimmed
            let fileURL = assetRoot.appendingPathComponent(decoded)
            let mediaURL = HtmlManager.localMediaURL(forPath: fileURL.path)
            let replacement = "src=\"\(mediaURL)\""
            if let range = Range(match.range, in: out) {
                out.replaceSubrange(range, with: replacement)
            }
        }
        return out
    }

    static func escapeHTML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}

@MainActor
final class MacShareCardRenderer: NSObject, WKNavigationDelegate {
    static let logicalWidth: CGFloat = 360
    static let cardLogicalHeight: CGFloat = 480
    static let outputPixelWidth: NSNumber = 1080

    @MainActor
    private final class NavigationWaiter: NSObject, WKNavigationDelegate {
        private var continuation: CheckedContinuation<Void, Never>?

        func wait(for webView: WKWebView, html: String, baseURL: URL?) async {
            webView.navigationDelegate = self
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                self.continuation = cont
                webView.loadHTMLString(html, baseURL: baseURL)
            }
        }

        private func finish() {
            continuation?.resume()
            continuation = nil
        }

        nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            Task { @MainActor in self.finish() }
        }

        nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            Task { @MainActor in self.finish() }
        }

        nonisolated func webView(
            _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error
        ) {
            Task { @MainActor in self.finish() }
        }

        nonisolated func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            Task { @MainActor in self.finish() }
        }
    }

    func render(title: String, markdown: String, assetRoot: URL, options: MacShareCardOptions) async -> [NSImage] {
        let html = MacShareCardHTMLBuilder.build(
            title: title, markdown: markdown, assetRoot: assetRoot, options: options)
        let config = WKWebViewConfiguration()
        LocalMediaSchemeHandler.install(on: config)
        let webView = WKWebView(
            frame: NSRect(x: 0, y: 0, width: Self.logicalWidth, height: Self.cardLogicalHeight),
            configuration: config)
        webView.appearance = NSAppearance(named: .aqua)

        let waiter = NavigationWaiter()
        await waiter.wait(for: webView, html: html, baseURL: nil)
        guard !Task.isCancelled else { return [] }

        _ = try? await webView.evaluateJavaScript(
            """
            Promise.all(Array.from(document.images).map(img =>
                img.decode ? img.decode().catch(() => {}) : Promise.resolve()
            ))
            """
        )
        try? await Task.sleep(nanoseconds: 30_000_000)
        guard !Task.isCancelled else { return [] }

        if options.mode == .long {
            let heightValue = try? await webView.evaluateJavaScript(
                "Math.min(9600, Math.max(200, Math.ceil(document.documentElement.scrollHeight)))")
            let height = CGFloat((heightValue as? NSNumber)?.doubleValue ?? 480)
            webView.frame = NSRect(x: 0, y: 0, width: Self.logicalWidth, height: height)
            try? await Task.sleep(nanoseconds: 40_000_000)
            guard !Task.isCancelled,
                let shot = await snapshot(webView, rect: NSRect(x: 0, y: 0, width: Self.logicalWidth, height: height))
            else {
                return []
            }
            return [shot]
        } else {
            let showsSig = options.showsSignature ? "true" : "false"
            let brandName = MacShareCardHTMLBuilder.escapeHTML(I18n.str("MiaoYan"))
            let brandMarkupLiteral = HtmlManager.jsStringLiteral(
                "<span class=\"card-brand\">\(MacShareCardHTMLBuilder.birdSVG)<span>\(brandName)</span></span><span class=\"card-idx\"></span>"
            )
            let paginateJS = """
                (function() {
                    const wrap = document.getElementById('long-wrap');
                    const titleEl = wrap.querySelector('.card-doc-title');
                    const bodyEl = document.getElementById('card-body');
                    const blocks = Array.from(bodyEl.children);
                    if (blocks.length === 0 && bodyEl.textContent.trim().length > 0) {
                        const p = document.createElement('p');
                        p.textContent = bodyEl.textContent;
                        blocks.push(p);
                    }
                    document.body.innerHTML = '';
                    const pages = [];
                    function makePage(includeTitle) {
                        const page = document.createElement('div');
                        page.className = 'card-page';
                        const content = document.createElement('div');
                        content.className = 'card-content';
                        if (includeTitle && titleEl) { content.appendChild(titleEl.cloneNode(true)); }
                        page.appendChild(content);
                        if (\(showsSig)) {
                            const foot = document.createElement('div');
                            foot.className = 'card-foot';
                            foot.innerHTML = \(brandMarkupLiteral);
                            page.appendChild(foot);
                        }
                        document.body.appendChild(page);
                        pages.push({ page, content });
                        return pages[pages.length - 1];
                    }
                    let current = makePage(true);
                    const maxCards = 24;
                    for (const block of blocks) {
                        current.content.appendChild(block);
                        if (current.content.scrollHeight > current.content.clientHeight + 2 && current.content.children.length > 1) {
                            current.content.removeChild(block);
                            if (pages.length >= maxCards) { break; }
                            current = makePage(false);
                            current.content.appendChild(block);
                        }
                    }
                    pages.forEach((p, idx) => {
                        const badge = p.page.querySelector('.card-idx');
                        if (badge) { badge.textContent = pages.length > 1 ? (idx + 1) + ' / ' + pages.length : ''; }
                    });
                    return pages.length;
                })();
                """
            let countVal = try? await webView.evaluateJavaScript(paginateJS)
            let count = max(1, min(24, (countVal as? NSNumber)?.intValue ?? 1))
            let totalHeight = CGFloat(count) * Self.cardLogicalHeight
            webView.frame = NSRect(x: 0, y: 0, width: Self.logicalWidth, height: totalHeight)
            try? await Task.sleep(nanoseconds: 50_000_000)
            var output: [NSImage] = []
            for idx in 0..<count {
                guard !Task.isCancelled else { return [] }
                let rect = NSRect(
                    x: 0, y: CGFloat(idx) * Self.cardLogicalHeight,
                    width: Self.logicalWidth, height: Self.cardLogicalHeight)
                if let img = await snapshot(webView, rect: rect) {
                    output.append(img)
                }
            }
            return output
        }
    }

    private func snapshot(_ webView: WKWebView, rect: NSRect) async -> NSImage? {
        let cfg = WKSnapshotConfiguration()
        cfg.rect = rect
        cfg.snapshotWidth = Self.outputPixelWidth
        return try? await webView.takeSnapshot(configuration: cfg)
    }
}

@MainActor
enum MacShareCardSheet {
    static func present(
        for note: Note,
        in parentWindow: NSWindow,
        onToast: @escaping (String, Bool) -> Void
    ) {
        note.ensureContentLoaded()
        let title = note.getTitleWithoutLabel()
        let markdown = note.getPrettifiedContent()
        let assetRoot = note.project.url

        let sheetWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 640),
            styleMask: [.titled],
            backing: .buffered,
            defer: false)
        sheetWindow.isReleasedWhenClosed = false

        let view = MacShareCardSheetView(
            title: title,
            markdown: markdown,
            assetRoot: assetRoot,
            onClose: {
                parentWindow.endSheet(sheetWindow)
            },
            onToast: { msg, ok in
                parentWindow.endSheet(sheetWindow)
                onToast(msg, ok)
            })
        sheetWindow.contentViewController = NSHostingController(rootView: view)
        parentWindow.beginSheet(sheetWindow)
    }
}

private struct MacShareCardSheetView: View {
    let title: String
    let markdown: String
    let assetRoot: URL
    let onClose: () -> Void
    let onToast: (String, Bool) -> Void

    @AppStorage("MacShareCard.mode") private var modeRaw = MacShareCardMode.long.rawValue
    @AppStorage("MacShareCard.paper") private var paperRaw = MacShareCardPaper.paper.rawValue
    @AppStorage("MacShareCard.title") private var showsTitle = true
    @AppStorage("MacShareCard.signature") private var showsSignature = true

    @State private var images: [NSImage] = []
    @State private var currentCard = 0
    @State private var isRendering = false
    @State private var renderer = MacShareCardRenderer()

    private var options: MacShareCardOptions {
        MacShareCardOptions(
            mode: MacShareCardMode(rawValue: modeRaw) ?? .long,
            paper: MacShareCardPaper(rawValue: paperRaw) ?? .paper,
            showsTitle: showsTitle,
            showsSignature: showsSignature)
    }

    var body: some View {
        VStack(spacing: 0) {
            previewArea
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            controlsArea
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
        }
        .frame(width: 520, height: 640)
        .background(SwiftUI.Color(nsColor: Theme.paper))
        .task(id: options) {
            isRendering = true
            let rendered = await renderer.render(
                title: title, markdown: markdown, assetRoot: assetRoot, options: options)
            guard !Task.isCancelled else { return }
            images = rendered
            currentCard = 0
            isRendering = false
        }
    }

    @ViewBuilder
    private var previewArea: some View {
        ZStack {
            if images.isEmpty && isRendering {
                ProgressView()
            } else if options.mode == .cards, !images.isEmpty {
                let safeIdx = min(max(currentCard, 0), images.count - 1)
                VStack(spacing: 10) {
                    SwiftUI.Image(nsImage: images[safeIdx])
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: Theme.Metrics.selectionCornerRadius, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.Metrics.selectionCornerRadius, style: .continuous)
                                .strokeBorder(SwiftUI.Color(nsColor: Theme.noteRowHairline), lineWidth: 0.5)
                        )
                        .padding(.horizontal, 44)
                        .padding(.top, 20)
                    if images.count > 1 {
                        HStack(spacing: 14) {
                            Button {
                                currentCard = max(0, safeIdx - 1)
                            } label: {
                                Text("‹").font(.system(size: 15, weight: .medium))
                            }
                            .disabled(safeIdx == 0)
                            Text("\(safeIdx + 1) / \(images.count)")
                                .font(.system(size: 12))
                                .foregroundStyle(SwiftUI.Color(nsColor: Theme.Ink.secondary))
                            Button {
                                currentCard = min(images.count - 1, safeIdx + 1)
                            } label: {
                                Text("›").font(.system(size: 15, weight: .medium))
                            }
                            .disabled(safeIdx >= images.count - 1)
                        }
                        .padding(.bottom, 10)
                    }
                }
            } else if let first = images.first {
                ScrollView {
                    SwiftUI.Image(nsImage: first)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 340)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.Metrics.selectionCornerRadius, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.Metrics.selectionCornerRadius, style: .continuous)
                                .strokeBorder(SwiftUI.Color(nsColor: Theme.noteRowHairline), lineWidth: 0.5)
                        )
                        .padding(.vertical, 22)
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private var controlsArea: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                Picker("", selection: $modeRaw) {
                    Text(I18n.str("Long Image")).tag(MacShareCardMode.long.rawValue)
                    Text(I18n.str("Cards")).tag(MacShareCardMode.cards.rawValue)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()

                Spacer()

                Toggle(I18n.str("Title"), isOn: $showsTitle)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 12))
                Toggle(I18n.str("Signature"), isOn: $showsSignature)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 12))
            }

            HStack(spacing: 10) {
                ForEach(MacShareCardPaper.allCases) { item in
                    let active = options.paper == item
                    Button {
                        paperRaw = item.rawValue
                    } label: {
                        Circle()
                            .fill(SwiftUI.Color(nsColor: item.swatchColor))
                            .frame(width: 22, height: 22)
                            .overlay(
                                Circle().strokeBorder(
                                    active ? SwiftUI.Color(nsColor: Theme.brand) : SwiftUI.Color(nsColor: Theme.noteRowHairline),
                                    lineWidth: active ? 2 : 0.5)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.rawValue.capitalized)
                }
                Spacer()
            }

            HStack(spacing: 10) {
                Button(I18n.str("Cancel")) {
                    onClose()
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button(I18n.str("Copy")) {
                    copyCurrentImage()
                }
                .disabled(images.isEmpty || isRendering)

                Button(I18n.str("Save")) {
                    saveImagesToDownloads()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(images.isEmpty || isRendering)
            }
        }
    }

    private func pngData(of image: NSImage) -> Data? {
        guard let tiff = image.tiffRepresentation,
            let rep = NSBitmapImageRep(data: tiff)
        else { return nil }
        return rep.representation(using: .png, properties: [:])
    }

    private func copyCurrentImage() {
        let idx = min(max(currentCard, 0), max(0, images.count - 1))
        guard images.indices.contains(idx), let png = pngData(of: images[idx]) else {
            onToast(I18n.str("Export failed"), false)
            return
        }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setData(png, forType: .png)
        onToast(I18n.str("Copied to clipboard"), true)
    }

    private func writeImages(to directory: URL, safeStem: String) -> Bool {
        var ok = true
        for (idx, image) in images.enumerated() {
            guard let png = pngData(of: image) else {
                ok = false
                continue
            }
            let suffix = images.count > 1 ? "-\(idx + 1)" : ""
            var target = directory.appendingPathComponent("\(safeStem)\(suffix).png")
            var bump = 2
            while FileManager.default.fileExists(atPath: target.path) {
                target = directory.appendingPathComponent("\(safeStem)\(suffix)-\(bump).png")
                bump += 1
            }
            do {
                try png.write(to: target, options: .atomic)
            } catch {
                ok = false
            }
        }
        return ok
    }

    private func saveImagesToDownloads() {
        guard !images.isEmpty else {
            onToast(I18n.str("Export failed"), false)
            return
        }
        let safeStem = (title.isEmpty ? "MiaoYan-Card" : title)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        if let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first,
            writeImages(to: downloads, safeStem: safeStem)
        {
            onToast(I18n.str("Saved to Downloads"), true)
            return
        }
        if images.count == 1, let first = images.first, let png = pngData(of: first) {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.png]
            panel.nameFieldStringValue = "\(safeStem).png"
            guard panel.runModal() == .OK, let target = panel.url else { return }
            do {
                try png.write(to: target, options: .atomic)
                onToast(I18n.str("Saved to Downloads"), true)
            } catch {
                onToast(I18n.str("Export failed"), false)
            }
        } else {
            let panel = NSOpenPanel()
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.canCreateDirectories = true
            guard panel.runModal() == .OK, let dir = panel.url else { return }
            let ok = writeImages(to: dir, safeStem: safeStem)
            onToast(I18n.str(ok ? "Saved to Downloads" : "Export failed"), ok)
        }
    }
}
