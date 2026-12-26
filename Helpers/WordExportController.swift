import AppKit
import Foundation
import ImageIO
import MiaoYanCore
import UniformTypeIdentifiers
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
    private var startedAt = Date()

    private static let mediaWaitMaxAttempts = 80  // 80 * 120ms ≈ 9.6s
    private static let exportTimeout: TimeInterval = 30.0
    /// The pictures are fetched again for the document, so little is lost.
    static var loadLimit: TimeInterval = 6
    private var hasLoaded = false
    private static let pageSize = NSSize(width: 680, height: 900)
    /// Kept back from the remote images for building the document.
    private static let packingTime: TimeInterval = 5.0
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
        startedAt = Date()
        scheduleTimeout()
        buildOffscreenWebView()
        loadHTML()
    }

    // MARK: - Setup

    private func scheduleTimeout() {
        let item = DispatchWorkItem { [weak self] in
            self?.fail("timeout", "The export took longer than \(Int(Self.exportTimeout)) seconds")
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
            fail("loadHTML", "The page template is missing")
            return
        }
        let url = baseURL.appendingPathComponent("word-export-\(UUID().uuidString).html")
        do {
            try html.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            fail("loadHTML.write", error)
            return
        }
        indexURL = url
        webView?.loadFileURL(url, allowingReadAccessTo: baseURL)
        if let webView { StalledExportLoad.watch(webView, after: Self.loadLimit, keepsImages: false) { [weak self] in self?.didFinishNavigation() } }
    }

    /// Always renders in light mode with frontmatter stripped and wikilinks
    /// flattened, so dark-mode sessions still export clean black-on-white Word
    /// documents with light Mermaid/Markmap/code palettes.
    static func buildLightModeHTML(for note: Note, title: String) -> String {
        note.ensureContentLoaded()
        let rawBody = note.cleanMetaData(content: note.content.string)
        let plainWikilinks = WikilinkEditing.flattenForExport(in: rawBody)
        let useGithubLineBreak = UserDefaultsManagement.editorLineBreak == "Github"
        let rendered =
            renderMarkdownHTML(
                markdown: plainWikilinks,
                useGithubLineBreak: useGithubLineBreak,
                documentLanguage: LanguageType.current.documentLanguage
            ) ?? plainWikilinks
        let withMedia = HtmlManager.processImages(in: rendered, imagesStorage: note.project.url)
        let css = HtmlManager.previewStyle(notePage: true)
        return (try? HtmlManager.htmlFromTemplate(withMedia, css: css, currentName: title, forceLightMode: true, notePage: true)) ?? ""
    }

    // MARK: - Post-load pipeline

    fileprivate func didFinishNavigation() {
        guard !finished, !hasLoaded else { return }
        hasLoaded = true
        host?.toastUpdate(message: "\(I18n.str("Exporting...")) 35%")
        Task { @MainActor [weak self] in
            guard let self, !self.finished, let web = self.webView else { return }
            _ = await VideoPoster.swap(in: web) { LocalMediaSchemeHandler.file(for: $0) }
            guard !self.finished else { return }
            self.waitForMedia()
        }
    }

    fileprivate func didFailNavigation(_ error: Error) {
        fail("navigation", error)
    }

    fileprivate func webProcessDidEnd() {
        fail("webProcess", "The page's web process ended")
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
                let remoteTime = Self.remoteImageTime(elapsed: Date().timeIntervalSince(self.startedAt))
                let (images, svgs) = await Self.resolveImageBytes(for: sources, remoteTime: remoteTime)
                guard !self.finished else { return }

                self.host?.toastUpdate(message: "\(I18n.str("Exporting...")) 90%")
                let pageSize = ExportPaper.preferred().rawValue
                let options: [String: Any] = [
                    "title": self.title,
                    "pageSize": pageSize,
                    "images": images,
                    "svgs": svgs,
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
                    self.fail("generateDocx.result", "The document came back empty or unreadable")
                    return
                }
                self.finish(with: data)
            } catch {
                self.fail("generateDocx", error)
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
    /// CORS blocks) off the main actor. ImageIO cannot read SVG, so those files
    /// come back apart, for the page to draw as PNG. A remote image that has not
    /// arrived after `remoteTime` is left out, so a slow one costs only itself.
    static func resolveImageBytes(
        for sources: [String], remoteTime: TimeInterval
    ) async -> (images: [String: String], svgs: [String: String]) {
        guard !sources.isEmpty else { return ([:], [:]) }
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
            var images: [String: String] = [:]
            var svgs: [String: String] = [:]
            func add(_ raw: Data, for src: String) {
                if Self.isSVG(raw) {
                    svgs[src] = raw.base64EncodedString()
                } else if let normalized = Self.normalizeImageForWord(raw) {
                    images[src] = normalized.base64EncodedString()
                }
            }
            for item in localFiles {
                if let raw = try? Data(contentsOf: item.fileURL) { add(raw, for: item.src) }
            }
            guard !remoteURLs.isEmpty else { return (images, svgs) }

            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = min(10, remoteTime)
            config.timeoutIntervalForResource = remoteTime
            let session = URLSession(configuration: config)
            defer { session.invalidateAndCancel() }

            await withTaskGroup(of: (String, Data?).self) { group in
                for item in remoteURLs {
                    group.addTask {
                        var request = URLRequest(url: item.url)
                        request.cachePolicy = .returnCacheDataElseLoad
                        request.setValue("image/png,image/jpeg,image/gif,*/*;q=0.8", forHTTPHeaderField: "Accept")
                        request.setValue(
                            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko)",
                            forHTTPHeaderField: "User-Agent"
                        )
                        guard let (data, response) = try? await session.data(for: request),
                            let http = response as? HTTPURLResponse,
                            (200..<300).contains(http.statusCode),
                            data.count <= Self.maxRemoteImageBytes
                        else {
                            return (item.src, nil)
                        }
                        return (item.src, data)
                    }
                }
                for await (src, data) in group {
                    if let data { add(data, for: src) }
                }
            }
            return (images, svgs)
        }.value
    }

    /// What is left of the export's time for remote images, `elapsed` seconds in.
    static func remoteImageTime(elapsed: TimeInterval) -> TimeInterval {
        max(1, min(20, exportTimeout - packingTime - elapsed))
    }

    nonisolated static func isSVG(_ data: Data) -> Bool {
        // Latin-1 reads any bytes, so a picture's own do not matter; the first may be a byte order mark.
        let head = String(bytes: data.prefix(4096), encoding: .isoLatin1) ?? ""
        return head.range(of: #"^(\u00EF\u00BB\u00BF)?\s*<"#, options: .regularExpression) != nil
            && head.range(of: "<svg", options: .caseInsensitive) != nil
    }

    nonisolated private static let maxWordImageDimension = 1600
    nonisolated private static let passthroughByteLimit = 512 * 1024

    /// Keeps upright, compact Word-native images (PNG, JPEG, non-placeholder GIF,
    /// BMP) untouched. Transcodes WebP/HEIC/AVIF/TIFF, bakes non-upright EXIF
    /// orientations (so portrait iPhone photos never render sideways in Word/WPS),
    /// and caps huge photos at 1600px (255 DPI on A4) to keep `.docx` files crisp
    /// and lightweight. A file over 15 MB never goes in as it is.
    nonisolated static func normalizeImageForWord(_ data: Data) -> Data? {
        guard !data.isEmpty else { return nil }
        if isTransparentPlaceholderGif(data) { return nil }
        let native = isWordNativeImage(data) && data.count <= maxRemoteImageBytes
        if native, isGif(data) { return data }

        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return native ? data : nil
        }
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let orientation = (props?[kCGImagePropertyOrientation] as? Int) ?? 1
        let pixelWidth = (props?[kCGImagePropertyPixelWidth] as? Int) ?? 0
        let pixelHeight = (props?[kCGImagePropertyPixelHeight] as? Int) ?? 0
        let maxSide = max(pixelWidth, pixelHeight)
        let needsResize = maxSide > maxWordImageDimension && (!native || data.count > passthroughByteLimit)

        if native, orientation == 1, !needsResize {
            return data
        }

        let cgImage: CGImage?
        if needsResize || orientation != 1 {
            let thumbOptions: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: min(maxSide > 0 ? maxSide : maxWordImageDimension, maxWordImageDimension),
            ]
            cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary)
        } else {
            cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil)
        }
        guard let cgImage else { return native ? data : nil }

        let hasAlpha: Bool
        switch cgImage.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast:
            hasAlpha = false
        default:
            hasAlpha = true
        }
        let targetType = (hasAlpha ? UTType.png : UTType.jpeg).identifier as CFString
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, targetType, 1, nil) else { return nil }
        let encodeOptions: CFDictionary? = hasAlpha ? nil : ([kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
        CGImageDestinationAddImage(destination, cgImage, encodeOptions)
        guard CGImageDestinationFinalize(destination), output.length > 0, output.length <= maxRemoteImageBytes else {
            return nil
        }
        return output as Data
    }

    nonisolated private static func isGif(_ data: Data) -> Bool {
        let bytes = [UInt8](data.prefix(6))
        return bytes.count >= 6 && bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x38
    }

    nonisolated private static func isWordNativeImage(_ data: Data) -> Bool {
        let bytes = [UInt8](data.prefix(8))
        if bytes.count >= 8, bytes[0] == 0x89, bytes[1] == 0x50, bytes[2] == 0x4E, bytes[3] == 0x47 {
            return true
        }
        if bytes.count >= 3, bytes[0] == 0xFF, bytes[1] == 0xD8, bytes[2] == 0xFF {
            return true
        }
        if bytes.count >= 6, bytes[0] == 0x47, bytes[1] == 0x49, bytes[2] == 0x46, bytes[3] == 0x38 {
            return true
        }
        if bytes.count >= 2, bytes[0] == 0x42, bytes[1] == 0x4D {
            return true
        }
        return false
    }

    nonisolated private static func isTransparentPlaceholderGif(_ data: Data) -> Bool {
        guard data.count <= 64, data.count >= 10 else { return false }
        let b = [UInt8](data.prefix(10))
        return b[0] == 0x47 && b[1] == 0x49 && b[2] == 0x46 && b[3] == 0x38
            && b[6] == 0x01 && b[7] == 0x00 && b[8] == 0x01 && b[9] == 0x00
    }

    /// A `.docx` file is an Open XML ZIP archive starting with `PK\x03\x04`.
    nonisolated static func isValidDocxData(_ data: Data) -> Bool {
        data.count > 100 && data.prefix(4) == Data([0x50, 0x4B, 0x03, 0x04])
    }

    // MARK: - Teardown

    private func fail(_ step: String, _ reason: String) {
        fail(step, NSError(domain: "MiaoYanWordExport", code: 2, userInfo: [NSLocalizedDescriptionKey: reason]))
    }

    private func fail(_ step: String, _ error: Error) {
        guard !finished else { return }
        AppDelegate.trackError(error, context: "WordExportController.\(step)")
        finish(with: nil)
    }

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
                self?.owner?.didFailNavigation(error)
            }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            Task { @MainActor [weak self] in
                self?.owner?.didFailNavigation(error)
            }
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            Task { @MainActor [weak self] in
                self?.owner?.webProcessDidEnd()
            }
        }
    }
}
