import CMarkGFM
import Foundation
import MiaoYanCore

extension String {
    func matches(_ pattern: String) -> Bool {
        return self.range(of: pattern, options: .regularExpression) != nil
    }
}

private struct MarkdownMathDelimiter {
    let left: [Unicode.Scalar]
    let right: [Unicode.Scalar]
}

private let markdownMathDelimiters = [
    MarkdownMathDelimiter(left: Array("$$".unicodeScalars), right: Array("$$".unicodeScalars)),
    MarkdownMathDelimiter(left: Array("$".unicodeScalars), right: Array("$".unicodeScalars)),
    MarkdownMathDelimiter(left: Array("\\(".unicodeScalars), right: Array("\\)".unicodeScalars)),
    MarkdownMathDelimiter(left: Array("\\[".unicodeScalars), right: Array("\\]".unicodeScalars)),
]
private let markdownExtensionNames = ["table", "footnotes", "strikethrough", "tasklist", "autolink"]
private let katexIgnoredHTMLRegex: NSRegularExpression = {
    let pattern = #"<(script|noscript|style|textarea|pre|code|option)\b[^>]*>[\s\S]*?</\1\s*>"#
    guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
        preconditionFailure("katexIgnoredHTMLRegex literal is invalid: \(pattern)")
    }
    return regex
}()

/// Precedes a newline inside protected math. Under the MiaoYan line-break mode
/// cmark turns every newline in a paragraph into `<br />`, which splits a
/// multi-line `\[ \]`, `\( \)` or mid-paragraph `$$` across text nodes, and
/// KaTeX's auto-render never pairs delimiters across nodes. The render drops
/// the marker together with the break it caused, so math reads the same in
/// both line-break modes. The caller marks only notes that do not already hold
/// this private-use scalar, so stripping it never removes the note's own text.
private let mathLineBreakMarker: Unicode.Scalar = "\u{E000}"
private let highlightEscapeMarker: Unicode.Scalar = "\u{E001}"

/// Shields math from Markdown emphasis, code, link, and raw-HTML parsing.
/// KaTeX receives the original text because cmark/marked decode numeric HTML
/// entities after their Markdown pass. Newlines stay literal so source line
/// positions remain stable; with `marksLineBreaks` each line inside math that
/// is not blank ends in `mathLineBreakMarker`, and a blank line still ends
/// the paragraph as before.
///
/// With `literalEscapedDollars`, a `\$` outside code and math becomes a dollar
/// sign the math pass skips. cmark drops the backslash of a Markdown escape,
/// so without this `\$x and \$y` reached KaTeX as the formula `$x and $y`; KaTeX's
/// auto-render has no escape option of its own (`processEscapes` is MathJax's).
func protectMarkdownMath(_ markdown: String, marksLineBreaks: Bool = false, literalEscapedDollars: Bool = false) -> String {
    guard markdown.contains("$") || markdown.contains("\\(") || markdown.contains("\\[") else {
        return markdown
    }

    let scalars = Array(markdown.unicodeScalars)
    let codeMask = markdownCodeMask(in: scalars, markdown: markdown)
    // Backslash-paren and backslash-bracket math counts only in a note that
    // writes no `$` math: beside `$` math they are Markdown escapes, as in
    // \[1\] for a literal [1], and cmark drops their backslash once they are
    // not shielded here (maintainer, 2026-11-21).
    let bracketsAreMath =
        !markdown.contains("$") || !(markdown.contains("\\(") || markdown.contains("\\["))
        || !containsDollarMath(scalars, codeMask: codeMask)
    let delimiters = bracketsAreMath ? markdownMathDelimiters : markdownDollarDelimiters
    var protected = ""
    protected.reserveCapacity(markdown.utf8.count)

    var index = 0
    while index < scalars.count {
        if literalEscapedDollars, isEscapedDollar(in: scalars, at: index, codeMask: codeMask) {
            protected.append(literalDollarHTML)
            index += 2
            continue
        }
        guard !codeMask[index],
            let delimiter = delimiters.first(where: {
                matches($0.left, in: scalars, at: index, codeMask: codeMask)
                    && !isEscaped(in: scalars, at: index)
                    && !isCurrencyDollar($0.left, in: scalars, at: index)
                    && canOpenInlineDollar($0.left, in: scalars, at: index)
            }),
            let end = findMathEnd(
                delimiter.right,
                in: scalars,
                from: index + delimiter.left.count,
                codeMask: codeMask
            )
        else {
            protected.unicodeScalars.append(scalars[index])
            index += 1
            continue
        }

        appendProtectedMathScalars(delimiter.left, to: &protected)
        var previous: Unicode.Scalar?
        for scalar in scalars[(index + delimiter.left.count)..<end] {
            if marksLineBreaks, isLineBreak(scalar), !(previous.map(isLineBreak) ?? false) {
                protected.unicodeScalars.append(mathLineBreakMarker)
            }
            appendProtectedMathScalar(scalar, to: &protected)
            previous = scalar
        }
        appendProtectedMathScalars(delimiter.right, to: &protected)
        index = end + delimiter.right.count
    }

    return protected
}

private let markdownDollarDelimiters = Array(markdownMathDelimiters.prefix(2))

/// Whether a `$` or `$$` outside code opens math that closes, by the rules
/// the protection pass itself uses.
private func containsDollarMath(_ scalars: [Unicode.Scalar], codeMask: [Bool]) -> Bool {
    for index in scalars.indices where scalars[index] == "$" && !codeMask[index] {
        for delimiter in markdownDollarDelimiters
        where matches(delimiter.left, in: scalars, at: index, codeMask: codeMask)
            && !isEscaped(in: scalars, at: index)
            && !isCurrencyDollar(delimiter.left, in: scalars, at: index)
            && canOpenInlineDollar(delimiter.left, in: scalars, at: index)
            && findMathEnd(delimiter.right, in: scalars, from: index + delimiter.left.count, codeMask: codeMask) != nil
        {
            return true
        }
    }
    return false
}

private func findMathEnd(
    _ delimiter: [Unicode.Scalar],
    in scalars: [Unicode.Scalar],
    from start: Int,
    codeMask: [Bool]
) -> Int? {
    var index = start
    var braceLevel = 0

    while index < scalars.count {
        if codeMask[index] {
            return nil
        }
        if isInlineDollar(delimiter), startsBlankLine(in: scalars, at: index) {
            return nil
        }
        if braceLevel <= 0,
            matches(delimiter, in: scalars, at: index, codeMask: codeMask),
            !isCurrencyDollar(delimiter, in: scalars, at: index),
            canCloseInlineDollar(delimiter, in: scalars, at: index, from: start)
        {
            return index
        }

        switch scalars[index].value {
        case 92:  // Backslash escapes the following scalar inside KaTeX.
            index += min(2, scalars.count - index)
        case 123:  // {
            braceLevel += 1
            index += 1
        case 125:  // }
            braceLevel -= 1
            index += 1
        default:
            index += 1
        }
    }

    return nil
}

private func matches(
    _ candidate: [Unicode.Scalar],
    in scalars: [Unicode.Scalar],
    at index: Int,
    codeMask: [Bool]
) -> Bool {
    guard index + candidate.count <= scalars.count else { return false }
    for offset in candidate.indices {
        guard !codeMask[index + offset], scalars[index + offset] == candidate[offset] else {
            return false
        }
    }
    return true
}

// Inline `$` pairs the way GitHub pairs it, so prose with shell variables
// or prices (`Set $PATH first.` then, paragraphs later, `$HOME`) is not one
// formula that hides the headings and lists between them: the range stays in
// its paragraph, the opening `$` is not followed by whitespace, and the
// closing one is not preceded by whitespace or followed by a digit.

private func isInlineDollar(_ delimiter: [Unicode.Scalar]) -> Bool {
    delimiter.count == 1 && delimiter[0].value == 36
}

private func isWhitespace(_ scalar: Unicode.Scalar) -> Bool {
    scalar.properties.isWhitespace
}

private func canOpenInlineDollar(_ delimiter: [Unicode.Scalar], in scalars: [Unicode.Scalar], at index: Int) -> Bool {
    guard isInlineDollar(delimiter) else { return true }
    return index + 1 < scalars.count && !isWhitespace(scalars[index + 1])
}

private func canCloseInlineDollar(
    _ delimiter: [Unicode.Scalar],
    in scalars: [Unicode.Scalar],
    at index: Int,
    from start: Int
) -> Bool {
    guard isInlineDollar(delimiter) else { return true }
    guard index > start, !isWhitespace(scalars[index - 1]) else { return false }
    return index + 1 >= scalars.count || !(48...57).contains(scalars[index + 1].value)
}

/// A line break followed by a line holding only spaces or tabs.
private func startsBlankLine(in scalars: [Unicode.Scalar], at index: Int) -> Bool {
    guard isLineBreak(scalars[index]) else { return false }
    var cursor = index + 1
    if scalars[index].value == 13, cursor < scalars.count, scalars[cursor].value == 10 {
        cursor += 1
    }
    while cursor < scalars.count, scalars[cursor].value == 32 || scalars[cursor].value == 9 {
        cursor += 1
    }
    return cursor < scalars.count && isLineBreak(scalars[cursor])
}

/// The same class the preview's currency guard uses, so KaTeX skips it.
let literalDollarHTML = "<span class=\"skip-math-dollar\">&#36;</span>"

/// A backslash that is not itself escaped, followed by `$`, neither in code.
private func isEscapedDollar(in scalars: [Unicode.Scalar], at index: Int, codeMask: [Bool]) -> Bool {
    index + 1 < scalars.count
        && scalars[index].value == 92 && scalars[index + 1].value == 36
        && !codeMask[index] && !codeMask[index + 1]
        && !isEscaped(in: scalars, at: index)
}

private func isEscaped(in scalars: [Unicode.Scalar], at index: Int) -> Bool {
    guard index > 0 else { return false }
    var cursor = index - 1
    var backslashCount = 0
    while scalars[cursor].value == 92 {
        backslashCount += 1
        guard cursor > 0 else { break }
        cursor -= 1
    }
    return backslashCount % 2 == 1
}

/// Mirrors the preview's currency guard so two prices on separate lines do
/// not become one giant inline-math range that suppresses Markdown between
/// them. Math such as `$2+2$` is not classified as currency.
private func isCurrencyDollar(
    _ delimiter: [Unicode.Scalar],
    in scalars: [Unicode.Scalar],
    at index: Int
) -> Bool {
    guard delimiter.count == 1, delimiter[0].value == 36 else { return false }
    var cursor = index + 1
    let digitStart = cursor
    while cursor < scalars.count, (48...57).contains(scalars[cursor].value) {
        cursor += 1
    }
    guard cursor > digitStart else { return false }

    if cursor < scalars.count,
        scalars[cursor].value == 46 || scalars[cursor].value == 44
    {
        let fractionalStart = cursor + 1
        cursor = fractionalStart
        while cursor < scalars.count, (48...57).contains(scalars[cursor].value) {
            cursor += 1
        }
        if cursor == fractionalStart {
            cursor -= 1
        }
    }

    guard cursor < scalars.count else { return true }
    let next = scalars[cursor].value
    let isASCIIAlphaNumeric = (48...57).contains(next) || (65...90).contains(next) || (97...122).contains(next)
    let isMathContinuation =
        next == 40 || next == 42 || next == 43 || next == 45 || next == 47 || next == 60
        || next == 61 || next == 62 || next == 92 || next == 94 || next == 95
    let isInlineMathClose = next == delimiter[0].value
    return !isASCIIAlphaNumeric && !isMathContinuation && !isInlineMathClose
}

private func appendProtectedMathScalars(_ scalars: [Unicode.Scalar], to output: inout String) {
    for scalar in scalars {
        appendProtectedMathScalar(scalar, to: &output)
    }
}

private func isLineBreak(_ scalar: Unicode.Scalar) -> Bool {
    scalar.value == 10 || scalar.value == 13
}

private func appendProtectedMathScalar(_ scalar: Unicode.Scalar, to output: inout String) {
    if isLineBreak(scalar) {
        output.unicodeScalars.append(scalar)
    } else {
        output.append(contentsOf: "&#\(scalar.value);")
    }
}

/// Marks fenced and inline code before scanning math. A delimiter that crosses
/// a code boundary is intentionally left untouched, matching KaTeX's ignored
/// CODE/PRE behavior after Markdown rendering.
private func markdownCodeMask(in scalars: [Unicode.Scalar], markdown: String) -> [Bool] {
    var mask = Array(repeating: false, count: scalars.count)
    maskMarkdownCodeBlocks(in: scalars, markdown: markdown, mask: &mask)

    var index = 0
    while index < scalars.count {
        guard !mask[index], scalars[index].value == 96,
            !isEscaped(in: scalars, at: index)
        else {
            index += 1
            continue
        }

        let runLength = scalarRunLength(96, in: scalars, from: index)
        var closingIndex = index + runLength
        var foundClosingIndex: Int?

        while closingIndex < scalars.count {
            if mask[closingIndex] {
                break
            }
            if scalars[closingIndex].value == 96 {
                let closingLength = scalarRunLength(96, in: scalars, from: closingIndex)
                if closingLength == runLength {
                    foundClosingIndex = closingIndex
                    break
                }
                closingIndex += closingLength
            } else {
                closingIndex += 1
            }
        }

        guard let closing = foundClosingIndex else {
            index += runLength
            continue
        }
        for codeIndex in index..<(closing + runLength) {
            mask[codeIndex] = true
        }
        index = closing + runLength
    }

    maskKaTeXIgnoredHTML(in: scalars, markdown: markdown, mask: &mask)

    return mask
}

/// KaTeX never visits these elements. Protecting their source would be at
/// best unnecessary and can be destructive for raw-text tags such as script,
/// where browsers intentionally do not decode numeric HTML entities.
private func maskKaTeXIgnoredHTML(
    in scalars: [Unicode.Scalar],
    markdown: String,
    mask: inout [Bool]
) {
    let fullRange = NSRange(markdown.startIndex..., in: markdown)
    katexIgnoredHTMLRegex.enumerateMatches(
        in: markdown,
        options: [],
        range: fullRange
    ) { match, _, _ in
        guard let match,
            let stringRange = Range(match.range, in: markdown)
        else {
            return
        }

        let start = markdown.unicodeScalars.distance(
            from: markdown.unicodeScalars.startIndex,
            to: stringRange.lowerBound)
        let end = markdown.unicodeScalars.distance(
            from: markdown.unicodeScalars.startIndex,
            to: stringRange.upperBound)
        guard start < end, start < mask.count, !mask[start] else { return }
        for index in start..<min(end, scalars.count) {
            mask[index] = true
        }
    }
}

/// Uses cmark's own block parser so indented, quoted, and list-nested code
/// follow exactly the same CommonMark container rules as the final render.
private func maskMarkdownCodeBlocks(
    in scalars: [Unicode.Scalar],
    markdown: String,
    mask: inout [Bool]
) {
    cmark_gfm_core_extensions_ensure_registered()
    guard let parser = cmark_parser_new(CMARK_OPT_FOOTNOTES | CMARK_OPT_STRIKETHROUGH_DOUBLE_TILDE) else { return }
    defer { cmark_parser_free(parser) }
    for extensionName in markdownExtensionNames {
        if let syntaxExtension = cmark_find_syntax_extension(extensionName) {
            cmark_parser_attach_syntax_extension(parser, syntaxExtension)
        }
    }
    cmark_parser_feed(parser, markdown, markdown.utf8.count)
    guard let root = cmark_parser_finish(parser) else { return }
    defer { cmark_node_free(root) }
    guard let iterator = cmark_iter_new(root) else { return }
    defer { cmark_iter_free(iterator) }

    var lineStarts = [0]
    var lineIndex = 0
    while lineIndex < scalars.count {
        let value = scalars[lineIndex].value
        if value == 13 {
            if lineIndex + 1 < scalars.count, scalars[lineIndex + 1].value == 10 {
                lineIndex += 1
            }
            lineStarts.append(lineIndex + 1)
        } else if value == 10 {
            lineStarts.append(lineIndex + 1)
        }
        lineIndex += 1
    }

    while cmark_iter_next(iterator) != CMARK_EVENT_DONE {
        guard let node = cmark_iter_get_node(iterator),
            cmark_node_get_type(node) == CMARK_NODE_CODE_BLOCK
        else {
            continue
        }

        let startLine = max(Int(cmark_node_get_start_line(node)) - 1, 0)
        let endLine = max(Int(cmark_node_get_end_line(node)), 0)
        guard startLine < lineStarts.count else { continue }
        let start = lineStarts[startLine]
        let end = endLine < lineStarts.count ? lineStarts[endLine] : scalars.count
        if start < end {
            for index in start..<end {
                mask[index] = true
            }
        }
    }
}

private func scalarRunLength(
    _ value: UInt32,
    in scalars: [Unicode.Scalar],
    from start: Int
) -> Int {
    var end = start
    while end < scalars.count, scalars[end].value == value {
        end += 1
    }
    return end - start
}

/// `documentLanguage` is the page's `<html lang>`, when it has one; emphasis
/// in Han alone takes it when it is Chinese, Japanese or Korean.
func renderMarkdownHTML(markdown: String, useGithubLineBreak: Bool, documentLanguage: String? = nil) -> String? {
    cmark_gfm_core_extensions_ensure_registered()

    guard let parser = cmark_parser_new(CMARK_OPT_FOOTNOTES | CMARK_OPT_STRIKETHROUGH_DOUBLE_TILDE) else { return nil }
    defer { cmark_parser_free(parser) }

    for extensionName in markdownExtensionNames {
        if let syntaxExtension = cmark_find_syntax_extension(extensionName) {
            cmark_parser_attach_syntax_extension(parser, syntaxExtension)
        }
    }

    let marksMathLineBreaks = !markdown.unicodeScalars.contains(mathLineBreakMarker)
    let marksEscapedHighlight = markdown.contains("\\=") && !markdown.unicodeScalars.contains(highlightEscapeMarker)
    let escapedHighlightMarkdown = marksEscapedHighlight ? protectEscapedHighlight(in: markdown) : markdown
    let protectedMarkdown = protectMarkdownMath(
        escapedHighlightMarkdown, marksLineBreaks: marksMathLineBreaks, literalEscapedDollars: true)
    cmark_parser_feed(parser, protectedMarkdown, protectedMarkdown.utf8.count)
    guard let node = cmark_parser_finish(parser) else { return nil }
    defer { cmark_node_free(node) }

    var res: String
    if useGithubLineBreak {
        res = String(cString: cmark_render_html(node, CMARK_OPT_UNSAFE | CMARK_OPT_NOBREAKS | CMARK_OPT_SOURCEPOS, nil))
    } else {
        res = String(cString: cmark_render_html(node, CMARK_OPT_UNSAFE | CMARK_OPT_HARDBREAKS | CMARK_OPT_SOURCEPOS, nil))
    }
    if marksMathLineBreaks {
        let marker = String(mathLineBreakMarker)
        res = res.replacingOccurrences(of: marker + "<br />", with: "").replacingOccurrences(of: marker, with: "")
    }

    // Match <p> with or without data-sourcepos attribute, capture both to preserve the attrs.
    let pattern = #"(<p\b[^>]*>)(\$\$[\s\S]*?\$\$)<\/p>"#
    let regex = try? NSRegularExpression(pattern: pattern, options: [])
    let nsRes = res as NSString
    var newRes = res
    regex?.enumerateMatches(in: res, options: [], range: NSRange(location: 0, length: nsRes.length)) { match, _, _ in
        guard let match = match else { return }
        let openTag = nsRes.substring(with: match.range(at: 1))
        let formulaBlock = nsRes.substring(with: match.range(at: 2))
        let cleaned = formulaBlock.replacingOccurrences(of: "<br>", with: "")
            .replacingOccurrences(of: "<br />", with: "")
        let fullMatch = nsRes.substring(with: match.range(at: 0))
        let replaced = "\(openTag)\(cleaned)</p>"
        newRes = newRes.replacingOccurrences(of: fullMatch, with: replaced)
    }
    // In a loose list cmark-gfm writes a task's box before the item's <p>,
    // a line above the text; GitHub puts it inside.
    newRes = newRes.replacingOccurrences(of: #"(<li\b[^>]*>)(<input type="checkbox"[^>]*/>)\s*(<p\b[^>]*>)"#, with: "$1$3$2 ", options: .regularExpression)

    let hanLanguage = documentLanguage.flatMap { lang in ["zh", "ja", "ko"].contains(where: lang.hasPrefix) ? lang : nil } ?? "zh"
    return restoreEscapedHighlight(
        Emphasis.markCJK(
            in: renderHighlightMarks(in: renderAttachmentMedia(in: renderEmptyTaskItems(in: transformGitHubAlerts(in: newRes)))),
            hanLanguage: hanLanguage),
        enabled: marksEscapedHighlight)
}

private func restoreEscapedHighlight(_ html: String, enabled: Bool) -> String {
    enabled ? html.replacingOccurrences(of: String(highlightEscapeMarker), with: "=") : html
}

/// Shields `\=` outside fenced and inline code before cmark strips Markdown
/// punctuation escapes, so `\==text==` stays literal `==text==`.
private func protectEscapedHighlight(in markdown: String) -> String {
    let scalars = Array(markdown.unicodeScalars)
    let codeMask = markdownCodeMask(in: scalars, markdown: markdown)
    var out = ""
    out.reserveCapacity(markdown.utf8.count)
    var index = 0
    while index < scalars.count {
        if index + 1 < scalars.count,
            scalars[index].value == 92,
            scalars[index + 1].value == 61,
            !codeMask[index],
            !codeMask[index + 1],
            !isEscaped(in: scalars, at: index)
        {
            out.unicodeScalars.append(highlightEscapeMarker)
            index += 2
            continue
        }
        out.unicodeScalars.append(scalars[index])
        index += 1
    }
    return out
}

private let highlightSkipElementRegex = try? NSRegularExpression(
    pattern: #"<(pre|code|script|style|kbd|samp|mark)\b[^>]*>[\s\S]*?</\1\s*>"#,
    options: [.caseInsensitive])
private let highlightAutolinkElementRegex = try? NSRegularExpression(
    pattern: #"<a\b[^>]*>\s*(?:https?|ftp|mailto):[^\s<]*</a\s*>"#,
    options: [.caseInsensitive])
/// The spans the preview's KaTeX renders (`common.js`): dollar and
/// backslash-paren or backslash-bracket math, inline and display.
private let highlightMathRegex = try? NSRegularExpression(
    pattern: #"\$\$[\s\S]+?\$\$|(?<![\\$])\$[^$\r\n]+?(?<!\\)\$|\\\([\s\S]+?\\\)|\\\[[\s\S]+?\\\]"#)
private let htmlTagTokenRegex = try? NSRegularExpression(pattern: #"<(/?)([A-Za-z0-9-]+)\b[^>]*>"#)
private let highlightSpanRegex = try? NSRegularExpression(
    pattern: #"(?<!=)==(?![=\s])([^\r\n]+?)(?<![=\s])==(?!=)"#)
private let highlightBlockTagNames: Set<String> = [
    "p", "div", "li", "ul", "ol", "blockquote", "h1", "h2", "h3", "h4", "h5", "h6",
    "table", "thead", "tbody", "tr", "td", "th", "hr", "section", "pre",
]
private let highlightVoidTagNames: Set<String> = ["br", "img", "input", "hr", "wbr"]

/// Converts `==text==` outside code, math and HTML tag attributes into `<mark>text</mark>`,
/// preserving balanced inline markup inside the highlighted span.
func renderHighlightMarks(in html: String) -> String {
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

private func hasBalancedInlineTags(in fragment: String, tagRegex: NSRegularExpression) -> Bool {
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

private let attachmentImageRegex = try? NSRegularExpression(pattern: #"<img src="([^"]*)" alt="([^"]*)"(?: title="[^"]*")? />"#)

/// An image whose file is a video plays in place, as Obsidian and Logseq
/// draw `![](clip.mov)`, and a file the Mac put in `files/` that is no
/// picture (`![](/files/report.pdf)`, how it has written a dropped PDF) is a
/// link to it, where it used to be an image that never loaded. The iPhone
/// and iPad reader shares this function, so a video taken on the phone
/// plays on the Mac too.
func renderAttachmentMedia(in html: String) -> String {
    guard html.contains("<img"), let regex = attachmentImageRegex else { return html }
    let source = html as NSString
    let result = NSMutableString(string: html)
    for match in regex.matches(in: html, range: NSRange(location: 0, length: source.length)).reversed() {
        let src = source.substring(with: match.range(at: 1))
        let path = src.split(whereSeparator: { $0 == "?" || $0 == "#" }).first.map(String.init) ?? src
        let unescaped = path.replacingOccurrences(of: "&amp;", with: "&")
        let decoded = unescaped.removingPercentEncoding ?? unescaped
        let replacement: String
        switch AttachmentFile.kind(ofExtension: (decoded as NSString).pathExtension) {
        case .video:
            replacement = "<video src=\"\(src)\" controls></video>"
        case .file where decoded.hasPrefix("/files/") || decoded.hasPrefix("files/"):
            let alt = source.substring(with: match.range(at: 2))
            let name =
                alt.isEmpty
                ? (decoded as NSString).lastPathComponent.replacingOccurrences(of: "&", with: "&amp;")
                    .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
                : alt
            replacement = "<a href=\"\(src)\">\(name)</a>"
        default:
            continue
        }
        result.replaceCharacters(in: match.range, with: replacement)
    }
    return result as String
}

private let emptyTaskItemRegex = try? NSRegularExpression(
    pattern: #"(<li\b[^>]*>)(\s*<p\b[^>]*>)?\[([ xX])\]\s*(</p>)?(?=\s*(?:</li>|<ul|<ol))"#)

/// A list item that is only `[ ]` or `[x]` becomes a checkbox, as Obsidian
/// draws it, so a task list can be laid out before its items are written.
/// GitHub Flavored Markdown needs text after the brackets and left these as
/// literal brackets (maintainer, 2026-10-15). `[]` without a space stays text.
/// The `<li>` keeps its data-sourcepos, so a click still toggles that line.
func renderEmptyTaskItems(in html: String) -> String {
    guard html.contains("["), let regex = emptyTaskItemRegex else { return html }
    let ns = html as NSString
    var result = ""
    var last = 0
    for match in regex.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
        result += ns.substring(with: NSRange(location: last, length: match.range.location - last))
        let item = ns.substring(with: match.range(at: 1))
        let open = match.range(at: 2).location == NSNotFound ? "" : ns.substring(with: match.range(at: 2))
        let close = match.range(at: 4).location == NSNotFound ? "" : ns.substring(with: match.range(at: 4))
        let checked = ns.substring(with: match.range(at: 3)) == " " ? "" : "checked=\"\" "
        result += "\(item)\(open)<input type=\"checkbox\" \(checked)disabled=\"\" />\(close)"
        last = NSMaxRange(match.range)
    }
    result += ns.substring(from: last)
    return result
}

// MARK: - GitHub Alerts

private struct GitHubAlertKind {
    let className: String
    let title: String
    let iconPath: String
}

// Octicon 16px paths (info, light-bulb, report, alert, stop), same icons GitHub renders.
private let githubAlertKinds: [String: GitHubAlertKind] = [
    "NOTE": GitHubAlertKind(
        className: "note", title: "Note",
        iconPath: "M0 8a8 8 0 1 1 16 0A8 8 0 0 1 0 8Zm8-6.5a6.5 6.5 0 1 0 0 13 6.5 6.5 0 0 0 0-13Z"
            + "M6.5 7.75A.75.75 0 0 1 7.25 7h1a.75.75 0 0 1 .75.75v2.75h.25a.75.75 0 0 1 0 1.5h-2a.75.75 0 0 1 0-1.5h.25v-2h-.25a.75.75 0 0 1-.75-.75Z"
            + "M8 6a1 1 0 1 1 0-2 1 1 0 0 1 0 2Z"),
    "TIP": GitHubAlertKind(
        className: "tip", title: "Tip",
        iconPath: "M8 1.5c-2.363 0-4 1.69-4 3.75 0 .984.424 1.625.984 2.304l.214.253c.223.264.47.556.673.848.284.411.537.896.621 1.49"
            + "a.75.75 0 0 1-1.484.211c-.04-.282-.163-.547-.37-.847a8.456 8.456 0 0 0-.542-.68c-.084-.1-.173-.205-.268-.32"
            + "C3.201 7.75 2.5 6.766 2.5 5.25 2.5 2.31 4.863 0 8 0s5.5 2.31 5.5 5.25c0 1.516-.701 2.5-1.328 3.259-.095.115-.184.22-.268.319"
            + "-.207.245-.383.453-.541.681-.208.3-.33.565-.37.847a.751.751 0 0 1-1.485-.212c.084-.593.337-1.078.621-1.489"
            + ".203-.292.45-.584.673-.848.075-.088.147-.173.213-.253.561-.679.985-1.32.985-2.304 0-2.06-1.637-3.75-4-3.75Z"
            + "M5.75 12h4.5a.75.75 0 0 1 0 1.5h-4.5a.75.75 0 0 1 0-1.5ZM6 15.25a.75.75 0 0 1 .75-.75h2.5a.75.75 0 0 1 0 1.5h-2.5a.75.75 0 0 1-.75-.75Z"),
    "IMPORTANT": GitHubAlertKind(
        className: "important", title: "Important",
        iconPath: "M0 1.75C0 .784.784 0 1.75 0h12.5C15.216 0 16 .784 16 1.75v9.5A1.75 1.75 0 0 1 14.25 13H8.06l-2.573 2.573"
            + "A1.458 1.458 0 0 1 3 14.543V13H1.75A1.75 1.75 0 0 1 0 11.25Zm1.75-.25a.25.25 0 0 0-.25.25v9.5c0 .138.112.25.25.25h2"
            + "a.75.75 0 0 1 .75.75v2.19l2.72-2.72a.749.749 0 0 1 .53-.22h6.5a.25.25 0 0 0 .25-.25v-9.5a.25.25 0 0 0-.25-.25Z"
            + "m7 2.25v2.5a.75.75 0 0 1-1.5 0v-2.5a.75.75 0 0 1 1.5 0ZM9 9a1 1 0 1 1-2 0 1 1 0 0 1 2 0Z"),
    "WARNING": GitHubAlertKind(
        className: "warning", title: "Warning",
        iconPath: "M6.457 1.047c.659-1.234 2.427-1.234 3.086 0l6.082 11.378A1.75 1.75 0 0 1 14.082 15H1.918a1.75 1.75 0 0 1-1.543-2.575Z"
            + "m1.763.707a.25.25 0 0 0-.44 0L1.698 13.132a.25.25 0 0 0 .22.368h12.164a.25.25 0 0 0 .22-.368Z"
            + "m.53 3.996v2.5a.75.75 0 0 1-1.5 0v-2.5a.75.75 0 0 1 1.5 0ZM9 11a1 1 0 1 1-2 0 1 1 0 0 1 2 0Z"),
    "CAUTION": GitHubAlertKind(
        className: "caution", title: "Caution",
        iconPath: "M4.47.22A.749.749 0 0 1 5 0h6c.199 0 .389.079.53.22l4.25 4.25c.141.14.22.331.22.53v6a.749.749 0 0 1-.22.53"
            + "l-4.25 4.25A.749.749 0 0 1 11 16H5a.749.749 0 0 1-.53-.22L.22 11.53A.749.749 0 0 1 0 11V5c0-.199.079-.389.22-.53Z"
            + "m.84 1.28L1.5 5.31v5.38l3.81 3.81h5.38l3.81-3.81V5.31L10.69 1.5ZM8 4a.75.75 0 0 1 .75.75v3.5a.75.75 0 0 1-1.5 0v-3.5"
            + "A.75.75 0 0 1 8 4Zm0 8a1 1 0 1 1 0-2 1 1 0 0 1 0 2Z"),
]

private let githubAlertOpenRegex: NSRegularExpression = {
    let pattern = #"<blockquote([^>]*)>\s*<p([^>]*)>\[!(NOTE|TIP|IMPORTANT|WARNING|CAUTION)\]"#
    guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
        preconditionFailure("githubAlertOpenRegex literal is invalid: \(pattern)")
    }
    return regex
}()

/// Converts GitHub Alert blockquotes (`> [!NOTE]` etc.) in rendered HTML into
/// `<div class="markdown-alert markdown-alert-*">` callouts with a styled title row.
/// Runs on cmark output, so `[!NOTE]` inside code blocks never matches (no `<blockquote><p>` shape).
func transformGitHubAlerts(in html: String) -> String {
    guard html.contains("[!") else { return html }

    let result = NSMutableString(string: html)
    let matches = githubAlertOpenRegex.matches(in: html, options: [], range: NSRange(location: 0, length: result.length))

    // Right-to-left so earlier match ranges stay valid; an outer alert's closing-tag
    // scan happens after its inner blockquotes were already rewritten, which keeps
    // the <blockquote> depth count balanced.
    for match in matches.reversed() {
        let blockquoteAttrs = result.substring(with: match.range(at: 1))
        let paragraphAttrs = result.substring(with: match.range(at: 2))
        let marker = result.substring(with: match.range(at: 3)).uppercased()
        guard let kind = githubAlertKinds[marker] else { continue }

        // The marker must be followed by a separator, not glued to text (`[!X]:`).
        // After `[!X]` cmark emits `<br />` (hardbreaks), a space (nobreaks, where
        // a line end and a same-line space look alike), a newline, or `</p>`
        // when the quote is marker-only.
        var bodyStart = match.range.location + match.range.length
        var bodyOpensParagraph = true
        if let skipped = skipAlertMarkerTail(in: result, from: bodyStart) {
            bodyStart = skipped.nextIndex
            bodyOpensParagraph = skipped.opensParagraph
        } else {
            continue
        }

        guard let closeRange = matchingBlockquoteClose(in: result, from: bodyStart) else { continue }

        let body = result.substring(with: NSRange(location: bodyStart, length: closeRange.location - bodyStart))
        let icon =
            "<svg class=\"markdown-alert-icon\" viewBox=\"0 0 16 16\" aria-hidden=\"true\"><path d=\"\(kind.iconPath)\"/></svg>"
        var replacement = "<div class=\"markdown-alert markdown-alert-\(kind.className)\"\(blockquoteAttrs)>\n"
        replacement += "<p class=\"markdown-alert-title\">\(icon)\(kind.title)</p>\n"
        if bodyOpensParagraph {
            replacement += "<p\(paragraphAttrs)>"
        }
        replacement += body
        replacement += "</div>"

        let fullRange = NSRange(location: match.range.location, length: closeRange.location + closeRange.length - match.range.location)
        result.replaceCharacters(in: fullRange, with: replacement)
    }

    return result as String
}

/// Skips the separator right after an alert marker. Returns nil when the marker is
/// glued to other text (`[!NOTE]:`), which GitHub does not treat as an alert.
private func skipAlertMarkerTail(in html: NSMutableString, from index: Int) -> (nextIndex: Int, opensParagraph: Bool)? {
    var cursor = index
    if hasPrefix("</p>", in: html, at: cursor) {
        cursor += 4
        while cursor < html.length, isASCIIWhitespace(html.character(at: cursor)) {
            cursor += 1
        }
        return (cursor, false)
    }
    if hasPrefix("<br />", in: html, at: cursor) {
        cursor += 6
    } else if hasPrefix("<br>", in: html, at: cursor) {
        cursor += 4
    } else if cursor < html.length, isASCIIWhitespace(html.character(at: cursor)) {
        cursor += 1
    } else {
        return nil
    }
    while cursor < html.length, isASCIIWhitespace(html.character(at: cursor)) {
        cursor += 1
    }
    return (cursor, true)
}

private func hasPrefix(_ prefix: String, in html: NSMutableString, at index: Int) -> Bool {
    let length = (prefix as NSString).length
    guard index + length <= html.length else { return false }
    return html.substring(with: NSRange(location: index, length: length)) == prefix
}

private func isASCIIWhitespace(_ char: unichar) -> Bool {
    return char == 0x20 || char == 0x0A || char == 0x09 || char == 0x0D
}

private func matchingBlockquoteClose(in html: NSMutableString, from index: Int) -> NSRange? {
    var depth = 1
    var cursor = index
    let closeTag = "</blockquote>"
    while cursor < html.length {
        let searchRange = NSRange(location: cursor, length: html.length - cursor)
        let close = html.range(of: closeTag, options: [], range: searchRange)
        guard close.location != NSNotFound else { return nil }
        // Only opens before this close can affect depth; bounding the search
        // avoids rescanning the whole document tail per iteration.
        let openSearchRange = NSRange(location: cursor, length: close.location - cursor)
        let open = html.range(of: "<blockquote", options: [], range: openSearchRange)
        if open.location != NSNotFound, open.location < close.location {
            depth += 1
            cursor = open.location + open.length
        } else {
            depth -= 1
            if depth == 0 { return close }
            cursor = close.location + close.length
        }
    }
    return nil
}
