import CMarkGFM
import Foundation
import MiaoYanCore

/// Renders a Markdown document into a self-contained HTML5 page matching
/// MiaoYan's warm paper light (#FDFCF9) and charcoal dark (#1E1D1B) themes
/// for macOS Finder Quick Look. Runs offline with zero JavaScript so Finder's
/// sandboxed data-based preview paints instantaneously and safely.
enum QuickLookMarkdownRenderer {
    private static let extensionNames = ["table", "strikethrough", "autolink", "tasklist", "tagfilter"]

    static func renderDocument(markdown: String, title: String?) -> String {
        let bodySlice = Frontmatter.body(of: markdown)
        let frontmatterRaw = extractFrontmatter(markdown: markdown, bodyStart: bodySlice.startIndex)
        let bodyMarkdown = String(bodySlice)
        let stats = NoteStatistics.measure(markdown)

        let rawHTML = renderKeepingEscapedEquals(bodyMarkdown)
        let highlightedHTML = QuickLookSyntaxHighlighter.highlightCodeBlocks(in: rawHTML)
        let alertsHTML = transformGitHubAlerts(in: highlightedHTML)
        let marksHTML = HighlightMarks.render(in: alertsHTML)
        let cjkHTML = Emphasis.markCJK(in: marksHTML, hanLanguage: "zh")
        let tablesHTML = wrapTablesForScroll(in: cjkHTML)
        let bodyHTML = replaceLocalImagesWithPlaceholders(in: tablesHTML).replacingOccurrences(of: escapedEquals, with: "=")

        let pageTitle = escapeHTML((title?.isEmpty == false ? title : nil) ?? "MiaoYan")
        let frontmatterSection = renderFrontmatter(frontmatterRaw)
        let footerLine = formatStatsFooter(stats: stats)

        return """
            <!doctype html>
            <html>
            <head>
            <meta charset="utf-8">
            <meta name="viewport" content="width=device-width, initial-scale=1">
            <title>\(pageTitle)</title>
            <style>
            \(stylesheet)
            </style>
            </head>
            <body>
            <main class="ql-paper">
            \(frontmatterSection)<article id="write" class="heti">
            \(bodyHTML)
            </article>
            <footer class="ql-footer">
            <span>\(escapeHTML(footerLine))</span>
            <span class="ql-brand">MiaoYan</span>
            </footer>
            </main>
            </body>
            </html>
            """
    }

    private static func convertMarkdownToHTML(_ markdown: String) -> String {
        cmark_gfm_core_extensions_ensure_registered()
        guard let parser = cmark_parser_new(CMARK_OPT_FOOTNOTES | CMARK_OPT_STRIKETHROUGH_DOUBLE_TILDE) else {
            return "<pre>\(escapeHTML(markdown))</pre>"
        }
        defer { cmark_parser_free(parser) }

        for name in extensionNames {
            if let syntaxExtension = cmark_find_syntax_extension(name) {
                cmark_parser_attach_syntax_extension(parser, syntaxExtension)
            }
        }

        cmark_parser_feed(parser, markdown, markdown.utf8.count)
        guard let document = cmark_parser_finish(parser) else {
            return "<pre>\(escapeHTML(markdown))</pre>"
        }
        defer { cmark_node_free(document) }

        // A file on disk may hold any HTML, so CMARK_OPT_UNSAFE stays off: cmark then writes
        // a comment in place of each piece of raw HTML, and what is safe to show goes there.
        let rawHTML = QuickLookRawHTML.fragments(in: document)
        guard let cString = cmark_render_html(document, CMARK_OPT_DEFAULT, nil) else {
            return "<pre>\(escapeHTML(markdown))</pre>"
        }
        defer { free(cString) }
        return QuickLookRawHTML.fill(String(cString: cString), with: rawHTML)
    }

    /// `\==text==` stays the words `==text==`, as in the preview. cmark drops
    /// the backslash, so a private character stands in for `\=` until the
    /// highlights are found; code gets its backslash back at once.
    private static let escapedEquals = "\u{E001}"
    private static func renderKeepingEscapedEquals(_ markdown: String) -> String {
        guard markdown.contains("\\="), !markdown.contains(escapedEquals),
            let escape = try? NSRegularExpression(pattern: #"(?<!\\)((?:\\\\)*)\\="#),
            let code = try? NSRegularExpression(pattern: #"<code\b[^>]*>[\s\S]*?</code>"#)
        else { return convertMarkdownToHTML(markdown) }
        let marked = escape.stringByReplacingMatches(
            in: markdown, range: NSRange(markdown.startIndex..., in: markdown), withTemplate: "$1\(escapedEquals)")
        let html = NSMutableString(string: convertMarkdownToHTML(marked))
        for match in code.matches(in: html as String, range: NSRange(location: 0, length: html.length)).reversed() {
            html.replaceOccurrences(of: escapedEquals, with: "\\=", range: match.range)
        }
        // In an address cmark writes the character as its bytes.
        return html.replacingOccurrences(of: "%EE%80%81", with: "=")
    }

    private static func extractFrontmatter(markdown: String, bodyStart: String.Index) -> String? {
        guard bodyStart > markdown.startIndex else { return nil }
        let prefix = String(markdown[..<bodyStart])
        let lines = prefix.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        guard lines.count >= 3 else { return nil }
        var trimmed = lines.dropFirst()
        while let last = trimmed.last, last.trimmingCharacters(in: .whitespaces).isEmpty {
            trimmed = trimmed.dropLast()
        }
        if let last = trimmed.last, last.trimmingCharacters(in: .whitespaces) == "---" {
            trimmed = trimmed.dropLast()
        }
        let joined = trimmed.map(String.init).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return joined.isEmpty ? nil : joined
    }

    private static func renderFrontmatter(_ yaml: String?) -> String {
        guard let yaml else { return "" }
        return """
            <details class="ql-frontmatter">
            <summary>Frontmatter</summary>
            <pre><code>\(escapeHTML(yaml))</code></pre>
            </details>

            """
    }

    private static func transformGitHubAlerts(in html: String) -> String {
        let pattern = #"<blockquote>\s*<p>\[!(NOTE|TIP|IMPORTANT|WARNING|CAUTION)\](?:<br\s*/?>|\r?\n)([\s\S]*?)</blockquote>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return html }
        var output = html
        let matches = regex.matches(in: html, options: [], range: NSRange(html.startIndex..., in: html))
        for match in matches.reversed() {
            guard
                let fullRange = Range(match.range, in: output),
                let kindRange = Range(match.range(at: 1), in: output),
                let restRange = Range(match.range(at: 2), in: output)
            else { continue }
            let kind = String(output[kindRange]).lowercased()
            let title = kind.prefix(1).uppercased() + kind.dropFirst()
            let icon = alertIconSVG(for: kind)
            let rest = String(output[restRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            let replacement = """
                <div class="markdown-alert markdown-alert-\(kind)">
                <p class="markdown-alert-title">\(icon)\(title)</p>
                <p>\(rest)
                </div>
                """
            output.replaceSubrange(fullRange, with: replacement)
        }
        return output
    }

    private static func alertIconSVG(for kind: String) -> String {
        let path: String
        switch kind {
        case "tip":
            path =
                "M8 1.5c-2.363 0-4 1.69-4 3.75 0 .984.424 1.625.984 2.304l.214.253"
                + "c.223.264.47.556.673.848.284.411.537.896.621 1.49a.75.75 0 0 1-1.484.211"
                + "c-.04-.282-.163-.547-.37-.847a8.456 8.456 0 0 0-.542-.68"
                + "c-.084-.1-.173-.205-.268-.32C3.201 7.75 2.5 6.766 2.5 5.25"
                + " 2.5 2.31 4.863 0 8 0s5.5 2.31 5.5 5.25c0 1.516-.701 2.5-1.328 3.259"
                + "-.095.115-.184.22-.268.319-.207.245-.383.453-.541.681"
                + "-.208.3-.33.565-.37.847a.751.751 0 0 1-1.485-.212"
                + "c.084-.593.337-1.078.621-1.489.203-.292.45-.584.673-.848"
                + ".075-.088.147-.173.213-.253.561-.679.985-1.32.985-2.304"
                + " 0-2.06-1.637-3.75-4-3.75ZM5.75 12h4.5a.75.75 0 0 1 0 1.5h-4.5"
                + "a.75.75 0 0 1 0-1.5ZM6 15.25a.75.75 0 0 1 .75-.75h2.5"
                + "a.75.75 0 0 1 0 1.5h-2.5a.75.75 0 0 1-.75-.75Z"
        case "important":
            path =
                "M0 1.75C0 .784.784 0 1.75 0h12.5C15.216 0 16 .784 16 1.75v9.5"
                + "A1.75 1.75 0 0 1 14.25 13H8.06l-2.573 2.573A1.458 1.458 0 0 1 3 14.543V13"
                + "H1.75A1.75 1.75 0 0 1 0 11.25Zm1.75-.25a.25.25 0 0 0-.25.25v9.5"
                + "c0 .138.112.25.25.25h2a.75.75 0 0 1 .75.75v2.19l2.72-2.72"
                + "a.749.749 0 0 1 .53-.22h6.5a.25.25 0 0 0 .25-.25v-9.5"
                + "a.25.25 0 0 0-.25-.25Zm7 2.25v2.5a.75.75 0 0 1-1.5 0v-2.5"
                + "a.75.75 0 0 1 1.5 0ZM9 9a1 1 0 1 1-2 0 1 1 0 0 1 2 0Z"
        case "warning":
            path =
                "M6.457 1.047c.659-1.234 2.427-1.234 3.086 0l6.082 11.378"
                + "A1.75 1.75 0 0 1 14.082 15H1.918a1.75 1.75 0 0 1-1.543-2.575Z"
                + "m1.763.707a.25.25 0 0 0-.44 0L1.698 13.132a.25.25 0 0 0 .22.368h12.164"
                + "a.25.25 0 0 0 .22-.368Zm.53 3.996v2.5a.75.75 0 0 1-1.5 0v-2.5"
                + "a.75.75 0 0 1 1.5 0ZM9 11a1 1 0 1 1-2 0 1 1 0 0 1 2 0Z"
        case "caution":
            path =
                "M4.47.22A.749.749 0 0 1 5 0h6c.199 0 .389.079.53.22l4.25 4.25"
                + "c.141.14.22.331.22.53v6a.749.749 0 0 1-.22.53l-4.25 4.25"
                + "A.749.749 0 0 1 11 16H5a.749.749 0 0 1-.53-.22L.22 11.53"
                + "A.749.749 0 0 1 0 11V5c0-.199.079-.389.22-.53Zm.84 1.28L1.5 5.31v5.38"
                + "l3.81 3.81h5.38l3.81-3.81V5.31L10.69 1.5ZM8 4a.75.75 0 0 1 .75.75v3.5"
                + "a.75.75 0 0 1-1.5 0v-3.5A.75.75 0 0 1 8 4Zm0 8a1 1 0 1 1 0-2 1 1 0 0 1 0 2Z"
        default:
            path =
                "M0 8a8 8 0 1 1 16 0A8 8 0 0 1 0 8Zm8-6.5a6.5 6.5 0 1 0 0 13"
                + " 6.5 6.5 0 0 0 0-13ZM6.5 7.75A.75.75 0 0 1 7.25 7h1a.75.75 0 0 1 .75.75v2.75"
                + "h.25a.75.75 0 0 1 0 1.5h-2a.75.75 0 0 1 0-1.5h.25v-2h-.25"
                + "a.75.75 0 0 1-.75-.75ZM8 6a1 1 0 1 1 0-2 1 1 0 0 1 0 2Z"
        }
        return "<svg class=\"markdown-alert-icon\" viewBox=\"0 0 16 16\" aria-hidden=\"true\"><path d=\"\(path)\"/></svg>"
    }

    private static func wrapTablesForScroll(in html: String) -> String {
        guard html.contains("<table") else { return html }
        return
            html
            .replacingOccurrences(of: "<table", with: "<div class=\"table-scroll\"><table")
            .replacingOccurrences(of: "</table>", with: "</table></div>")
    }

    private static func replaceLocalImagesWithPlaceholders(in html: String) -> String {
        // Finder's sandboxed QLPreviewProvider only receives read access to the .md file itself,
        // so relative local images cannot load from disk. Render a quiet paper pill instead of [?].
        let pattern = #"<img\b([^>]*?)\bsrc="([^"]+)"([^>]*)>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return html
        }
        let matches = regex.matches(in: html, options: [], range: NSRange(html.startIndex..., in: html))
        guard !matches.isEmpty else { return html }

        var output = html
        for match in matches.reversed() {
            guard
                let fullRange = Range(match.range, in: output),
                let srcRange = Range(match.range(at: 2), in: output)
            else { continue }

            let rawSrc = String(output[srcRange])
            guard isRelativeLocalImageSource(rawSrc) else { continue }

            let tagText = String(output[fullRange])
            let altText = extractAltText(from: tagText)
            let label = altText.isEmpty ? rawSrc : "\(altText) · \(rawSrc)"
            // Both come out of cmark's HTML, escaped already.
            let pill = mediaPill(escapedLabel: label)
            output.replaceSubrange(fullRange, with: pill)
        }
        return output
    }

    static func mediaPill(escapedLabel: String) -> String {
        "<span class=\"ql-img-pill\">\(imageIconSVG)\(escapedLabel)</span>"
    }

    private static func isRelativeLocalImageSource(_ rawSrc: String) -> Bool {
        let lower = rawSrc.lowercased()
        return
            !(lower.hasPrefix("http://")
            || lower.hasPrefix("https://")
            || lower.hasPrefix("data:")
            || lower.hasPrefix("cid:")
            || lower.hasPrefix("//"))
    }

    private static func extractAltText(from imgTag: String) -> String {
        let pattern = #"\balt="([^"]*)""#
        guard
            let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
            let match = regex.firstMatch(in: imgTag, options: [], range: NSRange(imgTag.startIndex..., in: imgTag)),
            let range = Range(match.range(at: 1), in: imgTag)
        else { return "" }
        return String(imgTag[range]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let imageIconSVG =
        "<svg class=\"ql-img-pill-icon\" viewBox=\"0 0 16 16\" aria-hidden=\"true\">"
        + "<path d=\"M1.75 2.5a.25.25 0 0 0-.25.25v10.5c0 .138.112.25.25.25h.94l3.6-4.11"
        + "a1.25 1.25 0 0 1 1.84-.04l1.62 1.73 1.4-1.4a1.25 1.25 0 0 1 1.77 0l1.58 1.58V2.75"
        + "a.25.25 0 0 0-.25-.25ZM0 2.75C0 1.784.784 1 1.75 1h12.5c.966 0 1.75.784 1.75 1.75"
        + "v10.5A1.75 1.75 0 0 1 14.25 15H1.75A1.75 1.75 0 0 1 0 13.25ZM11.5 6.5a1.5 1.5 0 1 1 0-3"
        + " 1.5 1.5 0 0 1 0 3Z\"/></svg>"

    private static func formatStatsFooter(stats: NoteStatistics) -> String {
        let formattedWords = NumberFormatter.localizedString(from: NSNumber(value: stats.words), number: .decimal)
        let reading = stats.formattedReadingTime()
        return "\(formattedWords) words · \(reading)"
    }

    static func escapeHTML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static let stylesheet = """
        :root {
          --bg: #FDFCF9;
          --surface: #F5F4ED;
          --border: #E8E6DC;
          --text: #262626;
          --secondary: #6B6A64;
          --accent: #1C5D33;
          --quote-bar: #DDD9CD;
          --mark-bg: rgba(232, 185, 49, 0.30);
          --alert-note: #0969da;
          --alert-note-bg: rgba(9, 105, 218, 0.06);
          --alert-tip: #1a7f37;
          --alert-tip-bg: rgba(26, 127, 55, 0.06);
          --alert-important: #8250df;
          --alert-important-bg: rgba(130, 80, 223, 0.06);
          --alert-warning: #9a6700;
          --alert-warning-bg: rgba(154, 103, 0, 0.06);
          --alert-caution: #cf222e;
          --alert-caution-bg: rgba(207, 34, 46, 0.06);
          --hljs-base: #24292e;
          --hljs-comment: #6a737d;
          --hljs-keyword: #d73a49;
          --hljs-string: #032f62;
          --hljs-number: #005cc5;
          --hljs-attribute: #e36209;
          --hljs-title: #6f42c1;
          --text-font: -apple-system, BlinkMacSystemFont, "Helvetica Neue", "PingFang SC", "Hiragino Sans GB", sans-serif;
          --code-font: ui-monospace, "SF Mono", Menlo, Monaco, Consolas, monospace;
        }
        @media (prefers-color-scheme: dark) {
          :root {
            --bg: #1E1D1B;
            --surface: #282724;
            --border: #3A3936;
            --text: #D6D1C6;
            --secondary: #B5B1A7;
            --accent: #54C59F;
            --quote-bar: #4A4843;
            --mark-bg: rgba(218, 174, 118, 0.25);
            --alert-note: #4493f8;
            --alert-note-bg: rgba(68, 147, 248, 0.10);
            --alert-tip: #3fb950;
            --alert-tip-bg: rgba(63, 185, 80, 0.10);
            --alert-important: #ab7df8;
            --alert-important-bg: rgba(171, 125, 248, 0.10);
            --alert-warning: #d29922;
            --alert-warning-bg: rgba(210, 153, 34, 0.10);
            --alert-caution: #f85149;
            --alert-caution-bg: rgba(248, 81, 73, 0.10);
            --hljs-base: #ABB2BF;
            --hljs-comment: #7F848E;
            --hljs-keyword: #9B79F7;
            --hljs-string: #8FFCCD;
            --hljs-number: #F7CC8F;
            --hljs-attribute: #F7CC8F;
            --hljs-title: #99E0FC;
          }
        }
        * { box-sizing: border-box; }
        html, body {
          margin: 0;
          padding: 0;
          background: var(--bg);
          color: var(--text);
          font-family: var(--text-font);
          font-size: 15px;
          line-height: 1.64;
          letter-spacing: 0.02em;
          -webkit-font-smoothing: subpixel-antialiased;
        }
        .ql-paper {
          max-width: 760px;
          margin: 0 auto;
          padding: 26px 32px 44px;
        }
        .heti {
          line-height: 1.64;
          letter-spacing: 0.02em;
          overflow-wrap: break-word;
          hyphens: auto;
          text-autospace: normal;
        }
        .heti h1, .heti h2, .heti h3, .heti h4, .heti h5, .heti h6 {
          position: relative;
          margin: 0;
          line-height: 1.4;
          margin-block-start: 1.4em;
          margin-block-end: 0.4em;
          font-weight: 600;
          color: var(--text);
          letter-spacing: 0.02em;
          -webkit-font-smoothing: antialiased;
        }
        .heti > *:first-child { margin-block-start: 0 !important; }
        .heti h1 { font-size: 1.76em; margin-block-end: 0.45em; }
        .heti h2 { font-size: 1.41em; }
        .heti h3 { font-size: 1.18em; margin-block-start: 1.3em; }
        .heti h4, .heti h5, .heti h6 { font-size: 1em; margin-block-start: 1.2em; margin-block-end: 0.35em; }
        #write :is(h1, h2, h3, h4, h5, h6) + :not(h1, h2, h3, h4, h5, h6) { margin-block-start: 0; }
        .heti p { margin-block-start: 1.15em; margin-block-end: 1.15em; text-align: left; }
        .heti a { color: var(--accent); text-decoration: none; }
        .heti a:hover { text-decoration: underline; }
        .heti em[lang] { font-style: normal; font-weight: 600; }
        .heti mark { background: var(--mark-bg); color: inherit; padding: 0.08em 0.28em; border-radius: 3px; }
        .heti code {
          font-family: inherit;
          background: var(--surface);
          padding: 0.12em 0.38em;
          border-radius: 4px;
          font-size: 0.94em;
        }
        .heti pre {
          position: relative;
          margin: 1.15em 0;
          padding: 14px 16px;
          background: var(--surface);
          border: 1px solid var(--border);
          border-radius: 6px;
          overflow-x: auto;
        }
        .heti pre[data-lang]::before {
          content: attr(data-lang);
          position: absolute;
          top: 7px;
          right: 11px;
          font-family: var(--text-font);
          font-size: 10.5px;
          letter-spacing: 0.04em;
          text-transform: uppercase;
          color: var(--secondary);
          opacity: 0.72;
          pointer-events: none;
        }
        .heti pre code {
          display: block;
          padding: 0;
          background: transparent;
          color: var(--hljs-base);
          font-family: var(--code-font);
          font-size: 0.87em;
          line-height: 1.6;
          white-space: pre-wrap;
          overflow-wrap: anywhere;
        }
        .hl-k { color: var(--hljs-keyword); }
        .hl-s { color: var(--hljs-string); }
        .hl-c { color: var(--hljs-comment); font-style: italic; }
        .hl-n { color: var(--hljs-number); }
        .hl-a { color: var(--hljs-attribute); }
        .hl-t { color: var(--hljs-title); }
        .heti blockquote {
          position: relative;
          margin: 1.15em 0;
          padding: 0.1em 0 0.1em 12px;
          font-size: calc(1em - 1px);
          color: var(--secondary);
          line-height: 1.64;
        }
        .heti blockquote::before {
          content: "";
          position: absolute;
          left: 0;
          top: 0.32em;
          bottom: 0.32em;
          width: 3px;
          border-radius: 1.5px;
          background: var(--quote-bar);
        }
        .heti blockquote p {
          margin-block-start: 0.2em;
          margin-block-end: 0.2em;
          line-height: 1.64;
        }
        .heti hr {
          border: 0;
          height: 1px;
          background: var(--border);
          margin: 1.6em 0;
        }
        .heti .table-scroll {
          overflow-x: auto;
          max-width: 100%;
          margin: 1.15em 0;
        }
        .heti .table-scroll > table {
          margin: 0;
        }
        .heti table {
          min-width: 100%;
          border-collapse: collapse;
          margin: 1.15em 0;
          font-size: 0.92em;
          border: 1px solid var(--border);
        }
        .heti th, .heti td {
          border: 1px solid var(--border);
          padding: 8px 12px;
          overflow-wrap: break-word;
        }
        .heti th:not([align]), .heti td:not([align]) {
          text-align: left;
        }
        .heti th {
          background: var(--surface);
          font-weight: 600;
        }
        .heti ul, .heti ol { padding-left: 1.5em; margin: 0.85em 0; }
        .heti ul:has(> li > input[type="checkbox"]) { padding-left: 0.15em; list-style: none; }
        .heti li { margin: 0.32em 0; }
        .heti li:has(> input[type="checkbox"]) { list-style: none; }
        .heti input[type="checkbox"] {
          -webkit-appearance: none;
          appearance: none;
          width: 14px;
          height: 14px;
          margin: 0 8px 0 0;
          vertical-align: -2px;
          border: 1.5px solid var(--quote-bar);
          border-radius: 4px;
          background: var(--bg);
          display: inline-grid;
          place-content: center;
        }
        .heti input[type="checkbox"]:checked {
          background: var(--accent);
          border-color: var(--accent);
        }
        .heti input[type="checkbox"]:checked::after {
          content: "";
          width: 4px;
          height: 7px;
          border: solid var(--bg);
          border-width: 0 1.8px 1.8px 0;
          transform: rotate(45deg) translate(-0.5px, -0.5px);
        }
        .heti img { max-width: 100%; height: auto; border-radius: 8px; }
        .ql-img-pill {
          display: inline-flex;
          align-items: center;
          gap: 7px;
          padding: 6px 12px;
          border-radius: 6px;
          background: var(--surface);
          border: 1px solid var(--border);
          color: var(--secondary);
          font-size: 0.86em;
          line-height: 1.4;
        }
        .ql-img-pill-icon {
          width: 14px;
          height: 14px;
          flex-shrink: 0;
          fill: currentColor;
          opacity: 0.78;
        }
        .ql-frontmatter {
          margin-bottom: 18px;
          border: 1px solid var(--border);
          border-radius: 6px;
          background: var(--surface);
        }
        .ql-frontmatter summary {
          padding: 7px 12px;
          font-size: 12.5px;
          color: var(--secondary);
          cursor: pointer;
          user-select: none;
        }
        .ql-frontmatter pre {
          margin: 0;
          padding: 10px 12px;
          border-top: 1px solid var(--border);
          font-family: var(--code-font);
          font-size: 12px;
          color: var(--secondary);
          white-space: pre-wrap;
        }
        .heti .markdown-alert {
          margin: 1.15em 0;
          padding: 0.35em 15px;
          border-radius: 6px;
          background: var(--alert-bg, var(--surface));
          overflow: hidden;
        }
        .heti .markdown-alert p {
          margin-block-start: 0.4em;
          margin-block-end: 0.4em;
          line-height: 1.64;
        }
        .heti .markdown-alert .markdown-alert-title {
          display: flex;
          align-items: center;
          font-weight: 600;
          color: var(--alert-color);
        }
        .heti .markdown-alert .markdown-alert-icon {
          width: 1em;
          height: 1em;
          margin-right: 8px;
          flex-shrink: 0;
          fill: currentColor;
        }
        .heti .markdown-alert-note { --alert-color: var(--alert-note); --alert-bg: var(--alert-note-bg); }
        .heti .markdown-alert-tip { --alert-color: var(--alert-tip); --alert-bg: var(--alert-tip-bg); }
        .heti .markdown-alert-important { --alert-color: var(--alert-important); --alert-bg: var(--alert-important-bg); }
        .heti .markdown-alert-warning { --alert-color: var(--alert-warning); --alert-bg: var(--alert-warning-bg); }
        .heti .markdown-alert-caution { --alert-color: var(--alert-caution); --alert-bg: var(--alert-caution-bg); }
        .ql-footer {
          display: flex;
          justify-content: space-between;
          align-items: center;
          margin-top: 32px;
          padding-top: 14px;
          border-top: 1px solid var(--border);
          font-size: 12px;
          color: var(--secondary);
        }
        .ql-brand { font-weight: 500; color: var(--accent); }
        """
}

/// The raw HTML of a note as Quick Look shows it: `<img>` and `<video>` as the
/// pill an image gets, `<br>` as a break, the text between other tags. The
/// markup written here is this file's own; a note's tags never reach the page.
enum QuickLookRawHTML {
    private static let omitted = "<!-- raw HTML omitted -->"
    /// An attribute stops at `<` and the parts are counted, or a file of
    /// unclosed tags read itself to the end again from each one.
    private static let tokenRegex = try? NSRegularExpression(
        pattern: #"<!--[\s\S]*?(?:-->|$)|<[!?][^>]*(?:>|$)|<(/?)([A-Za-z][A-Za-z0-9-]*)((?:"[^"]*"|'[^']*'|[^'"<>]++){0,256}+)>"#)
    private static let attributeRegex = try? NSRegularExpression(
        pattern: #"([^\s=/"'>]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+)))?"#)
    private static let blockTags: Set<String> = [
        "address", "article", "aside", "blockquote", "center", "dd", "details", "div", "dl", "dt", "figcaption", "figure",
        "footer", "h1", "h2", "h3", "h4", "h5", "h6", "header", "hr", "li", "main", "nav", "ol", "p", "pre", "section",
        "summary", "table", "tbody", "tfoot", "thead", "tr", "ul",
    ]

    /// Raw HTML in the document, or text that may lie inside a `<script>`.
    private struct Piece {
        let node: UnsafeMutablePointer<cmark_node>
        var html: String?
        var isBlock = false
    }

    /// What each piece of raw HTML in the document shows as, in the order cmark
    /// writes its comments. Text between a `<script>` or `<style>` and its end
    /// leaves the document, since a blank line inside one makes it Markdown.
    static func fragments(in document: UnsafeMutablePointer<cmark_node>) -> [String] {
        var nodes: [Piece] = []
        guard let iterator = cmark_iter_new(document) else { return [] }
        var image: UnsafeMutablePointer<cmark_node>?
        while true {
            let event = cmark_iter_next(iterator)
            guard event != CMARK_EVENT_DONE, let node = cmark_iter_get_node(iterator) else { break }
            // An image's own text is its alt, where cmark writes no comment.
            if let current = image {
                if event == CMARK_EVENT_EXIT, node == current { image = nil }
                continue
            }
            guard event == CMARK_EVENT_ENTER else { continue }
            let type = cmark_node_get_type(node)
            if type == CMARK_NODE_HTML_BLOCK || type == CMARK_NODE_HTML_INLINE {
                let html = cmark_node_get_literal(node).map { String(cString: $0) } ?? ""
                nodes.append(Piece(node: node, html: html, isBlock: type == CMARK_NODE_HTML_BLOCK))
            } else if type == CMARK_NODE_IMAGE {
                image = node
                nodes.append(Piece(node: node))
            } else if type == CMARK_NODE_TEXT || type == CMARK_NODE_CODE || type == CMARK_NODE_CODE_BLOCK {
                nodes.append(Piece(node: node))
            }
        }
        cmark_iter_free(iterator)

        // The last place each hidden element ends, so one never closed hides nothing.
        var lastEnd: [String: Int] = [:]
        for (index, item) in nodes.enumerated() {
            guard let html = item.html else { continue }
            for name in ["script", "style"] where html.range(of: "</\(name)", options: .caseInsensitive) != nil {
                lastEnd[name] = index
            }
        }
        var reader = Reader()
        var result: [String] = []
        for (index, item) in nodes.enumerated() {
            if let html = item.html {
                result.append(reader.read(html, isBlock: item.isBlock))
                if let name = reader.hiding, lastEnd[name] ?? -1 <= index { reader.hiding = nil }
            } else if reader.hiding != nil {
                cmark_node_unlink(item.node)
                cmark_node_free(item.node)
            }
        }
        return result
    }

    static func fill(_ html: String, with fragments: [String]) -> String {
        guard !fragments.isEmpty else { return html }
        let pieces = html.components(separatedBy: omitted)
        guard pieces.count == fragments.count + 1 else { return html }
        return zip(pieces, fragments + [""]).map { $0 + $1 }.joined()
    }

    private struct Reader {
        /// The `script` or `style` open at the end of what was read.
        var hiding: String?
        /// A `<video>` with no `src` of its own takes its first `<source>`.
        private var videoNeedsSource = false

        mutating func read(_ html: String, isBlock: Bool) -> String {
            guard let tokenRegex = QuickLookRawHTML.tokenRegex else { return "" }
            let source = html as NSString
            var cursor = 0
            if let name = hiding {
                guard let end = Self.end(of: name, in: source, from: 0) else { return "" }
                hiding = nil
                cursor = end
            }
            var lines: [String] = []
            var line = ""
            var preformatted = false

            func endLine(keepEmpty: Bool = false) {
                let text = line.trimmingCharacters(in: .whitespaces)
                if keepEmpty || !text.isEmpty { lines.append(text) }
                line = ""
            }
            func add(_ text: String) {
                for (index, part) in (preformatted ? text.components(separatedBy: .newlines) : [text]).enumerated() {
                    if index > 0 { endLine() }
                    let words = part.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                    line += QuickLookRawHTML.escape(line.hasSuffix(" ") ? String(words.drop { $0 == " " }) : words)
                }
            }

            for match in tokenRegex.matches(in: html, range: NSRange(location: 0, length: source.length)) {
                guard match.range.location >= cursor else { continue }
                add(source.substring(with: NSRange(location: cursor, length: match.range.location - cursor)))
                cursor = NSMaxRange(match.range)
                guard match.range(at: 2).location != NSNotFound else { continue }
                let name = source.substring(with: match.range(at: 2)).lowercased()
                let isEnd = match.range(at: 1).length > 0
                switch name {
                case "script" where !isEnd, "style" where !isEnd:
                    if let end = Self.end(of: name, in: source, from: cursor) {
                        cursor = end
                    } else {
                        hiding = name
                        cursor = source.length
                    }
                case "br":
                    endLine(keepEmpty: true)
                    if !isBlock { return "<br />" }
                case "img" where !isEnd, "video" where !isEnd, "source" where videoNeedsSource && !isEnd:
                    let values = QuickLookRawHTML.attributes(source.substring(with: match.range(at: 3)))
                    let address = values["src"] ?? ""
                    videoNeedsSource = name == "video" && address.isEmpty
                    if !videoNeedsSource { line += QuickLookRawHTML.pill(alt: values["alt"] ?? "", source: address) }
                case "video":
                    videoNeedsSource = false
                case "td", "th":
                    if !line.hasSuffix(" ") { line += " " }
                default:
                    if QuickLookRawHTML.blockTags.contains(name) { endLine() }
                    if name == "pre" { preformatted = !isEnd }
                }
            }
            if cursor < source.length { add(source.substring(from: cursor)) }
            guard isBlock else { return line }
            endLine()
            while lines.last?.isEmpty == true { lines.removeLast() }
            let shown = lines.drop(while: \.isEmpty)
            return shown.isEmpty ? "" : "<p>\(shown.joined(separator: "<br />\n"))</p>"
        }

        /// The offset after `</name …>`, or nil when it is not in `source`.
        private static func end(of name: String, in source: NSString, from start: Int) -> Int? {
            let rest = NSRange(location: start, length: source.length - start)
            let opening = source.range(of: "</\(name)", options: .caseInsensitive, range: rest)
            guard opening.location != NSNotFound else { return nil }
            let after = NSRange(location: NSMaxRange(opening), length: source.length - NSMaxRange(opening))
            let close = source.range(of: ">", range: after)
            return close.location == NSNotFound ? source.length : NSMaxRange(close)
        }
    }

    private static func pill(alt: String, source: String) -> String {
        // The bytes of an embedded picture are no name for it.
        let name = source.lowercased().hasPrefix("data:") ? "" : source
        let label = [alt, name].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !label.isEmpty || !source.isEmpty else { return "" }
        return QuickLookMarkdownRenderer.mediaPill(escapedLabel: escape(label.joined(separator: " · ")))
    }

    /// The first value of each attribute in a tag, still escaped as written.
    private static func attributes(_ text: String) -> [String: String] {
        guard let attributeRegex else { return [:] }
        let source = text as NSString
        var values: [String: String] = [:]
        for match in attributeRegex.matches(in: text, range: NSRange(location: 0, length: source.length)) {
            let name = source.substring(with: match.range(at: 1)).lowercased()
            let value = (2...4).map { match.range(at: $0) }.first { $0.location != NSNotFound }
            if values[name] == nil { values[name] = value.map(source.substring(with:)) ?? "" }
        }
        return values
    }

    /// Text from raw HTML already writes its entities, so `&` stays.
    private static func escape(_ text: String) -> String {
        text
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
