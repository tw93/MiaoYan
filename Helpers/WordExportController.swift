import AppKit
import Foundation
import MiaoYanCore
import WebKit

/// Renders a note to a styled `.docx` archive offscreen in light mode using the
/// bundled `docx.min.js` + `word-export.js` engine. Works directly from Edit,
/// Split, or Preview mode without disturbing the live preview or dark theme,
/// and embeds both local `/i/` images (sandbox-safe via `LocalMediaSchemeHandler`)
/// and remote `https?://` images (fetched natively to bypass browser CORS).
@MainActor
final class WordExportController: NSObject {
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
    private var mediaWaitAttempts = 0

    private static let mediaWaitMaxAttempts = 80  // 80 * 120ms ≈ 9.6s
    private static let exportTimeout: TimeInterval = 30.0
    private static let pageSize = NSSize(width: 680, height: 900)
    nonisolated private static let maxRemoteImageBytes = 15 * 1024 * 1024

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

    // MARK: - Setup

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

        let frame = NSRect(origin: .zero, size: Self.pageSize)
        let web = WKWebView(frame: frame, configuration: config)
        web.setValue(false, forKey: "drawsBackground")
        let delegate = Delegate(owner: self)
        web.navigationDelegate = delegate
        self.navigationDelegate = delegate
        self.webView = web

        let win = PdfExportController.makeOffscreenWindow(contentRect: frame)
        win.contentView = web
        win.orderFrontRegardless()
        self.window = win
    }

    private func loadHTML() {
        _ = HtmlManager.ensurePreviewResourcesAvailable()
        let html = Self.buildLightModeHTML(for: note, title: title)
        guard html.count > 50 else {
            finish(with: nil)
            return
        }
        let url = baseURL.appendingPathComponent("word-export-\(UUID().uuidString).html")
        do {
            try html.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            AppDelegate.trackError(error, context: "WordExportController.loadHTML.write")
            finish(with: nil)
            return
        }
        indexURL = url
        webView?.loadFileURL(url, allowingReadAccessTo: baseURL)
    }

    /// Always renders in light mode with frontmatter stripped and wikilinks
    /// flattened, so dark-mode sessions still export clean black-on-white Word
    /// documents with light Mermaid/Markmap/code palettes.
    static func buildLightModeHTML(for note: Note, title: String) -> String {
        let rawMarkdown = note.getPrettifiedContent()
        let plainWikilinks = WikilinkEditing.flattenForExport(in: rawMarkdown)
        let useGithubLineBreak = UserDefaultsManagement.editorLineBreak == "Github"
        let rendered =
            renderMarkdownHTML(
                markdown: plainWikilinks,
                useGithubLineBreak: useGithubLineBreak,
                documentLanguage: LanguageType.current.documentLanguage
            ) ?? plainWikilinks
        let withMedia = HtmlManager.processImages(in: rendered, imagesStorage: note.project.url)
        let css = HtmlManager.previewStyle()
        return (try? HtmlManager.htmlFromTemplate(withMedia, css: css, currentName: title, forceLightMode: true)) ?? ""
    }

    // MARK: - Post-load pipeline

    fileprivate func didFinishNavigation() {
        guard !finished else { return }
        host?.toastUpdate(message: "\(I18n.str("Exporting...")) 35%")
        Task { @MainActor [weak self] in
            guard let self, !self.finished, let web = self.webView else { return }
            _ = await VideoPoster.swap(in: web) { LocalMediaSchemeHandler.file(for: $0) }
            guard !self.finished else { return }
            self.waitForMedia()
        }
    }

    fileprivate func didFailNavigation() {
        finish(with: nil)
    }

    private func waitForMedia() {
        guard !finished, let web = webView else {
            finish(with: nil)
            return
        }
        let checkJS = """
            (function() {
                if (document.readyState !== 'complete') return false;
                var imgs = document.querySelectorAll('img');
                for (var i = 0; i < imgs.length; i++) {
                    if (!imgs[i].complete) return false;
                }
                if ((\(HtmlManager.pendingDiagramsExpression)) > 0) return false;
                if (!(\(PdfExportController.videosSettledExpression))) return false;
                return true;
            })();
            """
        web.evaluateJavaScript(checkJS) { [weak self] result, _ in
            guard let self, !self.finished else { return }
            let ready = (result as? Bool) == true
            if ready || self.mediaWaitAttempts >= Self.mediaWaitMaxAttempts {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
                    self?.generateDocx()
                }
            } else {
                self.mediaWaitAttempts += 1
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
                    self?.waitForMedia()
                }
            }
        }
    }

    private func generateDocx() {
        guard !finished, let web = webView else {
            finish(with: nil)
            return
        }
        host?.toastUpdate(message: "\(I18n.str("Exporting...")) 60%")
        Task { @MainActor [weak self] in
            guard let self, !self.finished else { return }
            do {
                try await self.injectExportScripts(into: web)
                let rawSources = try await web.evaluateJavaScript("window.MiaoYanWordExport ? window.MiaoYanWordExport.collectImageSources() : []")
                let sources = rawSources as? [String] ?? []

                self.host?.toastUpdate(message: "\(I18n.str("Exporting...")) 75%")
                let images = await Self.resolveImageBytes(for: sources)
                guard !self.finished else { return }

                self.host?.toastUpdate(message: "\(I18n.str("Exporting...")) 90%")
                let pageSize = Self.preferredPageSize()
                let options: [String: Any] = [
                    "title": self.title,
                    "pageSize": pageSize,
                    "images": images,
                ]
                let result = try await web.callAsyncJavaScript(
                    "return await window.MiaoYanWordExport.exportDocx(options);",
                    arguments: ["options": options],
                    in: nil,
                    contentWorld: .page
                )
                guard !self.finished else { return }
                guard let base64 = result as? String,
                    let data = Data(base64Encoded: base64),
                    Self.isValidDocxData(data)
                else {
                    self.finish(with: nil)
                    return
                }
                self.finish(with: data)
            } catch {
                AppDelegate.trackError(error, context: "WordExportController.generateDocx")
                self.finish(with: nil)
            }
        }
    }

    private func injectExportScripts(into web: WKWebView) async throws {
        let roots = [HtmlManager.getDownViewBundle()?.resourceURL, baseURL].compactMap { $0 }
        for file in ["js/docx.min.js", "js/word-export.js"] {
            guard let scriptURL = roots.map({ $0.appendingPathComponent(file) }).first(where: { FileManager.default.fileExists(atPath: $0.path) }) else {
                throw NSError(domain: "MiaoYanWordExport", code: 1, userInfo: [NSLocalizedDescriptionKey: "Missing \(file)"])
            }
            let source = try String(contentsOf: scriptURL, encoding: .utf8)
            _ = try await web.evaluateJavaScript(source)
        }
    }

    /// Resolves local `miaoyan-file://` / `file://` images straight from disk
    /// and fetches remote `https?://` images via `URLSession` (bypassing browser
    /// CORS blocks) off the main actor.
    private static func resolveImageBytes(for sources: [String]) async -> [String: String] {
        guard !sources.isEmpty else { return [:] }
        var localFiles: [(src: String, fileURL: URL)] = []
        var remoteURLs: [(src: String, url: URL)] = []
        for src in sources {
            guard let url = URL(string: src) else { continue }
            if let fileURL = LocalMediaSchemeHandler.file(for: url) {
                localFiles.append((src, fileURL))
            } else if url.isFileURL {
                localFiles.append((src, url))
            } else if url.scheme == "http" || url.scheme == "https" {
                remoteURLs.append((src, url))
            }
        }

        return await Task.detached(priority: .userInitiated) {
            var map: [String: String] = [:]
            for item in localFiles {
                if let data = try? Data(contentsOf: item.fileURL), !data.isEmpty, data.count <= Self.maxRemoteImageBytes {
                    map[item.src] = data.base64EncodedString()
                }
            }
            guard !remoteURLs.isEmpty else { return map }

            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 6
            config.timeoutIntervalForResource = 10
            let session = URLSession(configuration: config)
            defer { session.invalidateAndCancel() }

            await withTaskGroup(of: (String, String?).self) { group in
                for item in remoteURLs {
                    group.addTask {
                        var request = URLRequest(url: item.url)
                        request.cachePolicy = .returnCacheDataElseLoad
                        guard let (data, response) = try? await session.data(for: request),
                            let http = response as? HTTPURLResponse,
                            (200..<300).contains(http.statusCode),
                            !data.isEmpty,
                            data.count <= Self.maxRemoteImageBytes
                        else {
                            return (item.src, nil)
                        }
                        return (item.src, data.base64EncodedString())
                    }
                }
                for await (src, b64) in group {
                    if let b64 { map[src] = b64 }
                }
            }
            return map
        }.value
    }

    private static func preferredPageSize() -> String {
        let region = Locale.current.regionCode?.uppercased() ?? ""
        return ["US", "CA", "MX"].contains(region) ? "letter" : "a4"
    }

    /// A `.docx` file is an Open XML ZIP archive starting with `PK\x03\x04`.
    nonisolated static func isValidDocxData(_ data: Data) -> Bool {
        data.count > 100 && data.prefix(4) == Data([0x50, 0x4B, 0x03, 0x04])
    }

    // MARK: - Teardown

    private func finish(with data: Data?) {
        guard !finished else { return }
        finished = true
        timeoutWorkItem?.cancel()
        timeoutWorkItem = nil

        if let indexURL {
            try? FileManager.default.removeItem(at: indexURL)
            self.indexURL = nil
        }
        webView?.navigationDelegate = nil
        webView?.stopLoading()
        webView = nil
        navigationDelegate = nil
        window?.orderOut(nil)
        window = nil

        let callback = completion
        completion = nil
        callback?(data)
    }

    private final class Delegate: NSObject, WKNavigationDelegate {
        weak var owner: WordExportController?

        init(owner: WordExportController) {
            self.owner = owner
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            Task { @MainActor [weak self] in
                self?.owner?.didFinishNavigation()
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            Task { @MainActor [weak self] in
                self?.owner?.didFailNavigation()
            }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            Task { @MainActor [weak self] in
                self?.owner?.didFailNavigation()
            }
        }
    }
}
