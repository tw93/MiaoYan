import Foundation

/// The headings of a note, for an outline beside its text. Read from the
/// Markdown rather than the rendered page, so the same list stands beside the
/// editor and the preview.
public enum NoteOutline {
    public struct Heading: Equatable, Sendable {
        /// 1 to 6.
        public let level: Int
        /// The words without `#` marks, emphasis, code ticks or link targets.
        public let title: String
        /// 0-based line of the full text.
        public let line: Int
        /// 1-based line after the frontmatter, as the preview numbers its blocks.
        public let bodyLine: Int
        /// UTF-16 offset of that line in the full text.
        public let lineStart: Int
        /// UTF-16 offset of the first word.
        public let offset: Int
    }

    /// Every `#` heading and every line of text underlined with `===` or
    /// `---`, outside frontmatter, fenced code and `$$` formulas. One pass
    /// that copies out only the lines that can matter.
    public static func headings(in markdown: String) -> [Heading] {
        guard markdown.contains("#") || markdown.contains("--") || markdown.contains("==") else { return [] }
        let text = markdown as NSString
        let frontmatter = Frontmatter.lineCount(of: markdown)
        var state = TableEditing.CodeState()
        var found: [Heading] = []
        /// The first line and the range of the paragraph running above, which
        /// an underline turns into a heading.
        var paragraph: (line: Int, range: NSRange)?
        /// Text right under a list item, a quote or a table row is more of it.
        var isContinuation = false

        func append(level: Int, raw: String, line: Int, lineStart: Int, offset: Int) {
            let title = displayTitle(raw)
            guard !title.isEmpty else { return }
            found.append(
                Heading(level: level, title: title, line: line, bodyLine: line + 1 - frontmatter, lineStart: lineStart, offset: offset))
        }

        SourceLines.forEach(in: text) { index, range in
            guard index >= frontmatter else { return true }
            var start = range.location
            var isIndented = false
            while start < NSMaxRange(range) {
                let unit = text.character(at: start)
                if unit == 0x09 { isIndented = true } else if unit != 0x20 { break }
                start += 1
            }
            guard start < NSMaxRange(range) else {
                paragraph = nil
                isContinuation = false
                return true
            }
            let first = text.character(at: start)
            let wasCode = state.isCode
            if state.mayChange(at: first) { state.take(text.substring(with: range)) }
            guard !wasCode, !state.isCode else {
                paragraph = nil
                return true
            }
            isIndented = isIndented || start - range.location >= 4

            if first == 0x23, !isIndented, let heading = NoteMetadataIndex.parseATXHeading(text.substring(with: range)) {
                append(level: heading.level, raw: heading.title, line: index, lineStart: range.location, offset: range.location + heading.offsetInLine)
                paragraph = nil
                isContinuation = false
                return true
            }
            if first == 0x3D || first == 0x2D, !isIndented, let above = paragraph,
                isUnderline(of: first, from: start, to: NSMaxRange(range), in: text)
            {
                let raw = text.substring(with: above.range).components(separatedBy: .newlines)
                    .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
                append(level: first == 0x3D ? 1 : 2, raw: raw, line: above.line, lineStart: above.range.location, offset: above.range.location)
                paragraph = nil
                return true
            }
            if paragraph != nil || isContinuation || isIndented {
                if opensBlock(first, from: start, to: NSMaxRange(range), in: text) {
                    paragraph = nil
                    isContinuation = true
                } else if let above = paragraph {
                    paragraph?.range.length = NSMaxRange(range) - above.range.location
                }
                return true
            }
            if opensBlock(first, from: start, to: NSMaxRange(range), in: text) {
                isContinuation = true
            } else {
                paragraph = (index, NSRange(location: start, length: NSMaxRange(range) - start))
            }
            return true
        }
        return found
    }

    /// The heading whose section holds a UTF-16 offset of the full text: the
    /// last one that starts at or above it, or nil above the first.
    public static func section(atOffset offset: Int, in headings: [Heading]) -> Int? {
        section(in: headings) { $0.lineStart <= offset }
    }

    /// The same for a line of the preview.
    public static func section(atBodyLine line: Int, in headings: [Heading]) -> Int? {
        section(in: headings) { $0.bodyLine <= line }
    }

    private static func section(in headings: [Heading], isAbove: (Heading) -> Bool) -> Int? {
        var low = 0
        var high = headings.count
        while low < high {
            let middle = (low + high) / 2
            if isAbove(headings[middle]) { low = middle + 1 } else { high = middle }
        }
        return low == 0 ? nil : low - 1
    }

    private static func isUnderline(of mark: unichar, from start: Int, to end: Int, in text: NSString) -> Bool {
        var at = start
        while at < end, text.character(at: at) == mark { at += 1 }
        while at < end {
            guard text.character(at: at) == 0x20 || text.character(at: at) == 0x09 else { return false }
            at += 1
        }
        return true
    }

    /// Whether the line opens something a dash under it does not turn into a
    /// heading: a list item, a quote, a table row or an HTML block.
    private static func opensBlock(_ first: unichar, from start: Int, to end: Int, in text: NSString) -> Bool {
        func isBlank(_ at: Int) -> Bool { at >= end || text.character(at: at) == 0x20 || text.character(at: at) == 0x09 }
        switch first {
        case 0x3E, 0x7C, 0x3C: return true
        case 0x2D, 0x2A, 0x2B: return isBlank(start + 1)
        case 0x30...0x39:
            var at = start
            while at < end, (0x30...0x39).contains(text.character(at: at)) { at += 1 }
            return at < end && (text.character(at: at) == 0x2E || text.character(at: at) == 0x29) && isBlank(at + 1)
        default: return false
        }
    }

    // MARK: - Words

    private static let codeSpan = try? NSRegularExpression(pattern: #"(`+)(.+?)\1"#)
    private static let replacements: [(NSRegularExpression, String)] = [
        (#"!\[([^\]]*)\]\([^)]*\)"#, "$1"),
        (#"\[\[(?:[^\]|]*\|)?([^\]]*)\]\]"#, "$1"),
        (#"\[\^[^\]\s]+\]"#, ""),
        (#"\[([^\]]*)\]\([^)]*\)"#, "$1"),
        (#"</?[A-Za-z][^>]*>|<!--.*?-->"#, ""),
        (#"(?<!\\)(?:\*+|~~|==)"#, ""),
        // An underscore inside a word is part of its name.
        (#"(?<![\p{L}\p{N}\\_])_+(?=\S)|(?<=[^\s\\_])_+(?![\p{L}\p{N}_])"#, ""),
        (#"\\([!-/:-@\[-`{-~])"#, "$1"),
    ].compactMap { pattern, template in (try? NSRegularExpression(pattern: pattern)).map { ($0, template) } }

    /// A heading's words as the preview reads them. What a code span holds is
    /// kept as written, so `__init__` stays whole.
    static func displayTitle(_ raw: String) -> String {
        let text = raw as NSString
        var out = ""
        var at = 0
        func appendProse(to end: Int) {
            var piece = text.substring(with: NSRange(location: at, length: end - at))
            for (regex, template) in replacements {
                piece = regex.stringByReplacingMatches(
                    in: piece, range: NSRange(location: 0, length: (piece as NSString).length), withTemplate: template)
            }
            out += piece
        }
        codeSpan?.enumerateMatches(in: raw, range: NSRange(location: 0, length: text.length)) { match, _, _ in
            guard let match else { return }
            appendProse(to: match.range.location)
            out += text.substring(with: match.range(at: 2))
            at = NSMaxRange(match.range)
        }
        appendProse(to: text.length)
        return out.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
