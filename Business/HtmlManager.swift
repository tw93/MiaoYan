import Foundation
import ImageIO
import MiaoYanCore
import WebKit

class HtmlManager {
    private static let codeFontStack = "SFMono-Regular, Menlo, Consolas, \"Liberation Mono\", \"Courier New\", monospace"

    static func lightModeExportCSS() -> String {
        return """
            @media print, screen {
               :root {
                   --bg-color: #FFFFFF !important;
                   --text-color: #262626 !important;
                   --code-bg: #f7f7f7 !important;
                   --diagram-bg: #f7f7f7 !important;
                   --side-bar-bg-color: #fafafa !important;
                   --control-text-color: #777 !important;
               }
               html, body {
                   background-color: #FFFFFF !important;
                   color: #262626 !important;
               }
            }
            """
    }

    static func darkModeExportCSS() -> String {
        return """
            @media print, screen {
               :root {
                   --bg-color: #1E1D1B !important;
                   --text-color: #D6D1C6 !important;
                   --code-bg: #282724 !important;
                   --diagram-bg: #282724 !important;
                   --side-bar-bg-color: #1E1D1B !important;
                   --control-text-color: #999 !important;
               }
               html, body {
                   background-color: #1E1D1B !important;
                   color: #D6D1C6 !important;
               }
            }
            """
    }

    @MainActor
    static func exportCSS() -> String {
        // Follow user's theme setting for export
        return UserDataService.instance.isDark ? darkModeExportCSS() : lightModeExportCSS()
    }

    // Print-only pagination rules injected into the offscreen WKWebView that hosts PDF export.
    // Paper size and page margins come from NSPrintInfo; macOS WebKit below 15.2 ignores
    // `@page { size; margin }`, so this stylesheet sticks to properties that work on 12.0+.
    //
    // The compact spacing overrides fight `.heti` typography defaults, which are tuned for
    // on-screen reading (1.64 line-height, 1.15em block gutters). Print rendering gets
    // tighter metrics closer to a typeset article.
    /// A Swift string as a JavaScript string literal, for scripts that carry
    /// text in: unlike a template literal, nothing inside it (a backtick, `${`,
    /// a backslash) can end it or run as code.
    static func jsStringLiteral(_ value: String) -> String {
        guard let data = try? JSONEncoder().encode(value), let literal = String(data: data, encoding: .utf8) else { return "\"\"" }
        return literal
    }

    /// Headings use a real bold when the face has one. Without one the system
    /// fattens the strokes until they clot (TsangerJinKai W04 printed blurred
    /// and heavy), so a light stroke on the regular weight gives the weight.
    @MainActor
    static func paginatedPrintCSS() -> String {
        paginatedPrintCSS(faceHasBold: FontCatalog.hasBoldFace(forStored: UserDefaultsManagement.previewFontName))
    }

    static func paginatedPrintCSS(faceHasBold: Bool) -> String {
        let headingWeight =
            faceHasBold
            ? "font-weight: bold !important;"
            : "font-weight: 400 !important; -webkit-text-stroke: 0.25px var(--pdf-heading);"
        return """
            @media print {
                :root {
                    --pdf-ink: #26231d;
                    --pdf-muted: #6a6256;
                    --pdf-hairline: rgba(38, 35, 29, 0.13);
                    --pdf-code-bg: #f6f2ea;
                    --pdf-heading: #363433;
                }
                /* The PDF path captures the live preview's DOM as-is, so a
                   dark-theme export still carries `.darkmode * { color:
                   var(--text-color) }`, which paints every element. The rules
                   below outrank it only on the selectors they name, so list
                   items, emphasis and KaTeX spans kept the dark theme's
                   #E7E9EA on white paper (#559). Repointing the variables
                   catches all of them at once, and the page is always white here,
                   so no dark value can be right. --code-bg has to move with
                   --text-color: theme-dark paints `table`, `td` and inline `code`
                   with it while the print sheet names only `th` and `pre`, so
                   pinning the ink alone left table cells at WCAG contrast 1.14
                   where the rest of the page sits at 14.03, measured by replaying
                   the real stylesheet order. Compute that ratio with the sRGB
                   gamma expansion, not a linear weighted average: the linear
                   shortcut reports 1.21 and 5.32 for the same two pairs, which
                   keeps the verdict but understates every readable pair. */
                :root, .darkmode {
                    --text-color: var(--pdf-ink) !important;
                    --bg-color: #ffffff !important;
                    --code-bg: var(--pdf-code-bg) !important;
                    --quote-bar: #DDD9CD !important;
                }
                html, body {
                    margin: 0 !important;
                    padding: 0 !important;
                    background: #ffffff !important;
                    color: var(--pdf-ink) !important;
                    -webkit-print-color-adjust: exact;
                    print-color-adjust: exact;
                }
                /* Not the PDF's text font: the note and its generated title
                   sit in `#write.heti`, which sets `--text-font`, the user's
                   preview font. This stack only reaches text outside it. */
                body {
                    font-family: -apple-system, BlinkMacSystemFont, "Helvetica Neue", "PingFang SC", "Hiragino Sans GB", sans-serif !important;
                    line-height: 1.58 !important;
                }
                #write {
                    max-width: none !important;
                    width: auto !important;
                    margin: 0 !important;
                    padding: 0 !important;
                }
                .heti > *:first-child,
                #write > *:first-child,
                #export-generated-title {
                    margin-top: 0 !important;
                    margin-block-start: 0 !important;
                    padding-top: 0 !important;
                }
                /* Headings inherit the user's preview font. */
                #export-generated-title,
                h1, h2, h3, h4, h5, h6 {
                    color: var(--pdf-heading) !important;
                    page-break-after: avoid;
                    line-height: 1.4 !important;
                    \(headingWeight)
                }
                #export-generated-title {
                    font-size: 2em !important;
                    margin: 0 0 22px 0 !important;
                    padding: 0 0 12px 0 !important;
                    border-bottom: 1px solid var(--pdf-hairline) !important;
                }
                pre, figure, blockquote,
                .markdown-alert, .katex-display,
                .miaoyan-mermaid, .md-diagram-panel {
                    page-break-inside: avoid;
                }
                thead {
                    display: table-header-group;
                }
                tr {
                    page-break-inside: avoid;
                }
                .katex-display {
                    overflow: visible !important;
                    max-width: 100% !important;
                }
                /* Paper cannot scroll, so the on-screen table wrapper gives way
                   here and the table goes back to fitting the page, which is
                   what it did before the wrapper existed (#560). */
                .table-scroll {
                    overflow: visible !important;
                }
                .heti table {
                    min-width: 0 !important;
                    width: 100% !important;
                    table-layout: fixed !important;
                }
                p {
                    color: var(--pdf-ink) !important;
                }
                img {
                    max-width: 100% !important;
                    display: block;
                    margin-left: auto;
                    margin-right: auto;
                    border-radius: 8px !important;
                }
                /* A quote prints as it reads in the preview: muted text beside the
                   thin bar, nothing behind it. The `*` has to outrank the `p`
                   and `code` inks above, or quoted paragraphs print at full ink. */
                .heti blockquote,
                .heti blockquote * {
                    color: var(--pdf-muted) !important;
                }
                code {
                    background: var(--pdf-code-bg) !important;
                    color: var(--pdf-ink) !important;
                    border-radius: 4px !important;
                    padding: 0.12em 0.32em !important;
                }
                pre {
                    background: var(--pdf-code-bg) !important;
                    border-radius: 8px !important;
                    padding: 12px 14px !important;
                    white-space: pre-wrap !important;
                }
                pre code {
                    padding: 0 !important;
                    background: transparent !important;
                }
                table {
                    width: 100% !important;
                    border-collapse: collapse !important;
                    font-size: 0.92em !important;
                }
                th, td {
                    border: 1px solid var(--pdf-hairline) !important;
                    padding: 7px 9px !important;
                }
                th {
                    background: var(--pdf-code-bg) !important;
                    font-weight: 650 !important;
                }
                /* The dark theme paints ==mark== with a hardcoded olive fill in
                   two places, neither through a variable, so pinning the ink
                   turned a highlight from light-on-dark into dark-on-dark. Put
                   back the product's own light-theme highlight instead of
                   inventing a print colour. */
                mark {
                    background-color: rgba(232, 185, 49, 0.30) !important;
                    color: var(--pdf-ink) !important;
                }
                a {
                    color: inherit !important;
                    text-decoration: none !important;
                }
                .heti, body { line-height: 1.58 !important; }
                .heti p,
                .heti ul, .heti ol,
                .heti blockquote,
                .heti table,
                .heti .table-scroll,
                .heti pre,
                .heti hr,
                .heti figure {
                    margin-block-start: 0.6em !important;
                    margin-block-end: 0.6em !important;
                }
                /* The preview pulls a caption paragraph up by 1.2em to close its
                   wide paragraph gap. Against the 0.6em margins here the same
                   pull lays the caption over the picture above it. */
                .heti > p > small {
                    margin-top: 0 !important;
                }
                /* A picture sharing a paragraph with text would touch the line
                   above it. A video prints as a picture too. */
                .heti p > img,
                .heti p > video {
                    display: block;
                    margin-top: 0.5em !important;
                }
                /* The quote bar is inset to fit this margin, so it stays the
                   preview's or the bar outgrows the text. */
                .heti blockquote p {
                    margin-block-start: 0.4em !important;
                    margin-block-end: 0.4em !important;
                }
                .heti h1 {
                    margin-block-start: 0.9em !important;
                    margin-block-end: 0.4em !important;
                }
                .heti h2, .heti h3, .heti h4, .heti h5, .heti h6 {
                    margin-block-start: 0.7em !important;
                    margin-block-end: 0.3em !important;
                }
                .heti li > p,
                .heti li > ul,
                .heti li > ol {
                    margin-block-start: 0.2em !important;
                    margin-block-end: 0.2em !important;
                }

                /* A diagram still drawing when the export starts is copied
                   with its "Rendering ..." line, which nothing removes in the
                   copy; the diagram itself is what the export waits for. */
                .toc-nav, .toc-hover-trigger, #toc-red-dot-hint, .heading-anchor, .diagram-loading {
                    display: none !important;
                }
            }
            """
    }

    // Cached regex patterns
    private static let imageRegex: NSRegularExpression? = {
        try? NSRegularExpression(pattern: "<img[^>]*?src=\"([^\"]*)\"[^>]*?/?>")
    }()

    private static let videoSrcRegex: NSRegularExpression? = {
        try? NSRegularExpression(pattern: "<(?:video|source)\\b[^>]*?\\bsrc=\"([^\"]*)\"[^>]*?/?>", options: [.caseInsensitive])
    }()

    private static let videoPosterRegex: NSRegularExpression? = {
        try? NSRegularExpression(pattern: "<video\\b[^>]*?\\bposter=\"([^\"]*)\"[^>]*?/?>", options: [.caseInsensitive])
    }()

    private static let htmlTagPatterns: [NSRegularExpression] = {
        let patterns = [
            try? NSRegularExpression(pattern: "<!--[\\s\\S]*?-->", options: []),
            try? NSRegularExpression(pattern: "<(?:img|br|hr|input|meta|link|area|base|col|embed|source|track|wbr)\\b[^>]*/?\\s*>", options: [.caseInsensitive]),
            try? NSRegularExpression(pattern: "<(\\w+)\\b[^>]*>[^<\\r\\n]*</\\1>", options: [.caseInsensitive]),
        ]
        return patterns.compactMap { $0 }
    }()
    private static let aliasPattern = try? NSRegularExpression(pattern: #"(?<!\\)\[\[[^\[\]\r\n]*\|[^\[\]\r\n]*\]\]"#)

    // Paths
    private static let webkitPreviewURL: URL = {
        let baseURL =
            FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return
            baseURL
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "MiaoYan", isDirectory: true)
            .appendingPathComponent("wkPreview", isDirectory: true)
    }()
    private static let previewHealthCheckPaths = [
        "index.html",
        "ppt.html",
        "css/base.css",
        "css/typography.css",
        "js/app.js",
        "js/common.js",
    ]

    // Constants
    private static let cdnBaseURL = "https://cdn.miaoyan.app/Resources"
    private static let imageNotFoundPlaceholder =
        // Two literals: SwiftLint's ignores_urls drops the URL from the line
        // length on macOS only, so as one line it failed the Linux lint job.
        "<img src=\"data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' width='120' height='80'%3E%3Crect width='120' height='80' fill='%23f5f5f5' stroke='%23ddd' stroke-width='1'/%3E"
        + "%3Ctext x='50%25' y='50%25' text-anchor='middle' dy='.3em' fill='%23999' font-size='12' font-family='sans-serif'%3EImage Not Found%3C/text%3E%3C/svg%3E\" alt=\"Image not found\" style=\"max-width: 120px; opacity: 0.6;\" />"

    // Cached instances
    private static let downViewBundle: Bundle? = {
        guard let path = Bundle.main.path(forResource: "DownView", ofType: "bundle") else { return nil }
        return Bundle(path: path)
    }()

    @MainActor
    static func previewStyle(notePage: Bool = false) -> String {
        // Add font configuration
        let previewFontName = UserDefaultsManagement.previewFontName
        let textStack = FontCatalog.fontStack(forStored: previewFontName)
        let codeStack =
            UserDefaultsManagement.codeFollowsText
            ? textStack : "\"\(UserDefaultsManagement.codeFontName)\", \(codeFontStack)"
        let fontConfig = ":root { --text-font: \(textStack); --code-text-font: \(codeStack); }"

        if UserDefaultsManagement.magicPPT, !notePage {
            // ppt.html loads reveal's stylesheets, not base.css, so none of the
            // variables above have a consumer there. `--r-main-font` and
            // `--r-main-font-size` are the ones reveal reads (#588).
            return "\(fontConfig) :root { --r-main-font: \(textStack); --r-main-font-size: \(UserDefaultsManagement.presentationFontSize)px;}"
        }

        if UserDefaultsManagement.presentation, !notePage {
            return "html {font-size: \(UserDefaultsManagement.presentationFontSize)px} \(fontConfig) #write { max-width: 100%;}"
        } else {
            let paddingStyle = UserDefaultsManagement.isOnExportHtml ? " padding-top: 24px" : ""

            var maxWidth = UserDefaultsManagement.previewWidth == UserDefaultsManagement.FullWidthValue ? "100%" : UserDefaultsManagement.previewWidth
            var writeCSS = "max-width: \(maxWidth); margin: 0"

            if UserDefaultsManagement.isOnExportHtml {
                maxWidth = "760px"
                writeCSS = "max-width: \(maxWidth); margin: 0 auto;"

                return "\(HtmlManager.exportCSS()) html {font-size: \(UserDefaultsManagement.previewFontSize)px; \(paddingStyle)} \(fontConfig) #write { \(writeCSS) }"
            }

            // Beside the editor the text stays at the pane's left edge. Not
            // `margin: 0 auto`: that leaves out the page's scroll bar, and a
            // long note stood 5.5pt left of the editor and the title.
            let centred =
                UserDefaultsManagement.centersText && !notePage && maxWidth != "100%"
                ? " html:not(.miaoyan-split-mode) #write { margin: 0 0 0 max(0px, calc((100vw - \(maxWidth)) / 2)) }" : ""
            return "html {font-size: \(UserDefaultsManagement.previewFontSize)px; \(paddingStyle)} \(fontConfig) #write { \(writeCSS) }\(centred)"
        }
    }

    // Theme CSS handling moved to HTML templates

    /// cmark escapes `&` and `'` in attribute values, so a file named
    /// `Tom's & Jerry.png` reaches us as `Tom&#x27;s &amp; Jerry.png`.
    private static func decodeAttributeEntities(_ value: String) -> String {
        guard value.contains("&") else { return value }
        return
            value
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#x27;", with: "'")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    /// The scheme `LocalMediaSchemeHandler` answers: the preview loads every
    /// local image and video through the app's process (#578).
    static let localMediaScheme = "miaoyan-file"

    /// The address the preview loads the local file at `path` from, with the
    /// path percent-encoded: a raw `file://` path broke on a `#` or `?` in a
    /// file name, and could not be read at all in the sandboxed build.
    static func localMediaURL(forPath path: String) -> String {
        var components = URLComponents()
        components.scheme = localMediaScheme
        components.host = ""
        components.path = path
        return components.string ?? "\(localMediaScheme)://\(path)"
    }

    private static func cleanImagePath(_ path: String) -> String {
        let path = decodeAttributeEntities(path)
        var cleaned = path.removingPercentEncoding ?? path
        if cleaned.starts(with: "file://") {
            cleaned = String(cleaned.dropFirst(7))
        }
        return cleaned
    }

    /// `/i/` and `/files/` are the note's own folders, not the disk's root:
    /// read as absolute, a video or file the Mac put in `files/` was looked
    /// for at `/files/clip.mov` and the preview drew "image not found".
    private static func isAbsolutePath(_ path: String) -> Bool {
        return path.starts(with: "/") && !path.starts(with: "/i/") && !path.starts(with: "/files/")
    }

    /// A link the preview opens, `href="/files/report.pdf"`, arrives as
    /// `file:///files/report.pdf`; it names the file beside the note. A
    /// relative one, `files/report.pdf` as Obsidian writes it, resolves
    /// against the page, a file in the preview's cache folder, so it arrives
    /// under that folder and opened nothing; it names the same file.
    static func noteAttachmentURL(for url: URL, noteFolder: URL, pageFolder: URL = previewBundleURL()) -> URL? {
        guard url.isFileURL else { return nil }
        var path = url.path
        let page = pageFolder.standardizedFileURL.path + "/"
        if path.hasPrefix(page) {
            path = "/" + path.dropFirst(page.count)
        }
        return resolvedConfinedAttachment(relativeOrSlashPath: path, noteFolder: noteFolder)
    }

    static func noteAttachmentURL(forAttachmentLink url: URL, noteFolder: URL) -> URL? {
        guard url.scheme == AppDelegate.HandledSchemes.miaoyan.rawValue,
            url.host == AppDelegate.MiaoYanRoutes.attachment.rawValue
        else { return nil }
        return resolvedConfinedAttachment(relativeOrSlashPath: url.path, noteFolder: noteFolder)
    }

    /// The link a note wrote, `../Folder/Other.md#heading`, out of the
    /// `miaoyan://attachment/?link=` address common.js gave it.
    static func relativeLink(in url: URL) -> String? {
        guard url.scheme == AppDelegate.HandledSchemes.miaoyan.rawValue,
            url.host == AppDelegate.MiaoYanRoutes.attachment.rawValue
        else { return nil }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "link" }?.value
    }

    /// The path and heading of a relative link, percent-decoded.
    static func relativeLinkParts(_ link: String) -> (path: String, heading: String?) {
        let pieces = link.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        let written = String(pieces[0].prefix { $0 != "?" })
        let heading = pieces.count > 1 ? pieces[1].removingPercentEncoding ?? pieces[1] : ""
        return (written.removingPercentEncoding ?? written, heading.isEmpty ? nil : heading)
    }

    /// The file `path` names from the note's folder, when it exists and it
    /// lies, symlinks resolved, in that folder or in the root of `roots` that holds it.
    static func relativeLinkTarget(_ path: String, noteFolder: URL, roots: [URL]) -> URL? {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\0") else { return nil }
        func prefix(_ folder: URL) -> String {
            let path = folder.resolvingSymlinksInPath().standardizedFileURL.path
            return path.hasSuffix("/") ? path : path + "/"
        }
        let folder = prefix(noteFolder)
        let target = noteFolder.appendingPathComponent(path).standardizedFileURL
        let resolved = target.resolvingSymlinksInPath().standardizedFileURL.path
        guard ([folder] + roots.map(prefix).filter(folder.hasPrefix)).contains(where: resolved.hasPrefix),
            FileManager.default.fileExists(atPath: resolved)
        else { return nil }
        return target
    }

    private static func resolvedConfinedAttachment(relativeOrSlashPath path: String, noteFolder: URL) -> URL? {
        guard path.hasPrefix("/files/") || path.hasPrefix("/i/") else { return nil }
        let base = noteFolder.resolvingSymlinksInPath().standardizedFileURL
        let candidate = noteFolder.appendingPathComponent(String(path.dropFirst())).resolvingSymlinksInPath().standardizedFileURL
        guard candidate.path.hasPrefix(base.path + "/"),
            FileManager.default.fileExists(atPath: candidate.path)
        else { return nil }
        return candidate
    }

    private static func copyImageIfNeeded(from source: URL, to destination: URL) {
        guard !FileManager.default.fileExists(atPath: destination.path) else { return }

        let directory = destination.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(atPath: directory.path, withIntermediateDirectories: true, attributes: nil)
            try FileManager.default.copyItem(at: source, to: destination)
        } catch {
            Task { @MainActor in
                AppDelegate.trackError(error, context: "HtmlManager.copyImageIfNeeded")
            }
        }
    }

    private static func optimizeCDNImageURL(_ url: String) -> String {
        // Apply OSS compression for alipay CDN images (skip GIF/SVG)
        let lowerURL = url.lowercased()
        guard lowerURL.contains("alipayobjects.com") || lowerURL.contains("alicdn.com") || lowerURL.contains("fliggy.com") else {
            return url
        }
        // Skip GIF/SVG including URLs with query strings like image.gif?token=abc
        guard lowerURL.range(of: #"\.(gif|svg)(\?|#|$)"#, options: .regularExpression) == nil else {
            return url
        }
        let separator = url.contains("?") ? "&" : "?"
        return "\(url)\(separator)x-oss-process=image/auto-orient,1/resize,w_1600/format,webp"
    }

    // Transparent 1x1 GIF placeholder used by Swift-side lazy image injection
    // Matches the placeholder in common.js so JS can pick up data-src and load the real image
    static let lazyPlaceholder = "data:image/gif;base64,R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7"

    /// Exported HTML is opened away from the notes folder, so local images
    /// travel inside it as data URIs; remote and data URLs are left alone. Only
    /// a file whose real target (symlinks resolved) has an image extension is
    /// embedded, so Markdown cannot carry a key or a document out. Where it
    /// lies is not checked: `../i/` across folders and absolute paths to the
    /// user's own pictures render as they did in 4.12.
    static func embedLocalImages(in html: String, imagesStorage: URL) -> String {
        guard let regex = imageRegex else { return html }
        var result = html
        let matches = regex.matches(in: html, range: NSRange(html.startIndex..., in: html))
        for match in matches.reversed() {
            guard let srcRange = Range(match.range(at: 1), in: html) else { continue }
            let src = String(html[srcRange])
            let lower = src.lowercased()
            guard !lower.hasPrefix("http://"), !lower.hasPrefix("https://"), !lower.hasPrefix("data:") else { continue }
            let clean = cleanImagePath(src)
            let relativeClean = clean.hasPrefix("/") && !isAbsolutePath(clean) ? String(clean.dropFirst()) : clean
            let url = isAbsolutePath(clean) ? URL(fileURLWithPath: clean) : imagesStorage.appendingPathComponent(relativeClean)
            let resolved = url.resolvingSymlinksInPath()
            let ext = resolved.pathExtension.lowercased()
            var mime: String
            switch ext {
            case "png": mime = "image/png"
            case "jpg", "jpeg": mime = "image/jpeg"
            case "gif": mime = "image/gif"
            case "webp": mime = "image/webp"
            case "svg": mime = "image/svg+xml"
            case "heic": mime = "image/heic"
            case "bmp": mime = "image/bmp"
            case "ico": mime = "image/x-icon"
            case "tif", "tiff": mime = "image/tiff"
            case "avif": mime = "image/avif"
            default:
                continue
            }
            guard var data = try? Data(contentsOf: resolved) else { continue }
            if ext == "svg" {
                guard let text = String(data: data, encoding: .utf8), text.localizedCaseInsensitiveContains("<svg") else {
                    continue
                }
            } else if ext == "heic" || ext == "tif" || ext == "tiff",
                let transcoded = transcodeToWebImageData(data)
            {
                data = transcoded.data
                mime = transcoded.mime
            }
            guard let resultRange = Range(match.range(at: 1), in: result) else { continue }
            result.replaceSubrange(resultRange, with: "data:\(mime);base64,\(data.base64EncodedString())")
        }
        return result
    }

    /// Transcodes macOS-only HEIC/TIFF local images to universal PNG or JPEG
    /// for exported HTML so Chrome, Firefox, and Windows browsers display them.
    private static func transcodeToWebImageData(_ data: Data) -> (data: Data, mime: String)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }
        let hasAlpha: Bool
        switch cgImage.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: hasAlpha = false
        default: hasAlpha = true
        }
        let targetType: CFString = hasAlpha ? "public.png" as CFString : "public.jpeg" as CFString
        let mime = hasAlpha ? "image/png" : "image/jpeg"
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, targetType, 1, nil) else { return nil }
        let options: [CFString: Any] = hasAlpha ? [:] : [kCGImageDestinationLossyCompressionQuality: 0.88]
        CGImageDestinationAddImage(dest, cgImage, options as CFDictionary)
        guard CGImageDestinationFinalize(dest), out.length > 0 else { return nil }
        return (out as Data, mime)
    }

    /// Inlines the core reading stylesheets from DownView.bundle into exported
    /// HTML so the file keeps full Sumi typography and dark/light colors even
    /// when opened completely offline.
    static func offlineExportStylesheet(isDark: Bool) -> String {
        guard let bundleURL = getDownViewBundle()?.resourceURL else { return "" }
        let themeFile = isDark ? "css/theme-dark.css" : "css/theme-light.css"
        let files = ["css/base.css", "css/typography.css", "css/diagrams.css", themeFile]
        var combined = ""
        for rel in files {
            if let text = try? String(contentsOf: bundleURL.appendingPathComponent(rel), encoding: .utf8) {
                combined += "\n/* \(rel) */\n" + text
            }
        }
        combined += "\n.toc-dock-btn, .heading-anchor { display: none !important; }\n"
        return combined.replacingOccurrences(of: "(prefers-color-scheme: dark)", with: "not all")
    }

    /// The tag with a placeholder in `src` and the real URL in `data-src`,
    /// which `MiaoYanCommon.optimizeImages` swaps in as the image nears the
    /// viewport.
    private static func lazyTag(_ tag: String, oldSrc: String, newSrc: String) -> String {
        let lazy =
            tag
            .replacingOccurrences(of: "src=\"\(oldSrc)\"", with: "src=\"\(lazyPlaceholder)\" data-src=\"\(newSrc)\"")
            .replacingOccurrences(of: "class=\"", with: "class=\"lazy-image ")
        return lazy.contains("class=") ? lazy : lazy.replacingOccurrences(of: "<img ", with: "<img class=\"lazy-image\" ")
    }

    private static func asyncDecoded(_ tag: String) -> String {
        tag.contains("decoding=") ? tag : tag.replacingOccurrences(of: "<img ", with: "<img decoding=\"async\" ")
    }

    /// A local image keeps its box before it loads: its pixel size goes into
    /// `width` and `height`, so the page has its final height at once. Without
    /// them every lazy image was a 1px placeholder, so a note with many images
    /// started out a fraction of its height, too many images counted as in view
    /// and loaded together, and the text below jumped down as each arrived.
    private static func localImageTag(_ tag: String, oldSrc: String, path: String, eager: Bool) -> String {
        let url = localMediaURL(forPath: path)
        var result =
            eager
            ? tag.replacingOccurrences(of: "src=\"\(oldSrc)\"", with: "src=\"\(url)\"")
            : lazyTag(tag, oldSrc: oldSrc, newSrc: url)
        if !PreviewMedia.hasSize(tag), let size = PreviewMedia.pixelSize(atPath: path) {
            result = PreviewMedia.sized(result, size, original: tag)
        }
        return asyncDecoded(result)
    }

    /// A remote image takes the size known from an earlier load
    /// (`RemoteImageSizes`), the way Weekly's build writes sizes it probed
    /// into its tags. One never seen before is marked `data-measure`: the page
    /// asks for its header at once (`RemoteImageProbe`) and reports its size
    /// again once it arrives.
    private static func remoteImageTag(_ tag: String, oldSrc: String, newSrc: String) -> String {
        var result = lazyTag(tag, oldSrc: oldSrc, newSrc: newSrc)
        if !PreviewMedia.hasSize(tag) {
            // The tag holds the URL HTML-escaped (cmark writes `&amp;`); the
            // sizes are kept under the URL the page loads.
            if let size = RemoteImageSizes.shared.size(for: newSrc.replacingOccurrences(of: "&amp;", with: "&")) {
                result = PreviewMedia.sized(result, size, original: tag)
            } else {
                result = result.replacingOccurrences(of: "<img ", with: "<img data-measure=\"1\" ")
            }
        }
        return asyncDecoded(result)
    }

    static func processImages(in html: String, imagesStorage: URL) -> String {
        guard let regex = imageRegex else {
            Task { @MainActor in
                AppDelegate.trackError(
                    NSError(
                        domain: "HtmlManager", code: 1,
                        userInfo: [NSLocalizedDescriptionKey: "Invalid image regex pattern"]),
                    context: "HtmlManager.processImages.regex"
                )
            }
            return html
        }

        var htmlString = html

        let results = regex.matches(in: html, range: NSRange(html.startIndex..., in: html))

        let images = results.compactMap { match -> (fullMatch: String, srcPath: String)? in
            guard let fullRange = Range(match.range, in: html),
                let srcRange = Range(match.range(at: 1), in: html)
            else { return nil }
            return (String(html[fullRange]), String(html[srcRange]))
        }

        // Batch file existence checks to reduce I/O overhead
        let fileManager = FileManager.default
        var pathCache: [String: Bool] = [:]

        for (index, imageInfo) in images.enumerated() {
            let isFirstImage = index == 0

            // CDN images (http/https): rewrite to lazy-load format in Swift so browser never
            // starts downloading them before JS runs.
            // First image loads eagerly (hero/cover); rest use data-src + placeholder.
            // Remote images all load lazily, the first one too: an eager one
            // held the page back until it had downloaded, so the note stayed
            // hidden for as long as the slowest server took.
            if imageInfo.srcPath.starts(with: "http://") || imageInfo.srcPath.starts(with: "https://") {
                let optimized = optimizeCDNImageURL(imageInfo.srcPath)
                let finalTag = remoteImageTag(imageInfo.fullMatch, oldSrc: imageInfo.srcPath, newSrc: optimized)
                htmlString = htmlString.replacingOccurrences(of: imageInfo.fullMatch, with: finalTag)
                continue
            }

            // A picture embedded in the note needs no file.
            if imageInfo.srcPath.lowercased().hasPrefix("data:") { continue }

            let cleanPath = cleanImagePath(imageInfo.srcPath)

            // Local images: apply lazy loading (except first image)
            if isAbsolutePath(cleanPath) {
                let exists = pathCache[cleanPath] ?? fileManager.fileExists(atPath: cleanPath)
                pathCache[cleanPath] = exists

                if exists {
                    let finalTag = localImageTag(imageInfo.fullMatch, oldSrc: imageInfo.srcPath, path: cleanPath, eager: isFirstImage)
                    htmlString = htmlString.replacingOccurrences(of: imageInfo.fullMatch, with: finalTag)
                } else {
                    htmlString = htmlString.replacingOccurrences(of: imageInfo.fullMatch, with: imageNotFoundPlaceholder)
                }
                continue
            }

            // Process relative paths - convert to absolute media URLs with lazy loading
            let relativeClean = cleanPath.hasPrefix("/") ? String(cleanPath.dropFirst()) : cleanPath
            let candidateURL = imagesStorage.appendingPathComponent(relativeClean)
            let absolutePath = candidateURL.path
            let exists = pathCache[absolutePath] ?? fileManager.fileExists(atPath: absolutePath)
            pathCache[absolutePath] = exists

            if exists {
                let finalTag = localImageTag(imageInfo.fullMatch, oldSrc: imageInfo.srcPath, path: absolutePath, eager: isFirstImage)
                htmlString = htmlString.replacingOccurrences(of: imageInfo.fullMatch, with: finalTag)
            } else {
                htmlString = htmlString.replacingOccurrences(of: imageInfo.fullMatch, with: imageNotFoundPlaceholder)
            }
        }

        // Process <video src>, <source src>, and <video poster>, rewriting
        // local paths to the app's media address. Preload is settled afterwards.
        if let videoRegex = videoSrcRegex {
            let videoResults = videoRegex.matches(in: htmlString, range: NSRange(htmlString.startIndex..., in: htmlString))
            let videoMatches = videoResults.compactMap { match -> (fullMatch: String, srcPath: String)? in
                guard let fullRange = Range(match.range, in: htmlString),
                    let srcRange = Range(match.range(at: 1), in: htmlString)
                else { return nil }
                return (String(htmlString[fullRange]), String(htmlString[srcRange]))
            }

            for videoInfo in videoMatches {
                if videoInfo.srcPath.starts(with: "http://") || videoInfo.srcPath.starts(with: "https://") {
                    continue
                }

                let cleanPath = cleanImagePath(videoInfo.srcPath)
                let candidateURL: URL
                if isAbsolutePath(cleanPath) {
                    candidateURL = URL(fileURLWithPath: cleanPath)
                } else {
                    let relativeClean = cleanPath.hasPrefix("/") ? String(cleanPath.dropFirst()) : cleanPath
                    candidateURL = imagesStorage.appendingPathComponent(relativeClean)
                }
                let resolvedPath = candidateURL.path
                let exists = pathCache[resolvedPath] ?? fileManager.fileExists(atPath: resolvedPath)
                pathCache[resolvedPath] = exists
                if exists {
                    let updatedTag = videoInfo.fullMatch
                        .replacingOccurrences(of: "src=\"\(videoInfo.srcPath)\"", with: "src=\"\(localMediaURL(forPath: resolvedPath))\"")
                    htmlString = htmlString.replacingOccurrences(of: videoInfo.fullMatch, with: updatedTag)
                }
            }
        }

        if let posterRegex = videoPosterRegex {
            let posterResults = posterRegex.matches(in: htmlString, range: NSRange(htmlString.startIndex..., in: htmlString))
            let posterMatches = posterResults.compactMap { match -> (fullMatch: String, posterPath: String)? in
                guard let fullRange = Range(match.range, in: htmlString),
                    let posterRange = Range(match.range(at: 1), in: htmlString)
                else { return nil }
                return (String(htmlString[fullRange]), String(htmlString[posterRange]))
            }
            for posterInfo in posterMatches {
                let lower = posterInfo.posterPath.lowercased()
                if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("data:") || lower.hasPrefix("\(localMediaScheme)://") {
                    continue
                }
                let cleanPath = cleanImagePath(posterInfo.posterPath)
                let candidateURL: URL
                if isAbsolutePath(cleanPath) {
                    candidateURL = URL(fileURLWithPath: cleanPath)
                } else {
                    let relativeClean = cleanPath.hasPrefix("/") ? String(cleanPath.dropFirst()) : cleanPath
                    candidateURL = imagesStorage.appendingPathComponent(relativeClean)
                }
                let resolvedPath = candidateURL.path
                let exists = pathCache[resolvedPath] ?? fileManager.fileExists(atPath: resolvedPath)
                pathCache[resolvedPath] = exists
                if exists {
                    let updatedTag = posterInfo.fullMatch
                        .replacingOccurrences(of: "poster=\"\(posterInfo.posterPath)\"", with: "poster=\"\(localMediaURL(forPath: resolvedPath))\"")
                    htmlString = htmlString.replacingOccurrences(of: posterInfo.fullMatch, with: updatedTag)
                }
            }
        }

        return PreviewMedia.deferredVideoTags(htmlString)
    }

    private static let fencedCodeBlockRegex: NSRegularExpression? = {
        try? NSRegularExpression(pattern: "(?m)^(`{3,}|~{3,}).*\\n[\\s\\S]*?^\\1\\s*$", options: [])
    }()

    private static let inlineCodeRegex: NSRegularExpression? = {
        try? NSRegularExpression(pattern: "(`+)(?!`).+?(?<!`)\\1(?!`)", options: [])
    }()

    private static func matchRanges(using regex: NSRegularExpression?, in text: String) -> [NSRange] {
        guard let regex = regex else { return [] }
        let fullRange = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: fullRange).map { $0.range }
    }

    private static func codeBlockRanges(in text: String) -> [NSRange] {
        var ranges = matchRanges(using: fencedCodeBlockRegex, in: text)

        let inlineRanges = matchRanges(using: inlineCodeRegex, in: text)
        ranges.append(
            contentsOf: inlineRanges.filter { inlineRange in
                !ranges.contains { $0.intersection(inlineRange) != nil }
            })

        return ranges
    }

    private static func isInsideCodeBlock(_ range: NSRange, codeRanges: [NSRange]) -> Bool {
        for codeRange in codeRanges where codeRange.intersection(range) != nil {
            return true
        }
        return false
    }

    /// The slides' markdown with each local image pointed at
    /// `miaoyan-file://`. Reveal's markdown draws every `![](…)` as an image,
    /// so a video written as one (`![](/files/clip.mov)`, as a Mac drop and
    /// the iPhone write it) and a file in `files/` showed as broken images;
    /// they become a player and a link, as `renderAttachmentMedia` makes
    /// them in the preview.
    static func processImagesInMarkdown(_ markdown: String, imagesStorage: URL) -> String {
        let pattern = #"!\[([^\]]*)\]\(([^)]+)\)"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
            return markdown
        }

        let codeRanges = codeBlockRanges(in: markdown)
        let nsMarkdown = markdown as NSString
        let results = regex.matches(in: markdown, range: NSRange(location: 0, length: nsMarkdown.length))

        // Collect replacements with their ranges (only non-code-block matches)
        var replacements: [(range: NSRange, replacement: String)] = []

        for match in results {
            if isInsideCodeBlock(match.range, codeRanges: codeRanges) {
                continue
            }
            guard match.numberOfRanges >= 3 else { continue }

            let alt = nsMarkdown.substring(with: match.range(at: 1))
            // A title, `![](/files/a.pdf "Q3")`, is no part of the path: left
            // in, the link and the player pointed at `/files/a.pdf "Q3"`.
            let (srcPath, title) = linkDestination(nsMarkdown.substring(with: match.range(at: 2)))
            let isRemote = srcPath.starts(with: "http://") || srcPath.starts(with: "https://")
            let cleanPath = cleanImagePath(srcPath)
            let bare = cleanPath.split(whereSeparator: { $0 == "?" || $0 == "#" }).first.map(String.init) ?? cleanPath
            let kind = AttachmentFile.kind(ofExtension: (bare as NSString).pathExtension)

            if kind == .file, bare.hasPrefix("/files/") || bare.hasPrefix("files/") {
                let name = alt.isEmpty ? (bare as NSString).lastPathComponent : alt
                replacements.append((match.range, "<a href=\"\(escapedAttribute(srcPath))\">\(escapeHTMLText(name))</a>"))
                continue
            }
            if isRemote {
                if kind == .video {
                    replacements.append((match.range, slideVideoTag(source: srcPath)))
                }
                continue
            }
            guard !srcPath.starts(with: "file://") else { continue }

            let fileURL: URL
            if isAbsolutePath(cleanPath) {
                fileURL = URL(fileURLWithPath: cleanPath)
            } else {
                let relativePath = cleanPath.hasPrefix("/") ? String(cleanPath.dropFirst()) : cleanPath
                fileURL = imagesStorage.appendingPathComponent(relativePath)
            }
            guard FileManager.default.fileExists(atPath: fileURL.path) else { continue }
            let source = localMediaURL(forPath: fileURL.path)
            replacements.append((match.range, kind == .video ? slideVideoTag(source: source) : "![\(alt)](\(source)\(title))"))
        }

        // Apply replacements in reverse order to preserve earlier ranges
        let mutable = NSMutableString(string: markdown)
        for item in replacements.reversed() {
            mutable.replaceCharacters(in: item.range, with: item.replacement)
        }

        return mutable as String
    }

    /// The target of an image's `(…)` as written and the title after it:
    /// `/files/a.pdf "Q3"` is `/files/a.pdf` and ` "Q3"`, and `<a b.pdf>`
    /// is `a b.pdf`. Only a quoted title at the end is taken off, so a path
    /// written with a bare space (`/i/CleanShot image.png`) stays whole.
    static func linkDestination(_ inner: String) -> (path: String, title: String) {
        let trimmed = inner.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("<"), let close = trimmed.firstIndex(of: ">") {
            return (String(trimmed[trimmed.index(after: trimmed.startIndex)..<close]), String(trimmed[trimmed.index(after: close)...]))
        }
        guard let title = trimmed.range(of: #"\s+("[^"]*"|'[^']*')$"#, options: .regularExpression) else { return (trimmed, "") }
        return (String(trimmed[..<title.lowerBound]), String(trimmed[title]))
    }

    /// A player that loads nothing until it is played, as the preview's
    /// videos start (`PreviewMedia.deferredVideoTags`).
    private static func slideVideoTag(source: String) -> String {
        "<video src=\"\(escapedAttribute(source))\" controls preload=\"none\"></video>"
    }

    private static func escapedAttribute(_ value: String) -> String {
        escapeHTMLText(value).replacingOccurrences(of: "\"", with: "&quot;")
    }

    // MARK: - Bundle and Resource Management

    static func getDownViewBundle() -> Bundle? {
        return downViewBundle
    }

    static func previewBundleURL() -> URL {
        return webkitPreviewURL
    }

    private static func areRequiredPreviewResourcesMissing() -> Bool {
        let fileManager = FileManager.default
        return previewHealthCheckPaths.contains { relativePath in
            !fileManager.fileExists(atPath: webkitPreviewURL.appendingPathComponent(relativePath).path)
        }
    }

    private static func syncBundleContents(from sourceDirectory: URL, to destinationDirectory: URL) throws -> Bool {
        let fileManager = FileManager.default
        var repairedAnyFile = false

        try fileManager.createDirectory(at: destinationDirectory, withIntermediateDirectories: true, attributes: nil)

        let sourceItems = try fileManager.contentsOfDirectory(
            at: sourceDirectory,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )

        for sourceItem in sourceItems {
            let resourceValues = try sourceItem.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey])
            let destinationItem = destinationDirectory.appendingPathComponent(
                sourceItem.lastPathComponent,
                isDirectory: resourceValues.isDirectory == true
            )

            if resourceValues.isDirectory == true {
                repairedAnyFile = (try syncBundleContents(from: sourceItem, to: destinationItem)) || repairedAnyFile
                continue
            }

            // Check if file needs update: missing or source is newer
            var needsUpdate = !fileManager.fileExists(atPath: destinationItem.path)
            if !needsUpdate, let sourceModDate = resourceValues.contentModificationDate {
                let destResourceValues = try? destinationItem.resourceValues(forKeys: [.contentModificationDateKey])
                if let destModDate = destResourceValues?.contentModificationDate {
                    needsUpdate = sourceModDate > destModDate
                } else {
                    needsUpdate = true
                }
            }

            guard needsUpdate else {
                continue
            }

            try fileManager.createDirectory(
                at: destinationItem.deletingLastPathComponent(),
                withIntermediateDirectories: true,
                attributes: nil
            )

            if fileManager.fileExists(atPath: destinationItem.path) {
                try fileManager.removeItem(at: destinationItem)
            }

            try fileManager.copyItem(at: sourceItem, to: destinationItem)
            repairedAnyFile = true
        }

        return repairedAnyFile
    }

    /// Whether this launch has walked the bundle into the cache yet.
    @MainActor private static var bundleSynced = false
    /// Times the bundle has been walked this launch, for tests.
    @MainActor private(set) static var bundleSyncCount = 0
    /// Path, modification date and length of the custom CSS last copied.

    /// Keeps the preview's cached copy of DownView.bundle usable. Every full
    /// preview load and every return to the app calls this, and walking the
    /// bundle's files on the main thread each time cost a stat per file. The
    /// walk runs once per launch, which also brings in files newer than the
    /// cached ones (another build with the same bundle id, AGENTS.md), and
    /// again only when a required file is gone, as when a cleaner empties
    /// Caches while the app runs. The custom stylesheet is copied when it
    /// changes on disk.
    @MainActor
    @discardableResult
    static func ensurePreviewResourcesAvailable() -> Bool {
        guard let bundle = getDownViewBundle(),
            let bundleResourceURL = bundle.resourceURL
        else {
            return false
        }

        let fileManager = FileManager.default
        var repairedResources = areRequiredPreviewResourcesMissing()

        if !bundleSynced || repairedResources {
            do {
                repairedResources = (try syncBundleContents(from: bundleResourceURL, to: webkitPreviewURL)) || repairedResources
                bundleSynced = true
                bundleSyncCount += 1
            } catch {
                AppDelegate.trackError(error, context: "HtmlManager.ensurePreviewResourcesAvailable.copyBundleResource")
            }
        }

        return repairedResources
    }

    private static func escapeForPPT(_ content: String) -> String {
        // Leave backslashes and dollar signs untouched inside fenced and inline
        // code blocks so `\n` and `$PATH` never render as `\\n` or `\$PATH`.
        let ns = content as NSString
        let codeRanges = codeBlockRanges(in: content).sorted { $0.location < $1.location }

        func escapeProse(_ piece: String) -> String {
            piece
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "$", with: "\\$")
                .replacingOccurrences(of: "](/i/", with: "](./i/")
        }

        var rebuilt = ""
        rebuilt.reserveCapacity(content.count + 64)
        var cursor = 0
        for r in codeRanges {
            if r.location > cursor {
                rebuilt += escapeProse(ns.substring(with: NSRange(location: cursor, length: r.location - cursor)))
            }
            rebuilt += ns.substring(with: r)
            cursor = NSMaxRange(r)
        }
        if cursor < ns.length {
            rebuilt += escapeProse(ns.substring(from: cursor))
        }

        return
            rebuilt
            // The slides' text sits in a <script> of its own, which this tag
            // would close; Reveal's markdown plugin turns the mark back.
            .replacingOccurrences(of: "</script\\s*>", with: "__SCRIPT_END__", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "</script(?=[\\s/]|$)", with: "&lt;/script", options: [.regularExpression, .caseInsensitive])
    }

    static func prepareMarkdownForPPT(_ content: String) -> String {
        escapeForPPT(protectMarkdownMath(content))
    }

    @MainActor
    static func getBaseURL(bundle: Bundle, slides: Bool = UserDefaultsManagement.magicPPT) -> URL? {
        let resourceName = slides ? "ppt" : "index"
        return bundle.url(forResource: resourceName, withExtension: "html")
    }

    @MainActor
    static func getPPTTheme() -> String {
        let themeFile = UserDataService.instance.isDark ? "night.css" : "white.css"
        return "<link rel=\"stylesheet\" href=\"ppt/dist/theme/\(themeFile)\" id=\"theme\" />"
    }

    /// HTML export puts the note's title above the body unless the body opens
    /// with a level-one heading. cmark renders with `CMARK_OPT_SOURCEPOS`, so
    /// that heading is `<h1 data-sourcepos=…>`, never a bare `<h1>`.
    @MainActor
    static func getHtmlContent(_ htmlString: String, currentName: String) -> String {
        if UserDefaultsManagement.isOnExportHtml, !opensWithTitleHeading(htmlString) {
            return "<h1>\(escapeHTMLText(currentName))</h1>\(htmlString)"
        }
        return htmlString
    }

    static func opensWithTitleHeading(_ html: String) -> Bool {
        let body = html.drop(while: \.isWhitespace)
        guard body.hasPrefix("<h1") else { return false }
        let next = body.dropFirst(3).first
        return next == ">" || next?.isWhitespace == true
    }

    /// A title like `R&D <draft>` as text, not markup.
    static func escapeHTMLText(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    // MARK: - Template Processing

    /// One pass over the template only. Replacing key by key in dictionary
    /// order rescanned text already inserted, so a note containing CUSTOM_CSS
    /// or DOWN_CSS had it substituted, differently from launch to launch.
    static func applyTemplateReplacements(_ template: String, replacements: [String: String]) -> String {
        let keys = replacements.keys.sorted { $0.count > $1.count }.map(NSRegularExpression.escapedPattern(for:))
        guard !keys.isEmpty, let regex = try? NSRegularExpression(pattern: keys.joined(separator: "|")) else { return template }
        let ns = template as NSString
        var result = ""
        var cursor = 0
        for match in regex.matches(in: template, range: NSRange(location: 0, length: ns.length)) {
            result += ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            result += replacements[ns.substring(with: match.range)] ?? ""
            cursor = NSMaxRange(match.range)
        }
        result += ns.substring(from: cursor)
        return result
    }

    /// Lets only the template's own scripts run. A note may hold any HTML and
    /// may come from anyone, so its `<script>`, `on…` handlers and
    /// `javascript:` links are refused by the page's Content-Security-Policy;
    /// the rest of its HTML shows as before. The nonce goes in before the
    /// note's text does, and lasts for one page. `strict-dynamic` is for the
    /// scripts ours load, such as the slides' KaTeX, and `unsafe-eval` for
    /// Reveal's plugins, which call `Function("return this")` as they start;
    /// neither lets text in the note begin a script. `file:` stands in for
    /// `strict-dynamic` on macOS 12.0 to 12.2, whose WebKit does not know it.
    static func withScriptPolicy(_ template: String, exporting: Bool, slides: Bool) -> String {
        let nonce = UUID().uuidString
        let base = exporting ? "\(cdnBaseURL)/" : "'none'"
        let policy = "script-src 'nonce-\(nonce)' 'strict-dynamic'\(slides ? " 'unsafe-eval' file:" : ""); base-uri \(base)"
        return
            template
            .replacingOccurrences(of: "<script", with: "<script nonce=\"\(nonce)\"")
            .replacingOccurrences(of: "<head>", with: "<head>\n  <meta http-equiv=\"Content-Security-Policy\" content=\"\(policy)\">")
    }

    /// `notePage` asks for the note's own page while its slides are showing,
    /// here and in `previewStyle`: Word and HTML export write the note.
    /// When `preRenderedSlides` is provided in PPT mode, the deck uses AST-rendered
    /// `<section>` HTML straight from `cmark-gfm` instead of Reveal's secondary
    /// `marked` parser.
    @MainActor
    static func htmlFromTemplate(
        _ htmlString: String,
        css: String,
        currentName: String,
        forceLightMode: Bool = false,
        notePage: Bool = false,
        preRenderedSlides: MarkdownSlides.DeckHTML? = nil
    ) throws -> String {
        let slides = UserDefaultsManagement.magicPPT && !notePage
        guard let bundle = getDownViewBundle(),
            let baseURL = getBaseURL(bundle: bundle, slides: slides)
        else {
            return ""
        }

        let template = withScriptPolicy(
            try String(contentsOf: baseURL, encoding: .utf8),
            exporting: UserDefaultsManagement.isOnExportHtml, slides: slides)

        let downMeta = UserDefaultsManagement.isOnExportHtml ? "<base href=\"\(cdnBaseURL)/DownView.bundle/\">" : ""
        let isDarkExport = !forceLightMode && UserDataService.instance.isDark
        let customCSS = isDarkExport ? "darkmode" : "lightmode"
        let effectiveCSS =
            UserDefaultsManagement.isOnExportHtml && !slides
            ? offlineExportStylesheet(isDark: isDarkExport) + "\n" + css
            : css

        var replacements: [String: String] = [
            "DOWN_CSS": effectiveCSS,
            "DOWN_META": downMeta,
            "CUSTOM_CSS": customCSS,
        ]
        if let language = LanguageType.current.documentLanguage {
            replacements["<html>"] = "<html lang=\"\(language)\">"
        }

        if UserDefaultsManagement.isOnExportHtml {
            replacements["<title></title>"] = "<title>\(currentName.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;"))</title>"
            // The file keeps the look it was exported with; a light one took
            // dark paper under its dark text on a Mac set to dark.
            replacements["(prefers-color-scheme: dark)"] = "not all"
        }

        if UserDefaultsManagement.isOnExportPPT {
            replacements["DOWN_EXPORT_TYPE"] = "ppt"
        }

        if slides {
            replacements["DOWN_THEME"] = getPPTTheme()
            // Matched as the page has it: `withScriptPolicy` has given the
            // script its nonce, and a block written out here without one was
            // not found, so every deck showed one slide reading DOWN_RAW.
            if let deck = preRenderedSlides,
                let block = template.range(
                    of: #"<section data-markdown>\s*<script[^>]*>\s*DOWN_RAW\s*</script>\s*</section>"#, options: .regularExpression)
            {
                let optionsBlock =
                    deck.inlineOptionsComment.map {
                        "<script type=\"text/template\" id=\"miaoyan-ppt-options\">\($0.replacingOccurrences(of: "</script", with: "<\\/script", options: .caseInsensitive))</script>\n"
                    } ?? ""
                replacements[String(template[block])] = optionsBlock + deck.slidesHTML
                return applyTemplateReplacements(template, replacements: replacements)
            }
            replacements["DOWN_RAW"] = prepareMarkdownForPPT(htmlString)
            return applyTemplateReplacements(template, replacements: replacements)
        }

        replacements["DOWN_HTML"] = getHtmlContent(htmlString, currentName: currentName)
        return applyTemplateReplacements(template, replacements: replacements)
    }

    @MainActor
    static func createTemporaryBundle(pageHTMLString: String) -> URL? {
        guard getDownViewBundle() != nil else {
            return nil
        }
        _ = ensurePreviewResourcesAvailable()

        let indexName = "index-\(UUID().uuidString).html"
        let indexURL = webkitPreviewURL.appendingPathComponent(indexName)

        try? pageHTMLString.write(to: indexURL, atomically: true, encoding: .utf8)

        // Clean up old index files asynchronously to prevent storage growth
        Task.detached {
            let fileManager = FileManager.default
            guard let contents = try? fileManager.contentsOfDirectory(at: webkitPreviewURL, includingPropertiesForKeys: [.creationDateKey], options: .skipsHiddenFiles) else { return }

            let now = Date()
            for fileURL in contents {
                if fileURL.lastPathComponent.hasPrefix("index-") && fileURL.pathExtension == "html" && fileURL.lastPathComponent != indexName {
                    if let attrs = try? fileManager.attributesOfItem(atPath: fileURL.path),
                        let creationDate = attrs[.creationDate] as? Date
                    {
                        // Remove files older than 5 minutes to ensure parallel loading finishes
                        if now.timeIntervalSince(creationDate) > 300 {
                            try? fileManager.removeItem(at: fileURL)
                        }
                    }
                }
            }
        }

        return indexURL
    }

    // MARK: - JavaScript Utilities

    /// The capture steps PDF and PNG export share. A capture never scrolls,
    /// so every image loads now: Swift's lazy images go back to their files,
    /// and `loading` goes from all of them, PlantUML's included, which
    /// diagram-handler.js marks lazy.
    static let unlazyImagesScript = """
        document.querySelectorAll('img[data-src]').forEach(function(img) {
            var real = img.getAttribute('data-src');
            if (real) img.src = real;
            img.removeAttribute('data-src');
            img.classList.remove('lazy-image');
        });
        document.querySelectorAll('img[loading]').forEach(function(img) {
            img.removeAttribute('loading');
        });
        """

    /// Diagrams still being drawn, by the markers DiagramHandler sets:
    /// Mermaid's `data-processed` once its SVG is in (or it fell back to the
    /// source), Markmap's `data-markmap-shown` once its fit has settled
    /// (`data-markmap-rendered` comes while it is still hidden and its
    /// transitions run), or `data-markmap-failed`. A PlantUML diagram is an
    /// image, which the image checks cover.
    static let pendingDiagramsExpression =
        "document.querySelectorAll('code.language-mermaid:not([data-processed])').length"
        + " + document.querySelectorAll('code.language-markmap:not([data-markmap-shown]):not([data-markmap-failed])').length"

    /// Takes the loading look off before a PNG capture. The capture can come
    /// before the load events that take the tint off, which a transparent
    /// image would keep, and an image still loading when the wait runs out
    /// went out as its grey box and turning arc. A video the page never
    /// loaded has no frame to show; it goes out as a bare player, not a grey
    /// box. Print does the same through base.css's `@media print`.
    static let clearLoadingLookScript = """
        document.querySelectorAll('img.media-pending').forEach(function(img) {
            img.classList.remove('media-pending');
        });
        document.querySelectorAll('#write video').forEach(function(video) {
            if (video.readyState < 2) video.style.backgroundColor = 'transparent';
        });
        """

    /// PNG export's readiness check on the live preview: false until every
    /// image has loaded and every diagram is drawn.
    static let checkImagesScript = """
        (function() {
            \(unlazyImagesScript)
            if (\(pendingDiagramsExpression) > 0) return false;

            var images = document.getElementsByTagName('img');
            for (var i = 0; i < images.length; i++) {
                if (!images[i].complete) return false;
            }
            \(clearLoadingLookScript)
            return true;
        })();
        """

    // MARK: - HTML Tag & Table Pipe Protection for Prettier
    static func protectHTMLTags(in content: String) -> (protectedContent: String, placeholders: [String: String]) {
        guard content.contains("<") || content.contains("|") else { return (content, [:]) }
        let fullRange = NSRange(content.startIndex..., in: content)
        let (excludedCode, math) = markdownFormattingOffsets(in: content)
        var protectedContent = content
        var placeholders: [String: String] = [:]

        // One narrow UTF-16 unit preserves both the caret and column widths.
        if content.contains("|"), !math.isEmpty || content.contains("[[") {
            var protectedOffsets = math
            aliasPattern?.enumerateMatches(in: content, range: fullRange) { match, _, _ in
                guard let range = match?.range, !excludedCode.contains(range.location) else { return }
                protectedOffsets.insert(integersIn: range.location..<range.upperBound)
            }
            let pipes = content.utf16.enumerated().compactMap { index, unit in
                unit == 0x7C && protectedOffsets.contains(index) ? index : nil
            }
            if !pipes.isEmpty, let token = (0xE000...0xF8FF).lazy.compactMap(Unicode.Scalar.init).first(where: { !content.unicodeScalars.contains($0) }) {
                var units = Array(content.utf16)
                for pipe in pipes { units[pipe] = UInt16(token.value) }
                protectedContent = String(decoding: units, as: UTF16.self)
                placeholders[String(token)] = "|"
            }
        }

        var matchRanges: [NSRange] = []
        for regex in htmlTagPatterns {
            let matches = regex.matches(in: protectedContent, range: fullRange)
            for match in matches where !excludedCode.intersects(integersIn: match.range.location..<NSMaxRange(match.range)) {
                matchRanges.append(match.range)
            }
        }

        // The outermost of two that overlap: `<br></br>` matches both patterns,
        // and replacing it twice cut the first placeholder in half.
        matchRanges.sort { $0.location == $1.location ? $0.length > $1.length : $0.location < $1.location }
        var end = 0
        matchRanges = matchRanges.filter { range in
            guard range.location >= end else { return false }
            end = NSMaxRange(range)
            return true
        }

        for range in matchRanges.reversed() {
            guard range.location + range.length <= protectedContent.utf16.count,
                let swiftRange = Range(range, in: protectedContent)
            else { continue }

            let htmlTag = String(protectedContent[swiftRange])
            let placeholder = "HTMLPLACEHOLDER\(UUID().uuidString.prefix(8))END"
            placeholders[placeholder] = htmlTag

            protectedContent = (protectedContent as NSString).replacingCharacters(in: range, with: placeholder)
        }

        return (protectedContent, placeholders)
    }

    static func restoreHTMLTags(in content: String, with placeholders: [String: String]) -> String {
        guard !placeholders.isEmpty else { return content }
        var restoredContent = content

        // Restore multi-char HTML placeholders first, then single-char pipe tokens.
        let ordered = placeholders.sorted { lhs, rhs in
            if lhs.key.count != rhs.key.count { return lhs.key.count > rhs.key.count }
            return lhs.key < rhs.key
        }
        for (placeholder, htmlTag) in ordered where restoredContent.contains(placeholder) {
            restoredContent = restoredContent.replacingOccurrences(of: placeholder, with: htmlTag)
        }

        return restoredContent
    }

    /// The caret at `cursor` in the text the placeholders stand for, as an
    /// offset into `protected`. Only the tags before it move it; all offsets
    /// are UTF-16, as Prettier's and the text view's are.
    static func cursorInProtected(_ cursor: Int, protected: String, placeholders: [String: String]) -> Int {
        var shift = 0
        for (range, tagLength) in placeholderRanges(in: protected, placeholders: placeholders) {
            let start = range.location + shift
            if cursor <= start { break }
            if cursor < start + tagLength { return range.location + min(cursor - start, range.length) }
            shift += tagLength - range.length
        }
        return max(0, min(cursor - shift, (protected as NSString).length))
    }

    /// The way back: `cursor` in `formatted`, which still holds placeholders,
    /// as an offset into the text with its tags restored.
    static func cursorInRestored(_ cursor: Int, formatted: String, placeholders: [String: String]) -> Int {
        var shift = 0
        for (range, tagLength) in placeholderRanges(in: formatted, placeholders: placeholders) {
            if cursor <= range.location { break }
            if cursor < NSMaxRange(range) { return range.location + shift + min(cursor - range.location, tagLength) }
            shift += tagLength - range.length
        }
        return max(0, cursor + shift)
    }

    private static func placeholderRanges(in text: String, placeholders: [String: String]) -> [(range: NSRange, tagLength: Int)] {
        let text = text as NSString
        return placeholders.compactMap { placeholder, tag -> (range: NSRange, tagLength: Int)? in
            let pLen = (placeholder as NSString).length
            let tLen = (tag as NSString).length
            guard pLen != tLen else { return nil }
            let range = text.range(of: placeholder)
            return range.location == NSNotFound ? nil : (range, tLen)
        }
        .sorted { $0.range.location < $1.range.location }
    }
}
