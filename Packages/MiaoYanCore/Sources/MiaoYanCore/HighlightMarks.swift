import Foundation

/// The highlight rule the Mac preview, the iPhone reader and Finder Quick
/// Look share: `==text==` becomes a `<mark>`, a comparison such as
/// `a == b and c == d` does not.
public enum HighlightMarks {
    private static let highlightSkipElementRegex = try? NSRegularExpression(
        pattern: #"<(pre|code|script|style|kbd|samp|mark)\b[^>]*>[\s\S]*?</\1\s*>"#,
        options: [.caseInsensitive])
    private static let highlightAutolinkElementRegex = try? NSRegularExpression(
        pattern: #"<a\b[^>]*>\s*(?:https?|ftp|mailto):[^\s<]*</a\s*>"#,
        options: [.caseInsensitive])
    /// The spans the preview's KaTeX renders (`common.js`): dollar and
    /// backslash-paren or backslash-bracket math, inline and display.
    private static let highlightMathRegex = try? NSRegularExpression(
        pattern: #"\$\$[\s\S]+?\$\$|(?<![\\$])\$[^$\r\n]+?(?<!\\)\$|\\\([\s\S]+?\\\)|\\\[[\s\S]+?\\\]"#)
    private static let htmlTagTokenRegex = try? NSRegularExpression(pattern: #"<(/?)([A-Za-z0-9-]+)\b[^>]*>"#)
    private static let highlightSpanRegex = try? NSRegularExpression(
        pattern: #"(?<!=)==(?![=\s])([^\r\n]+?)(?<![=\s])==(?!=)"#)
    private static let highlightBlockTagNames: Set<String> = [
        "p", "div", "li", "ul", "ol", "blockquote", "h1", "h2", "h3", "h4", "h5", "h6",
        "table", "thead", "tbody", "tr", "td", "th", "hr", "section", "pre",
    ]
    private static let highlightVoidTagNames: Set<String> = ["br", "img", "input", "hr", "wbr"]

    /// Converts `==text==` outside code, math and HTML tag attributes into `<mark>text</mark>`,
    /// preserving balanced inline markup inside the highlighted span.
    public static func render(in html: String) -> String {
        guard html.contains("=="),
            let skipRegex = highlightSkipElementRegex,
            let tagRegex = htmlTagTokenRegex,
            let spanRegex = highlightSpanRegex
        else { return html }

        let ns = html as NSString
        let fullRange = NSRange(location: 0, length: ns.length)
        var units = [unichar](repeating: 0, count: ns.length)
        ns.getCharacters(&units, range: fullRange)

        // Blocks become line breaks, which a highlight cannot cross; inline
        // code, kbd, samp and mark become opaque text, so `==run `npm i` now==`
        // still closes around them as it does in the editor.
        for match in skipRegex.matches(in: html, range: fullRange) {
            let name = ns.substring(with: match.range(at: 1)).lowercased()
            let fill: unichar = ["pre", "script", "style"].contains(name) ? 0x0A : 0xFFFC
            for idx in match.range.location..<NSMaxRange(match.range) {
                units[idx] = fill
            }
        }
        // Later passes read the text with code already filled, or a `$` in
        // `$HOME` paired with a later one as math and hid a highlight between.
        let withoutCode = String(utf16CodeUnits: units, count: units.count)
        if let autolinkRegex = highlightAutolinkElementRegex {
            for match in autolinkRegex.matches(in: withoutCode, range: fullRange) {
                guard units[match.range.location] != 0x0A else { continue }
                for idx in match.range.location..<NSMaxRange(match.range) {
                    units[idx] = 0xFFFC
                }
            }
        }
        // Math keeps its `==` as an operator; masked as text so a highlight
        // around a whole formula still closes.
        if let mathRegex = highlightMathRegex {
            for match in mathRegex.matches(in: withoutCode, range: fullRange) {
                guard units[match.range.location] != 0x0A else { continue }
                for idx in match.range.location..<NSMaxRange(match.range) where units[idx] != 0x0A {
                    units[idx] = 0xFFFC
                }
            }
        }
        for match in tagRegex.matches(in: html, range: fullRange) {
            guard units[match.range.location] != 0x0A else { continue }
            let name = ns.substring(with: match.range(at: 2)).lowercased()
            let fill: unichar = highlightBlockTagNames.contains(name) ? 0x0A : 0xFFFC
            for idx in match.range.location..<NSMaxRange(match.range) {
                units[idx] = fill
            }
        }

        let masked = String(utf16CodeUnits: units, count: units.count)
        let matches = spanRegex.matches(in: masked, range: fullRange)
        guard !matches.isEmpty else { return html }

        let result = NSMutableString(string: html)
        for match in matches.reversed() {
            let innerRange = match.range(at: 1)
            let inner = result.substring(with: innerRange)
            guard hasBalancedInlineTags(in: inner, tagRegex: tagRegex) else { continue }
            result.replaceCharacters(in: match.range, with: "<mark>\(inner)</mark>")
        }
        return result as String
    }

    private static func hasBalancedInlineTags(in fragment: String, tagRegex: NSRegularExpression) -> Bool {
        guard fragment.contains("<") else { return true }
        let ns = fragment as NSString
        var stack: [String] = []
        for match in tagRegex.matches(in: fragment, range: NSRange(location: 0, length: ns.length)) {
            let full = ns.substring(with: match.range)
            let isClosing = ns.substring(with: match.range(at: 1)) == "/"
            let name = ns.substring(with: match.range(at: 2)).lowercased()
            if highlightVoidTagNames.contains(name) || full.hasSuffix("/>") {
                continue
            }
            if isClosing {
                guard stack.popLast() == name else { return false }
            } else {
                stack.append(name)
            }
        }
        return stack.isEmpty
    }
}
