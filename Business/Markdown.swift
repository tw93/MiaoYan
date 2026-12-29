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
    let delimiters = mathDelimiters(for: markdown, scalars: scalars, codeMask: codeMask)
    var protected = ""
    protected.reserveCapacity(markdown.utf8.count)

    var index = 0
    while index < scalars.count {
        if literalEscapedDollars, isEscapedDollar(in: scalars, at: index, codeMask: codeMask) {
            protected.append(literalDollarHTML)
            index += 2
            continue
        }
        guard let (delimiter, end) = mathOpening(at: index, in: scalars, delimiters: delimiters, codeMask: codeMask) else {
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

private func mathDelimiters(for markdown: String, scalars: [Unicode.Scalar], codeMask: [Bool]) -> [MarkdownMathDelimiter] {
    let bracketsAreMath =
        !markdown.contains("$") || !(markdown.contains("\\(") || markdown.contains("\\["))
        || !containsDollarMath(scalars, codeMask: codeMask)
    return bracketsAreMath ? markdownMathDelimiters : markdownDollarDelimiters
}

/// The formula that opens at `index`: its delimiter and where the closing one starts.
private func mathOpening(
    at index: Int, in scalars: [Unicode.Scalar], delimiters: [MarkdownMathDelimiter], codeMask: [Bool]
) -> (delimiter: MarkdownMathDelimiter, end: Int)? {
    guard !codeMask[index],
        let delimiter = delimiters.first(where: {
            matches($0.left, in: scalars, at: index, codeMask: codeMask)
                && !isEscaped(in: scalars, at: index)
                && !isCurrencyDollar($0.left, in: scalars, at: index)
                && canOpenInlineDollar($0.left, in: scalars, at: index)
        }),
        let end = findMathEnd(delimiter.right, in: scalars, from: index + delimiter.left.count, codeMask: codeMask)
    else { return nil }
    return (delimiter, end)
}

/// The UTF-16 offsets of `markdown` inside code blocks, indented ones too,
/// and formulas, where `[[1,2],[3,4]]` is a matrix and not a link to a note.
func markdownCodeBlockAndMathOffsets(in markdown: String) -> IndexSet {
    let scalars = Array(markdown.unicodeScalars)
    var mask = Array(repeating: false, count: scalars.count)
    maskMarkdownCodeBlocks(in: scalars, markdown: markdown, mask: &mask)
    if markdown.contains("$") || markdown.contains("\\(") || markdown.contains("\\[") {
        let codeMask = markdownCodeMask(in: scalars, markdown: markdown)
        maskMath(in: markdown, scalars: scalars, codeMask: codeMask, mask: &mask)
    }

    return utf16Offsets(of: mask, in: scalars)
}

/// Prettier sees neither aliases nor TeX. Share the preview's code and
/// currency rules so a price in one cell never eats the next separator.
func markdownFormattingOffsets(in markdown: String) -> (code: IndexSet, math: IndexSet) {
    let scalars = Array(markdown.unicodeScalars)
    let mask = markdownCodeMask(in: scalars, markdown: markdown)
    let code = utf16Offsets(of: mask, in: scalars)
    guard markdown.contains("|"), markdown.contains("$") || markdown.contains("\\(") || markdown.contains("\\[") else {
        return (code, [])
    }
    var math = Array(repeating: false, count: scalars.count)
    maskMath(in: markdown, scalars: scalars, codeMask: mask, mask: &math)
    return (code, utf16Offsets(of: math, in: scalars))
}

private func maskMath(in markdown: String, scalars: [Unicode.Scalar], codeMask: [Bool], mask: inout [Bool]) {
    let delimiters = mathDelimiters(for: markdown, scalars: scalars, codeMask: codeMask)
    var index = 0
    while index < scalars.count {
        if let (delimiter, end) = mathOpening(at: index, in: scalars, delimiters: delimiters, codeMask: codeMask) {
            let next = end + delimiter.right.count
            for inside in index..<next { mask[inside] = true }
            index = next
        } else {
            index += 1
        }
    }
}

private func utf16Offsets(of mask: [Bool], in scalars: [Unicode.Scalar]) -> IndexSet {
    var offsets = IndexSet()
    var offset = 0
    var start: Int?
    for (index, scalar) in scalars.enumerated() {
        if mask[index] {
            start = start ?? offset
        } else if let from = start {
            offsets.insert(integersIn: from..<offset)
            start = nil
        }
        offset += UTF16.width(scalar)
    }
    if let start { offsets.insert(integersIn: start..<offset) }
    return offsets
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
    return HighlightMarks.isCurrencyDollar(at: index, end: scalars.count) { scalars[$0].value }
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
    newRes = RenderedBlocks.looseTaskItems(in: newRes)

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

/// `HighlightMarks`, which Finder Quick Look uses too.
func renderHighlightMarks(in html: String) -> String {
    HighlightMarks.render(in: html)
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

func renderEmptyTaskItems(in html: String) -> String {
    RenderedBlocks.emptyTaskItems(in: html)
}

func transformGitHubAlerts(in html: String) -> String {
    RenderedBlocks.gitHubAlerts(in: html)
}

/// AST-based slide detection and rendering for MiaoYan PPT, built on the same
/// `cmark-gfm` parser as the live preview so YAML frontmatter, GFM table rules
/// (`|---|`), Setext underlines, and `---` inside code blocks are never
/// mistaken for slide breaks, and every slide gets full MiaoYan syntax
/// (GitHub alerts, `==highlight==`, footnotes, CJK emphasis, math, and
/// uncorrupted code blocks).
enum MarkdownSlides {
    /// 1-based line numbers (relative to `body`, after frontmatter) of top-level
    /// `---` thematic breaks in the cmark-gfm AST.
    static func slideBreakLines(in body: String) -> [Int] {
        guard body.contains("---") else { return [] }
        cmark_gfm_core_extensions_ensure_registered()
        let options = CMARK_OPT_SOURCEPOS | CMARK_OPT_FOOTNOTES | CMARK_OPT_STRIKETHROUGH_DOUBLE_TILDE
        guard let parser = cmark_parser_new(options) else { return [] }
        defer { cmark_parser_free(parser) }

        for name in markdownExtensionNames {
            if let ext = cmark_find_syntax_extension(name) {
                cmark_parser_attach_syntax_extension(parser, ext)
            }
        }
        cmark_parser_feed(parser, body, body.utf8.count)
        guard let doc = cmark_parser_finish(parser) else { return [] }
        defer { cmark_node_free(doc) }

        let ns = body as NSString
        var breaks: [Int] = []
        var child = cmark_node_first_child(doc)
        while let node = child {
            if cmark_node_get_type(node) == CMARK_NODE_THEMATIC_BREAK {
                let startLine = Int(cmark_node_get_start_line(node))
                if startLine >= 1,
                    let range = SourceLines.range(ofLine: startLine - 1, in: ns)
                {
                    let trimmed = ns.substring(with: range).trimmingCharacters(in: .whitespaces)
                    if trimmed.hasPrefix("---"), trimmed.allSatisfy({ $0 == "-" || $0 == " " || $0 == "\t" }) {
                        breaks.append(startLine)
                    }
                }
            }
            child = cmark_node_next(node)
        }
        return breaks
    }

    /// True only when the note body (after YAML frontmatter) contains at least
    /// one top-level AST `---` slide separator.
    static func hasSlideSeparators(in markdown: String) -> Bool {
        !slideBreakLines(in: String(Frontmatter.body(of: markdown))).isEmpty
    }

    /// 0-based horizontal slide index holding UTF-16 `offset` in `markdown`.
    static func slideIndex(forUTF16Offset offset: Int, in markdown: String) -> Int {
        let ns = markdown as NSString
        let clamped = min(max(offset, 0), ns.length)
        let bufferLine = SourceLines.line(atOffset: clamped, in: ns)  // 0-based
        let frontmatterLines = Frontmatter.lineCount(of: markdown)
        let bodyLine = bufferLine - frontmatterLines + 1  // 1-based
        guard bodyLine >= 1 else { return 0 }
        let breaks = slideBreakLines(in: String(Frontmatter.body(of: markdown)))
        return breaks.filter { $0 < bodyLine }.count
    }

    struct DeckHTML {
        let slidesHTML: String
        let inlineOptionsComment: String?
    }

    private static let slideCommentRegex = try? NSRegularExpression(
        pattern: #"<!--\s*\.slide:\s*([\s\S]*?)\s*-->"#, options: [.caseInsensitive]
    )
    private static let safeDataAttrRegex = try? NSRegularExpression(
        pattern: #"\b(data-[a-z0-9-]+)\s*=\s*(?:"([^"]*)"|'([^']*)')"#, options: [.caseInsensitive]
    )

    /// Splits `markdown` at AST `---` breaks (and `--` vertical sub-breaks) and
    /// renders each slide through `renderMarkdownHTML` for 100% syntax parity.
    static func renderDeckHTML(
        markdown: String,
        useGithubLineBreak: Bool,
        documentLanguage: String?,
        postProcessSlideHTML: (String) -> String = { $0 }
    ) -> DeckHTML {
        let (bodyWithoutOptions, optionsComment) = extractLeadingOptionsComment(from: markdown)
        let horizontalChunks = splitHorizontalSlides(bodyWithoutOptions)
        var sections: [String] = []

        for chunk in horizontalChunks {
            let verticalChunks = splitVerticalSlides(chunk)
            if verticalChunks.count == 1 {
                sections.append(
                    renderSingleSection(
                        verticalChunks[0],
                        useGithubLineBreak: useGithubLineBreak,
                        documentLanguage: documentLanguage,
                        postProcessSlideHTML: postProcessSlideHTML
                    )
                )
            } else {
                let inner = verticalChunks.map {
                    renderSingleSection(
                        $0,
                        useGithubLineBreak: useGithubLineBreak,
                        documentLanguage: documentLanguage,
                        postProcessSlideHTML: postProcessSlideHTML
                    )
                }.joined(separator: "\n")
                sections.append("<section>\n\(inner)\n</section>")
            }
        }

        return DeckHTML(slidesHTML: sections.joined(separator: "\n"), inlineOptionsComment: optionsComment)
    }

    private static func extractLeadingOptionsComment(from markdown: String) -> (body: String, comment: String?) {
        let trimmed = markdown.drop(while: \.isWhitespace)
        // Looked for after the opening: in `<!-->` the two overlap.
        guard trimmed.hasPrefix("<!--"),
            let end = trimmed.range(of: "-->", range: trimmed.index(trimmed.startIndex, offsetBy: 4)..<trimmed.endIndex)
        else { return (markdown, nil) }
        let inner = trimmed[trimmed.index(trimmed.startIndex, offsetBy: 4)..<end.lowerBound]
        // Only treat as Reveal options comment if it holds `key: value` lines and is not `.slide:`.
        let innerTrimmed = inner.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !innerTrimmed.lowercased().hasPrefix(".slide:"), innerTrimmed.contains(":") else {
            return (markdown, nil)
        }
        let comment = String(trimmed[..<end.upperBound])
        let rest = String(trimmed[end.upperBound...]).trimmingCharacters(in: .newlines)
        return (rest, comment)
    }

    private static func splitHorizontalSlides(_ body: String) -> [String] {
        let breaks = Set(slideBreakLines(in: body))
        guard !breaks.isEmpty else { return [body] }
        let lines = body.components(separatedBy: "\n")
        var chunks: [String] = []
        var current: [String] = []
        for (idx, line) in lines.enumerated() {
            if breaks.contains(idx + 1) {
                chunks.append(current.joined(separator: "\n"))
                current.removeAll(keepingCapacity: true)
            } else {
                current.append(line)
            }
        }
        chunks.append(current.joined(separator: "\n"))
        return chunks
    }

    /// Splits a horizontal slide on standalone `--` vertical slide separators outside code blocks.
    private static func splitVerticalSlides(_ slide: String) -> [String] {
        let lines = slide.components(separatedBy: "\n")
        var chunks: [String] = []
        var current: [String] = []
        var inFence = false
        var fenceChar: Character = "`"
        var fenceCount = 0

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if !inFence {
                if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                    let ch = trimmed.first ?? "`"
                    let count = trimmed.prefix(while: { $0 == ch }).count
                    if count >= 3 {
                        inFence = true
                        fenceChar = ch
                        fenceCount = count
                    }
                } else if trimmed == "--" {
                    chunks.append(current.joined(separator: "\n"))
                    current.removeAll(keepingCapacity: true)
                    continue
                }
            } else if trimmed.first == fenceChar {
                let count = trimmed.prefix(while: { $0 == fenceChar }).count
                if count >= fenceCount, trimmed.dropFirst(count).trimmingCharacters(in: .whitespaces).isEmpty {
                    inFence = false
                }
            }
            current.append(line)
        }
        chunks.append(current.joined(separator: "\n"))
        return chunks
    }

    private static func renderSingleSection(
        _ rawSlide: String,
        useGithubLineBreak: Bool,
        documentLanguage: String?,
        postProcessSlideHTML: (String) -> String
    ) -> String {
        let (withoutAttrs, sectionAttrs) = extractSafeSlideAttributes(from: rawSlide)
        let (slideBody, notesText) = splitSpeakerNotes(from: withoutAttrs)

        let rendered =
            renderMarkdownHTML(
                markdown: slideBody,
                useGithubLineBreak: useGithubLineBreak,
                documentLanguage: documentLanguage
            ) ?? ""
        let processed = postProcessSlideHTML(rendered)
        let notesHTML: String
        if let notesText, !notesText.isEmpty {
            let renderedNotes =
                renderMarkdownHTML(
                    markdown: notesText,
                    useGithubLineBreak: useGithubLineBreak,
                    documentLanguage: documentLanguage
                ) ?? notesText
            notesHTML = "\n<aside class=\"notes\">\(renderedNotes)</aside>"
        } else {
            notesHTML = ""
        }
        return "<section\(sectionAttrs)>\(processed)\(notesHTML)</section>"
    }

    private static func extractSafeSlideAttributes(from slide: String) -> (body: String, attributes: String) {
        guard let commentRegex = slideCommentRegex, let attrRegex = safeDataAttrRegex else {
            return (slide, "")
        }
        let ns = slide as NSString
        let matches = commentRegex.matches(in: slide, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return (slide, "") }

        var attrs: [String] = []
        let mutable = NSMutableString(string: slide)
        for match in matches.reversed() {
            let attrBody = ns.substring(with: match.range(at: 1))
            let attrNS = attrBody as NSString
            for attrMatch in attrRegex.matches(in: attrBody, range: NSRange(location: 0, length: attrNS.length)) {
                let name = attrNS.substring(with: attrMatch.range(at: 1)).lowercased()
                let valueRange = attrMatch.range(at: 2).location != NSNotFound ? attrMatch.range(at: 2) : attrMatch.range(at: 3)
                guard valueRange.location != NSNotFound else { continue }
                let rawValue = attrNS.substring(with: valueRange)
                let lowerVal = rawValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if lowerVal.hasPrefix("javascript:") || lowerVal.hasPrefix("data:text/html") { continue }
                let escaped = rawValue.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;")
                attrs.append(" \(name)=\"\(escaped)\"")
            }
            mutable.replaceCharacters(in: match.range, with: "")
        }
        return (mutable as String, attrs.reversed().joined())
    }

    private static func splitSpeakerNotes(from slide: String) -> (body: String, notes: String?) {
        let lines = slide.components(separatedBy: "\n")
        var inFence = false
        var fenceChar: Character = "`"
        var fenceCount = 0
        for (index, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if !inFence {
                if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                    let ch = trimmed.first ?? "`"
                    let count = trimmed.prefix(while: { $0 == ch }).count
                    if count >= 3 {
                        inFence = true
                        fenceChar = ch
                        fenceCount = count
                    }
                    continue
                }
                if trimmed == "Note:" || trimmed.hasPrefix("Note: ") || trimmed.hasPrefix("Note:\t") {
                    let body = lines[..<index].joined(separator: "\n")
                    let firstNoteLine = String(trimmed.dropFirst("Note:".count)).trimmingCharacters(in: .whitespaces)
                    var noteLines: [String] = []
                    if !firstNoteLine.isEmpty { noteLines.append(firstNoteLine) }
                    if index + 1 < lines.count {
                        noteLines.append(contentsOf: lines[(index + 1)...])
                    }
                    return (body, noteLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))
                }
            } else if trimmed.first == fenceChar {
                let count = trimmed.prefix(while: { $0 == fenceChar }).count
                if count >= fenceCount, trimmed.dropFirst(count).trimmingCharacters(in: .whitespaces).isEmpty {
                    inFence = false
                }
            }
        }
        return (slide, nil)
    }
}
