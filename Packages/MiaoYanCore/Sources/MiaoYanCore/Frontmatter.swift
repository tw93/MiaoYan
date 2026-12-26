import Foundation

/// Leading YAML frontmatter, the one rule every surface that shows a note's
/// body follows: the Mac preview and export, the iPhone reader, card
/// previews and search snippets.
public enum Frontmatter {
    /// The note body after a leading `---` block, or the whole text when it
    /// does not open with one, the block is never closed on its own line, or
    /// the block is not YAML. A slide deck opens with `---` too, and stripping
    /// its first slide as frontmatter lost that slide in PPT and the preview.
    public static func body(of markdown: String) -> Substring {
        guard markdown.hasPrefix("---\n") || markdown.hasPrefix("---\r\n") else {
            return Substring(markdown)
        }
        // "---\n" and "---\r\n" are both 4 Characters: \r\n is a single grapheme.
        let afterOpening = markdown.index(markdown.startIndex, offsetBy: 4)
        guard let closingRange = closingFenceRange(in: markdown, from: afterOpening) else {
            return Substring(markdown)
        }
        guard looksLikeYAML(markdown[afterOpening..<closingRange.lowerBound]) else {
            return Substring(markdown)
        }
        let afterClose = closingRange.upperBound
        if afterClose == markdown.endIndex {
            return markdown[markdown.endIndex..<markdown.endIndex]
        }
        let bodyStart = markdown.index(after: afterClose)
        return markdown[bodyStart..<markdown.endIndex]
    }

    /// How many lines the frontmatter takes, so a body line number the
    /// preview reports maps back to the full text.
    public static func lineCount(of markdown: String) -> Int {
        let body = body(of: markdown)
        guard body.startIndex > markdown.startIndex else { return 0 }
        let prefix = markdown[..<body.startIndex]
        let newlines = prefix.reduce(0) { $1 == "\n" || $1 == "\r\n" ? $0 + 1 : $0 }
        return body.startIndex == markdown.endIndex && !(prefix.last == "\n" || prefix.last == "\r\n")
            ? newlines + 1
            : newlines
    }

    /// The UTF-16 end of the closing `---` line, without its line ending, or
    /// nil when the text has no frontmatter.
    public static func end(in text: NSString) -> Int? {
        guard text.hasPrefix("---") else { return nil }
        let markdown = text as String
        let count = lineCount(of: markdown)
        return count > 0 ? SourceLines.range(ofLine: count - 1, in: text).map(NSMaxRange) : nil
    }

    /// True when the text opens with `---` and no later line closes it, as
    /// happens when a card reads only the first bytes of a long note.
    public static func opensUnclosedBlock(_ markdown: String) -> Bool {
        guard markdown.hasPrefix("---\n") || markdown.hasPrefix("---\r\n") else { return false }
        let afterOpening = markdown.index(markdown.startIndex, offsetBy: 4)
        return closingFenceRange(in: markdown, from: afterOpening) == nil
    }

    /// Finds the earliest `---` on its own line after `start`, handling LF,
    /// CRLF, and mixed-newline documents without skipping an earlier CRLF
    /// fence when a later LF line starts with `---`.
    private static func closingFenceRange(in markdown: String, from start: String.Index) -> Range<String.Index>? {
        var searchStart = start
        while searchStart < markdown.endIndex {
            let lf = markdown.range(of: "\n---", range: searchStart..<markdown.endIndex)
            let crlf = markdown.range(of: "\r\n---", range: searchStart..<markdown.endIndex)
            let candidate: Range<String.Index>?
            switch (lf, crlf) {
            case (let a?, let b?): candidate = a.lowerBound <= b.lowerBound ? a : b
            case (let a?, nil): candidate = a
            case (nil, let b?): candidate = b
            case (nil, nil): candidate = nil
            }
            guard let range = candidate else { return nil }
            let afterClose = range.upperBound
            if afterClose == markdown.endIndex {
                return range
            }
            let next = markdown[afterClose]
            if next == "\n" || next == "\r" || next == "\r\n" {
                return range
            }
            searchStart = afterClose
        }
        return nil
    }

    /// At least one `key: value` line, and every other non-blank line a
    /// continuation (indented or a `- ` list item) or a `#` comment. A
    /// Markdown heading alone never qualifies.
    static func looksLikeYAML(_ block: Substring) -> Bool {
        var keys = 0
        for line in block.split(whereSeparator: \.isNewline) {
            guard let first = line.first, !line.allSatisfy(\.isWhitespace) else { continue }
            if first == " " || first == "\t" || line == "-" || line.hasPrefix("- ") { continue }
            if first == "#" { continue }
            guard let colon = line.firstIndex(of: ":") else { return false }
            let after = line.index(after: colon)
            guard after == line.endIndex || line[after] == " " || line[after] == "\t" else { return false }
            keys += 1
        }
        return keys > 0
    }
}
