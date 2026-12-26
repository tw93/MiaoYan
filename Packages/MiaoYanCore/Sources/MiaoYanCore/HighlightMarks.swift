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
    private static let htmlTagTokenRegex = try? NSRegularExpression(pattern: #"<(/?)([A-Za-z0-9-]+)\b[^>]*>"#)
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
            let tagRegex = htmlTagTokenRegex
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
        for range in mathRanges(in: Array(withoutCode.utf16)) where units[range.lowerBound] != 0x0A {
            for idx in range where units[idx] != 0x0A { units[idx] = 0xFFFC }
        }
        for match in tagRegex.matches(in: html, range: fullRange) {
            guard units[match.range.location] != 0x0A else { continue }
            let name = ns.substring(with: match.range(at: 2)).lowercased()
            let fill: unichar = highlightBlockTagNames.contains(name) ? 0x0A : 0xFFFC
            for idx in match.range.location..<NSMaxRange(match.range) {
                units[idx] = fill
            }
        }

        let spans = spanRanges(in: units)
        guard !spans.isEmpty else { return html }

        let result = NSMutableString(string: html)
        for span in spans.reversed() {
            let inner = result.substring(with: NSRange(location: span.lowerBound + 2, length: span.count - 4))
            guard hasBalancedInlineTags(in: inner, tagRegex: tagRegex) else { continue }
            result.replaceCharacters(in: NSRange(span), with: "<mark>\(inner)</mark>")
        }
        return result as String
    }

    /// The editor counts UTF-16 units, the preview counts Unicode scalars.
    /// Only ASCII affects a dollar's meaning, so neither has to transcode.
    public static func isCurrencyDollar(at index: Int, end: Int, value: (Int) -> UInt32) -> Bool {
        var cursor = index + 1
        let digitStart = cursor
        while cursor < end, (48...57).contains(value(cursor)) {
            cursor += 1
        }
        guard cursor > digitStart else { return false }

        if cursor < end,
            value(cursor) == 46 || value(cursor) == 44
        {
            let fractionalStart = cursor + 1
            cursor = fractionalStart
            while cursor < end, (48...57).contains(value(cursor)) {
                cursor += 1
            }
            if cursor == fractionalStart {
                cursor -= 1
            }
        }

        guard cursor < end else { return true }
        let next = value(cursor)
        let isASCIIAlphaNumeric = (48...57).contains(next) || (65...90).contains(next) || (97...122).contains(next)
        let isMathContinuation =
            next == 40 || next == 42 || next == 43 || next == 45 || next == 47 || next == 60
            || next == 61 || next == 62 || next == 92 || next == 94 || next == 95
        let isInlineMathClose = next == 36
        return !isASCIIAlphaNumeric && !isMathContinuation && !isInlineMathClose
    }

    /// The spans the preview's KaTeX renders (`common.js`): dollar and
    /// backslash-paren or backslash-bracket math, inline and display. One pass:
    /// a closer missing once is missing for every later opener, where a regex
    /// read to the end again from each and a long file held Quick Look.
    public static func mathRanges(in text: [unichar]) -> [Range<Int>] {
        let dollar: unichar = 0x24, slash: unichar = 0x5C
        var ranges: [Range<Int>] = []
        var missing = Set<unichar>()
        /// Past the next `first``second` with something before it.
        func end(_ first: unichar, _ second: unichar, from start: Int) -> Int? {
            guard !missing.contains(second) else { return nil }
            var at = start + 3
            while at + 1 < text.count {
                if text[at] == first, text[at + 1] == second { return at + 2 }
                at += 1
            }
            missing.insert(second)
            return nil
        }
        var at = 0
        while at + 1 < text.count {
            var close: Int?
            if text[at] == slash, text[at + 1] == 0x28 {
                close = end(slash, 0x29, from: at)
            } else if text[at] == slash, text[at + 1] == 0x5B {
                close = end(slash, 0x5D, from: at)
            } else if text[at] == dollar, text[at + 1] == dollar {
                close = end(dollar, dollar, from: at)
            } else if text[at] == dollar, at == 0 || (text[at - 1] != slash && text[at - 1] != dollar),
                !isCurrencyDollar(at: at, end: text.count, value: { UInt32(text[$0]) })
            {
                var next = at + 1
                while next < text.count, text[next] != dollar, text[next] != 0x0A, text[next] != 0x0D { next += 1 }
                // The preview requires the dollars to touch their content.
                // A second price like the $6 in "$5 to $6" cannot close math.
                if next < text.count, text[next] == dollar, text[next - 1] != slash,
                    Unicode.Scalar(text[at + 1])?.properties.isWhitespace != true,
                    Unicode.Scalar(text[next - 1])?.properties.isWhitespace != true,
                    next + 1 == text.count || !(48...57).contains(text[next + 1])
                {
                    close = next + 1
                }
            }
            if let close { ranges.append(at..<close) }
            at = close ?? at + 1
        }
        return ranges
    }

    /// Each `==text==` on one line, its marks included: no space inside
    /// either mark and no third `=` beside one. One pass, as above.
    static func spanRanges(in text: [unichar]) -> [Range<Int>] {
        func isGap(_ at: Int) -> Bool {
            at < 0 || at >= text.count || text[at] == 0x3D || Unicode.Scalar(text[at])?.properties.isWhitespace == true
        }
        var ranges: [Range<Int>] = []
        var open: Int?
        var at = 0
        while at < text.count {
            if text[at] == 0x0A || text[at] == 0x0D { open = nil }
            guard text[at] == 0x3D, at + 1 < text.count, text[at + 1] == 0x3D else {
                at += 1
                continue
            }
            if let start = open, at >= start + 3, !isGap(at - 1), at + 2 >= text.count || text[at + 2] != 0x3D {
                ranges.append(start..<at + 2)
                open = nil
                at += 2
                continue
            }
            if open == nil, at == 0 || text[at - 1] != 0x3D, at + 2 < text.count, !isGap(at + 2) { open = at }
            at += 1
        }
        return ranges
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
