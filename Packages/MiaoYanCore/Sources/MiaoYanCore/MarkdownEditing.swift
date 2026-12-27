import Foundation

/// Source lines as cmark counts them: a line ends only at `\n`, `\r\n` or
/// `\r`. `NSString.lineRange` also breaks at U+2028, U+2029 and U+0085,
/// which text pasted from the web carries, so a line number the preview
/// reports (`data-sourcepos`) would land on the wrong line.
public enum SourceLines {
    /// The UTF-16 range of line `index` (0-based) without its line ending,
    /// or nil when the text has fewer lines.
    public static func range(ofLine index: Int, in text: NSString) -> NSRange? {
        var start = 0
        for _ in 0..<max(index, 0) {
            let next = end(from: start, in: text).next
            guard next < text.length else { return nil }
            start = next
        }
        return NSRange(location: start, length: end(from: start, in: text).end - start)
    }

    /// The 0-based line holding UTF-16 `offset`.
    public static func line(atOffset offset: Int, in text: NSString) -> Int {
        let limit = min(max(offset, 0), text.length)
        var line = 0
        var start = 0
        while true {
            let next = end(from: start, in: text).next
            if next > limit || next >= text.length { return line }
            start = next
            line += 1
        }
    }

    /// The range, without its line ending, of the line holding `offset`,
    /// read from that line alone. Return and paste ask this of the caret, and
    /// counting lines from the top made Return cost 16 ms in a note of 34,000
    /// lines.
    public static func range(around offset: Int, in text: NSString) -> NSRange {
        var start = min(max(offset, 0), text.length)
        // Between the two units of `\r\n` is the end of the line before.
        if start > 0, start < text.length, text.character(at: start) == 0x0A, text.character(at: start - 1) == 0x0D {
            start -= 1
        }
        while start > 0 {
            let unit = text.character(at: start - 1)
            if unit == 0x0A || unit == 0x0D { break }
            start -= 1
        }
        return NSRange(location: start, length: end(from: start, in: text).end - start)
    }

    /// Calls `body` with each line's index and range, without its line
    /// ending, until it returns false; one pass over the text.
    static func forEach(in text: NSString, _ body: (Int, NSRange) -> Bool) {
        var start = 0
        var index = 0
        while true {
            let (end, next) = end(from: start, in: text)
            guard body(index, NSRange(location: start, length: end - start)), next < text.length else { return }
            start = next
            index += 1
        }
    }

    fileprivate static func end(from start: Int, in text: NSString) -> (end: Int, next: Int) {
        var index = start
        while index < text.length {
            let unit = text.character(at: index)
            if unit == 0x0A { return (index, index + 1) }
            if unit == 0x0D {
                let crlf = index + 1 < text.length && text.character(at: index + 1) == 0x0A
                return (index, index + (crlf ? 2 : 1))
            }
            index += 1
        }
        return (text.length, text.length)
    }
}

/// The `[ ]` of a task item, found by the line the preview reports or by a
/// character index clicked/tapped directly in the Markdown source editor.
public enum TaskMarker {
    public struct ToggleEdit: Equatable, Sendable {
        /// The 1-UTF16-unit range inside `[ ]` (`" "`, `"x"`, or `"X"`).
        public let stateRange: NSRange
        /// The 3-UTF16-unit range of `[ ]` / `[x]` for bounding-rect hit-testing.
        public let boxRange: NSRange
        /// `"x"` when unchecked, `" "` when checked.
        public let replacement: String
    }

    /// Direct click/tap toggle on a task item's `[ ]` or `[x]` bracket in the
    /// Markdown source editor. Returns nil when `characterIndex` is outside the
    /// three-character bracket box or inside a fenced code block.
    public static func toggleEdit(at characterIndex: Int, in text: NSString) -> ToggleEdit? {
        guard characterIndex >= 0, characterIndex < text.length else { return nil }
        let line = SourceLines.range(around: characterIndex, in: text)
        guard let match = lineBoxRegex.firstMatch(in: text as String, range: line),
            match.range(at: 1).location != NSNotFound,
            match.range(at: 2).location != NSNotFound
        else { return nil }
        let boxRange = match.range(at: 1)
        let stateRange = match.range(at: 2)
        // Code is told by the scan the table commands use, so a fence of
        // tildes, one indented under a list item and a `$$` formula count.
        guard NSLocationInRange(characterIndex, boxRange),
            !TableEditing.codeLineStarts(in: text, covering: line).contains(line.location)
        else { return nil }
        let current = text.substring(with: stateRange)
        return ToggleEdit(
            stateRange: stateRange,
            boxRange: boxRange,
            replacement: current == " " ? "x" : " ")
    }

    /// The range of the space or x inside `[ ]` on the task item at
    /// `bodyLine` (1-based, counted after the frontmatter the preview drops).
    public static func range(in text: String, bodyLine: Int) -> NSRange? {
        let target = Frontmatter.lineCount(of: text) + bodyLine - 1
        guard target >= 0, let line = SourceLines.range(ofLine: target, in: text as NSString),
            let match = itemRegex.firstMatch(in: text, range: line),
            match.range(at: 1).location != NSNotFound
        else { return nil }
        return match.range(at: 1)
    }

    /// `text` with that task item ticked or cleared, or nil when the line
    /// holds no task item.
    public static func toggled(_ text: String, bodyLine: Int) -> String? {
        guard let range = range(in: text, bodyLine: bodyLine) else { return nil }
        let marker = (text as NSString).substring(with: range)
        return (text as NSString).replacingCharacters(in: range, with: marker == " " ? "x" : " ")
    }

    private static let itemRegex = try! NSRegularExpression(
        pattern: #"^[ \t>]*(?:[-*+]|\d+[.)])[ \t]+\[([ xX])\]"#, options: [.anchorsMatchLines])
    private static let lineBoxRegex = try! NSRegularExpression(
        pattern: #"^[ \t>]*(?:[-*+]|\d{1,9}[.)])[ \t]+(\[([ xX])\])"#,
        options: [.dotMatchesLineSeparators])
}

/// What Return does in a list or quote line: the next item's marker, or the
/// quote's `>`, is written for the writer, with the words after the caret
/// behind it; the numbered items under a new one count on from it; and
/// Return on an item or quote line left empty ends the list or quote. The
/// Mac editor and the iPhone and iPad editor both take their Return from
/// here.
public enum ListContinuation {
    public struct Edit: Equatable {
        /// The range of the old text to replace.
        public let range: NSRange
        public let replacement: String
        /// Where the caret goes afterwards, in the new text.
        public let caret: Int
    }

    /// The edit for Return with the caret at `caret`, or nil when a plain
    /// newline is right: the caret is in or before the marker, the line is
    /// neither an item nor a quote, or it sits inside a fenced code block,
    /// where `- name:` is code.
    public static func edit(in text: NSString, caret: Int) -> Edit? {
        guard caret >= 0, caret <= text.length else { return nil }
        let line = SourceLines.range(around: caret, in: text)
        // A caret between the two units of `\r\n` is past its line's end.
        guard caret <= NSMaxRange(line), let edit = lineEdit(in: text, line: line, caret: caret),
            // Last, since both read the note from the top: most lines are
            // neither items nor quotes.
            !isInFencedCode(lineStart: line.location, in: text), !isInOtherCode(lineStart: line.location, in: text)
        else { return nil }
        return countedOn(edit, in: text, line: line)
    }

    /// The rule on `line` alone; internal for the test that holds it to the
    /// line counting it replaced.
    static func lineEdit(in text: NSString, line: NSRange, caret: Int) -> Edit? {
        let prefix: String
        if ruleRegex.firstMatch(in: text as String, range: line) == nil,  // `* * *` and `- - -` are rules, not items.
            let match = itemRegex.firstMatch(in: text as String, range: line)
        {
            let indent = text.substring(with: match.range(at: 1))
            let bullet = text.substring(with: match.range(at: 2))
            let isTask = match.range(at: 3).location != NSNotFound
            guard !text.substring(with: match.range(at: 4)).trimmingCharacters(in: .whitespaces).isEmpty else {
                // An item with nothing in it: Return after its marker hands
                // the line back.
                guard caret > NSMaxRange(match.range(at: 2)) else { return nil }
                return Edit(range: line, replacement: "", caret: line.location)
            }
            guard caret >= match.range(at: 4).location else { return nil }
            prefix = indent + next(bullet) + " " + (isTask ? "[ ] " : "")
        } else if let match = quoteRegex.firstMatch(in: text as String, range: line) {
            guard caret >= match.range(at: 2).location else { return nil }
            guard !text.substring(with: match.range(at: 2)).trimmingCharacters(in: .whitespaces).isEmpty else {
                // An empty quote line ends the quote, however deep it was.
                return Edit(range: line, replacement: "", caret: line.location)
            }
            // `> > ` keeps its depth.
            prefix = text.substring(with: match.range(at: 1))
        } else {
            return nil
        }
        // Inside the words, the rest of them go to the new item or quote
        // line; the spaces that stood between stay out of it.
        var rest = caret
        while rest < NSMaxRange(line), text.character(at: rest) == 0x20 || text.character(at: rest) == 0x09 { rest += 1 }
        let insertion = lineBreak(in: text) + prefix
        return Edit(
            range: NSRange(location: caret, length: rest - caret), replacement: insertion,
            caret: caret + (insertion as NSString).length)
    }

    /// The most lines a new item looks down for numbers to move.
    private static let longestCount = 2000

    /// `edit` with the numbered items under the new one counted on: a new
    /// `2.` above the old `2.` and `3.` makes them `3.` and `4.`, and an
    /// empty item handed back counts them back, so the two Returns that
    /// leave a list leave its numbers as they were. Only the items of the
    /// same list that counted on from the caret's are moved (same indent and
    /// quote, same `.` or `)`, each one more than the item before, written
    /// without a leading zero), so a list of all `1.`, a number set by hand
    /// and `01.` stay; what is nested under an item and the empty lines
    /// between are passed over.
    /// Internal for the test that holds `edit` to the line counting.
    static func countedOn(_ edit: Edit, in text: NSString, line: NSRange) -> Edit {
        guard NSMaxRange(line) < text.length, let match = itemRegex.firstMatch(in: text as String, range: line) else { return edit }
        let indent = text.substring(with: match.range(at: 1))
        let bullet = text.substring(with: match.range(at: 2))
        guard let closer = bullet.last, closer == "." || closer == ")", let number = Int(bullet.dropLast()),
            bullet.dropLast() == String(number)
        else { return edit }
        let step = edit.replacement.isEmpty ? -1 : 1
        // An empty line of a quoted list is its `>` alone.
        let blank: Set<Character> = indent.contains(">") ? [" ", "\t", ">"] : [" ", "\t"]

        var expected = number + 1
        var moved: [(range: NSRange, number: Int)] = []
        var start = SourceLines.end(from: line.location, in: text).next
        var lines = 0
        while true {
            let (end, next) = SourceLines.end(from: start, in: text)
            let below = NSRange(location: start, length: end - start)
            lines += 1
            guard lines <= longestCount else { return edit }
            let source = text.substring(with: below)
            if let item = itemRegex.firstMatch(in: text as String, range: below), text.substring(with: item.range(at: 1)) == indent {
                let marker = text.substring(with: item.range(at: 2))
                guard marker.last == closer, marker.dropLast() == String(expected), expected < 999_999_999,
                    ruleRegex.firstMatch(in: text as String, range: below) == nil
                else { break }
                moved.append((NSRange(location: item.range(at: 2).location, length: item.range(at: 2).length - 1), expected + step))
                expected += 1
            } else if !source.allSatisfy(blank.contains) {
                // Deeper than the item: its own lines and the lists in it.
                let deeper = source.hasPrefix(indent) && [" ", "\t"].contains(source.dropFirst(indent.count).first)
                guard deeper else { break }
            }
            guard end < text.length else { break }
            start = next
        }
        guard let last = moved.last else { return edit }

        let from = NSMaxRange(edit.range)
        let tail = NSMutableString(string: text.substring(with: NSRange(location: from, length: NSMaxRange(last.range) - from)))
        for change in moved.reversed() {
            tail.replaceCharacters(in: NSRange(location: change.range.location - from, length: change.range.length), with: String(change.number))
        }
        return Edit(
            range: NSRange(location: edit.range.location, length: NSMaxRange(last.range) - edit.range.location),
            replacement: edit.replacement + (tail as String), caret: edit.caret)
    }

    /// The line ending Return writes: a note written with CRLF keeps one
    /// kind of line ending.
    public static func lineBreak(in text: NSString) -> String {
        text.range(of: "\r\n").location == NSNotFound ? "\n" : "\r\n"
    }

    /// Whether `offset` lies on a line inside a fenced code block. A block
    /// opens at a line starting with three backticks and closes at the next
    /// line of three backticks and nothing else but spaces; a fence never
    /// closed is no block, as the editors' highlighting draws it.
    public static func isInFencedCode(at offset: Int, in text: NSString) -> Bool {
        guard offset >= 0, offset <= text.length else { return false }
        return isInFencedCode(lineStart: SourceLines.range(around: offset, in: text).location, in: text)
    }

    /// Lines are told apart by where they start, so finding the caret's line
    /// costs no count from the top, and fences are read unit by unit rather
    /// than through a substring of every line.
    private static func isInFencedCode(lineStart target: Int, in text: NSString) -> Bool {
        // A quick out for the common note with no fence at all.
        guard text.range(of: "```").location != NSNotFound else { return false }
        var openedAt: Int?
        var inside = false
        SourceLines.forEach(in: text) { _, range in
            let start = range.location
            if let opened = openedAt {
                if isClosingFence(range, in: text) {
                    inside = opened < target && target <= start
                    openedAt = nil
                    return !inside && start < target
                }
                return true
            }
            if opensFence(range, in: text) { openedAt = start }
            return start < target
        }
        return inside
    }

    /// The blocks the scan above does not know: a fence of tildes, one
    /// indented under a list item or by up to three columns, and a `$$`
    /// formula, where Return inside a line wrote a marker into the code
    /// (found in review, 2026-12-28). Read by the scan the table keys use.
    private static func isInOtherCode(lineStart: Int, in text: NSString) -> Bool {
        TableEditing.codeBlockEnd(holding: lineStart, in: text) != nil
    }

    private static func opensFence(_ line: NSRange, in text: NSString) -> Bool {
        line.length >= 3 && (0..<3).allSatisfy { text.character(at: line.location + $0) == 0x60 }
    }

    /// Three backticks and nothing else but spaces and tabs.
    private static func isClosingFence(_ line: NSRange, in text: NSString) -> Bool {
        opensFence(line, in: text)
            && (line.location + 3..<NSMaxRange(line)).allSatisfy {
                let unit = text.character(at: $0)
                return unit == 0x20 || unit == 0x09
            }
    }

    /// `3.` becomes `4.`; a bullet stays as it is.
    private static func next(_ bullet: String) -> String {
        guard let closer = bullet.last, closer == "." || closer == ")", let number = Int(bullet.dropLast()) else {
            return bullet
        }
        return "\(number + 1)\(closer)"
    }

    // These run on one cmark line only, so `^` and `$` are its ends: with
    // `.anchorsMatchLines` they also matched at U+2028 and U+2029 inside it,
    // and `text<U+2028>- ` read as an empty item whose Return deleted the
    // whole line. `.` crosses those separators for the same reason.
    private static let itemRegex = try! NSRegularExpression(
        pattern: #"^([ \t]*(?:>[ \t]*)*)([-*+]|\d{1,9}[.)])[ \t]+(\[[ xX]\][ \t]+|\[[ xX]\]$)?(.*)$"#,
        options: [.dotMatchesLineSeparators])
    /// A quote line: one or more `>`, the last followed by a space or tab.
    private static let quoteRegex = try! NSRegularExpression(
        pattern: #"^([ \t]*(?:>[ \t]*)*>[ \t]+)(.*)$"#, options: [.dotMatchesLineSeparators])
    private static let ruleRegex = try! NSRegularExpression(
        pattern: #"^[ \t]*([-*_])(?:[ \t]*\1){2,}[ \t]*$"#)
}

/// Where a file or picture dropped on the editor goes, the same on the Mac
/// and the iPhone and iPad (maintainer 2026-11-26): after the line it was
/// let go on, never splitting it, and after the whole frontmatter, table,
/// quote, fenced code block or `$$` formula when it was let go inside one,
/// where a link would have become a row of the table or a line of the code.
public enum DropPlacement {
    /// Where the link goes and the line breaks to write around it.
    public struct Spot: Equatable, Sendable {
        /// The offset the link's line goes after.
        public let offset: Int
        /// One starts the link's own line. Two leave an empty line after a
        /// table or a quote: cmark-gfm takes any line right under a table
        /// for one more row, and one right under a quote for more of it.
        public let breaksBefore: Int
        /// One when the drop took an empty line that kept two blocks apart
        /// and the next line holds text, so the link does not run into it.
        public let breaksAfter: Int
    }

    /// The offset the dropped link's line goes after: the end, without its
    /// line ending, of the line holding `offset`, or of the table, quote,
    /// fenced code block, formula or frontmatter holding that line.
    public static func lineEnd(around offset: Int, in text: NSString) -> Int {
        block(around: offset, in: text).end
    }

    public static func spot(around offset: Int, in text: NSString) -> Spot {
        let line = SourceLines.range(around: min(max(offset, 0), text.length), in: text)
        if let frontmatter = Frontmatter.end(in: text), line.location <= frontmatter {
            // The text right under the closing `---` stays out of the link's paragraph.
            let below = SourceLines.range(ofLine: SourceLines.line(atOffset: frontmatter, in: text) + 1, in: text)
            return Spot(offset: frontmatter, breaksBefore: 2, breaksAfter: below.map { !isBlank($0, in: text) } ?? false ? 1 : 0)
        }
        // An empty line inside code is code, so the block is asked first.
        if let code = TableEditing.codeBlockEnd(holding: line.location, in: text) {
            return Spot(offset: code, breaksBefore: 1, breaksAfter: 0)
        }
        guard isBlank(line, in: text) else {
            let block = block(around: offset, in: text)
            return Spot(offset: block.end, breaksBefore: block.needsEmptyLine ? 2 : 1, breaksAfter: 0)
        }
        var belowRange: NSRange?
        var next = NSMaxRange(line)
        if next < text.length {
            next += text.character(at: next) == 0x0D && next + 1 < text.length && text.character(at: next + 1) == 0x0A ? 2 : 1
            belowRange = SourceLines.range(around: next, in: text)
        }
        // A line of spaces alone would indent the link into code, so the
        // link starts a line of its own after it.
        guard line.length == 0 else { return Spot(offset: NSMaxRange(line), breaksBefore: 1, breaksAfter: 0) }
        // An indented line below is more of a list item: the link stays
        // right above it, where the item takes it in, as an empty line
        // around it would end the list.
        if let belowRange, belowRange.length > 0, [0x20, 0x09].contains(text.character(at: belowRange.location)), !isBlank(belowRange, in: text) {
            return Spot(offset: line.location, breaksBefore: 0, breaksAfter: 0)
        }
        // An empty line takes the link as it is, and keeps the lines above
        // and below it apart as it did while it was empty.
        let above = line.location > 0 && !isBlank(SourceLines.range(around: line.location - 1, in: text), in: text)
        let below = belowRange.map { !isBlank($0, in: text) } ?? false
        return Spot(offset: line.location, breaksBefore: above ? 1 : 0, breaksAfter: below ? 1 : 0)
    }

    private static func block(around offset: Int, in text: NSString) -> (end: Int, needsEmptyLine: Bool) {
        let line = SourceLines.range(around: min(max(offset, 0), text.length), in: text)
        // A line that is no `key: value` in it would show the whole block as body text.
        if let frontmatter = Frontmatter.end(in: text), line.location <= frontmatter { return (frontmatter, true) }
        if let code = TableEditing.codeBlockEnd(holding: line.location, in: text) { return (code, false) }
        if let table = TableEditing.locate(in: text, selection: NSRange(location: line.location, length: 0)) {
            return (NSMaxRange(table.range), true)
        }
        guard inQuote(line, in: text) else { return (NSMaxRange(line), false) }
        var last = line
        SourceLines.forEach(in: text) { _, range in
            guard range.location > line.location else { return true }
            // A plain line right under a quote's paragraph is more of that
            // paragraph, with or without its `>`.
            guard isQuote(range, in: text) || (holdsParagraphText(last, in: text) && holdsParagraphText(range, in: text)) else { return false }
            last = range
            return true
        }
        return (NSMaxRange(last), true)
    }

    /// Whether `line` opens with `>`, or is a plain line that carries on the
    /// paragraph of a quote above it.
    private static func inQuote(_ line: NSRange, in text: NSString) -> Bool {
        var current = line
        while !isQuote(current, in: text) {
            guard holdsParagraphText(current, in: text), current.location > 0 else { return false }
            current = SourceLines.range(around: current.location - 1, in: text)
        }
        return current.location == line.location || holdsParagraphText(current, in: text)
    }

    /// Whether the line, past any `>`, starts as paragraph text does: not
    /// empty, and not on a character that opens a heading, list, code,
    /// table, formula or HTML, which would end the paragraph above it.
    private static func holdsParagraphText(_ line: NSRange, in text: NSString) -> Bool {
        var index = line.location
        while index < NSMaxRange(line), [0x20, 0x09, 0x3E].contains(text.character(at: index)) { index += 1 }
        guard index < NSMaxRange(line), let scalar = Unicode.Scalar(text.character(at: index)) else { return false }
        return !"#`~-*+<|$0123456789".unicodeScalars.contains(scalar)
    }

    private static func isBlank(_ line: NSRange, in text: NSString) -> Bool {
        (line.location..<NSMaxRange(line)).allSatisfy {
            let unit = text.character(at: $0)
            return unit == 0x20 || unit == 0x09
        }
    }

    /// `>` after at most three spaces, as CommonMark opens a quote.
    private static func isQuote(_ line: NSRange, in text: NSString) -> Bool {
        var index = line.location
        while index < NSMaxRange(line), index - line.location < 3, text.character(at: index) == 0x20 { index += 1 }
        return index < NSMaxRange(line) && text.character(at: index) == 0x3E
    }
}

/// Line commands both editors run, the Mac from its Format menu, the iPhone
/// and iPad from a hardware keyboard and the insert panel: each returns the
/// one replacement to make and the selection to leave.
public enum LineEdits {
    public struct Edit: Equatable {
        public let range: NSRange
        public let replacement: String
        public let selection: NSRange

        public init(range: NSRange, replacement: String, selection: NSRange) {
            self.range = range
            self.replacement = replacement
            self.selection = selection
        }
    }

    /// Two more spaces before every line the selection touches; an empty
    /// line stays empty. Under an ordered item CommonMark nests only at the
    /// item's content column (three spaces for `1. `, four for `10. `), so
    /// when the line above the selection is one, the lines move that far.
    public static func indent(in text: NSString, selection: NSRange) -> Edit? {
        var padding = 2
        if let parent = orderedParent(in: text, selection: selection), parent.firstIndent < parent.contentColumn {
            padding = parent.contentColumn - parent.firstIndent
        }
        let spaces = String(repeating: " ", count: padding)
        return rewrite(in: text, selection: selection) { $0.isEmpty ? $0 : spaces + $0 }
    }

    /// A leading tab, or up to two leading spaces, off every line the
    /// selection touches; lines that `indent` nested under an ordered item
    /// go back to that item's own indent.
    public static func outdent(in text: NSString, selection: NSRange) -> Edit? {
        var width = 2
        if let parent = orderedParent(in: text, selection: selection),
            parent.firstIndent > parent.indent, parent.firstIndent <= parent.contentColumn
        {
            width = parent.firstIndent - parent.indent
        }
        return rewrite(in: text, selection: selection) { line in
            if line.hasPrefix("\t") { return String(line.dropFirst()) }
            return String(line.dropFirst(line.prefix(width).prefix(while: { $0 == " " }).count))
        }
    }

    /// An ordered item's indent and content column, and the indent of the
    /// selection's first line below it, in columns with tabs every four.
    private struct OrderedParent {
        let indent: Int
        let contentColumn: Int
        let firstIndent: Int
    }

    /// The ordered item on the line just above the selection's first line.
    private static func orderedParent(in text: NSString, selection: NSRange) -> OrderedParent? {
        guard selection.location >= 0, NSMaxRange(selection) <= text.length else { return nil }
        var start = 0
        var end = 0
        var contentsEnd = 0
        text.getLineStart(&start, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: selection.location, length: 0))
        guard start > 0 else { return nil }
        let first = text.substring(with: NSRange(location: start, length: contentsEnd - start))
        var aboveStart = 0
        var aboveContentsEnd = 0
        text.getLineStart(&aboveStart, end: &end, contentsEnd: &aboveContentsEnd, for: NSRange(location: start - 1, length: 0))
        let above = text.substring(with: NSRange(location: aboveStart, length: aboveContentsEnd - aboveStart))
        guard let match = orderedRegex.firstMatch(in: above, range: NSRange(location: 0, length: (above as NSString).length))
        else { return nil }
        let ns = above as NSString
        let indent = columns(of: ns.substring(with: match.range(at: 1)))
        let afterMarker = indent + match.range(at: 2).length
        // One to four spaces after the marker set the content column; more
        // than four, or none before the line ends, count as one.
        let gap = columns(of: ns.substring(with: match.range(at: 3)), from: afterMarker) - afterMarker
        let contentColumn = afterMarker + (gap >= 1 && gap <= 4 && match.range(at: 4).length > 0 ? gap : 1)
        let leading = String(first.prefix(while: { $0 == " " || $0 == "\t" }))
        return OrderedParent(indent: indent, contentColumn: contentColumn, firstIndent: columns(of: leading))
    }

    /// The column after `whitespace` written from column `from`.
    private static func columns(of whitespace: String, from: Int = 0) -> Int {
        whitespace.reduce(from) { column, character in character == "\t" ? column + 4 - column % 4 : column + 1 }
    }

    /// Ticks or clears the task on each line the selection touches; a list
    /// item without a box gains an empty one, and plain text becomes a task.
    public static func toggleTask(in text: NSString, selection: NSRange) -> Edit? {
        rewrite(in: text, selection: selection) { line in
            guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { return line }
            let ns = line as NSString
            let whole = NSRange(location: 0, length: ns.length)
            if let match = taskRegex.firstMatch(in: line, range: whole) {
                let mark = match.range(at: 1)
                return ns.replacingCharacters(in: mark, with: ns.substring(with: mark) == " " ? "x" : " ")
            }
            if let match = itemRegex.firstMatch(in: line, range: whole) {
                return ns.replacingCharacters(in: NSRange(location: NSMaxRange(match.range), length: 0), with: "[ ] ")
            }
            // The indent and any `>` quote markers stay in front of the box.
            let indent = line.prefix(while: { $0 == " " || $0 == "\t" || $0 == ">" })
            return indent + "- [ ] " + line.dropFirst(indent.count)
        }
    }

    /// The todo button of the iPhone and iPad insert bar and the Mac's
    /// Format > Todo: when the first line with
    /// words is already a task, the boxes are ticked or cleared; otherwise the
    /// lines become tasks, as `toggle(.task)` makes them.
    public static func todo(in text: NSString, selection: NSRange) -> Edit? {
        guard selection.location >= 0, NSMaxRange(selection) <= text.length else { return nil }
        var start = 0
        var end = 0
        var contentsEnd = 0
        text.getLineStart(&start, end: &end, contentsEnd: &contentsEnd, for: selection)
        let first = text.substring(with: NSRange(location: start, length: contentsEnd - start))
            .components(separatedBy: "\n").map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }
            .first { !Line($0).words.trimmingCharacters(in: .whitespaces).isEmpty }
        if let first, Line(first).is(.task) { return toggleTask(in: text, selection: selection) }
        return toggle(.task, in: text, selection: selection)
    }

    /// Applies `change` to each line of the selection's lines. A caret keeps
    /// its distance from the end of its line; a selection becomes the lines.
    private static func rewrite(in text: NSString, selection: NSRange, _ change: (String) -> String) -> Edit? {
        guard selection.location >= 0, NSMaxRange(selection) <= text.length else { return nil }
        var start = 0
        var contentsEnd = 0
        var end = 0
        text.getLineStart(&start, end: &end, contentsEnd: &contentsEnd, for: selection)
        // The lines without the last one's ending, so that ending stays put.
        let block = NSRange(location: start, length: contentsEnd - start)
        let old = text.substring(with: block)
        let new = old.components(separatedBy: "\n").map { line -> String in
            line.hasSuffix("\r") ? change(String(line.dropLast())) + "\r" : change(line)
        }.joined(separator: "\n")
        guard new != old else { return nil }
        let newLength = (new as NSString).length
        if selection.length == 0 {
            let fromEnd = NSMaxRange(block) - selection.location
            let caret = block.location + max(0, newLength - fromEnd)
            return Edit(range: block, replacement: new, selection: NSRange(location: caret, length: 0))
        }
        return Edit(range: block, replacement: new, selection: NSRange(location: block.location, length: newLength))
    }

    // MARK: Line kinds

    /// What the iPhone and iPad insert panel turns lines into.
    public enum LineKind: Equatable, Sendable {
        case heading(Int), bullet, numbered, task, quote
    }

    /// Turns the lines the selection touches into `kind`, or back into plain
    /// text when the first one with words already is that kind, as Joplin's
    /// toolbar does: a heading of another level, or another kind of list
    /// item, keeps its words and takes the new marker. Lines without words
    /// are left alone unless no line has any, so an empty line takes the
    /// marker with the caret after it. `>` quote markers stay in front and do
    /// not count as the line's kind, except for `quote` itself.
    public static func toggle(_ kind: LineKind, in text: NSString, selection: NSRange) -> Edit? {
        guard selection.location >= 0, NSMaxRange(selection) <= text.length else { return nil }
        var start = 0
        var end = 0
        var contentsEnd = 0
        text.getLineStart(&start, end: &end, contentsEnd: &contentsEnd, for: selection)
        let lines = text.substring(with: NSRange(location: start, length: contentsEnd - start))
            .components(separatedBy: "\n").map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }
        let worded = lines.filter { !Line($0).words.trimmingCharacters(in: .whitespaces).isEmpty }
        let removing = worded.first.map { Line($0).is(kind) } ?? false
        let touchesEmpty = worded.isEmpty
        var number = 0
        return rewrite(in: text, selection: selection) { raw in
            let line = Line(raw)
            if !touchesEmpty, line.words.trimmingCharacters(in: .whitespaces).isEmpty { return raw }
            if removing { return line.indent + (kind == .quote ? line.dequoted : line.quote + line.words) }
            switch kind {
            case .quote:
                return line.indent + "> " + line.quote + line.marker + line.words
            case .heading(let level):
                return line.quote + String(repeating: "#", count: min(max(level, 1), 6)) + " " + line.words
            case .bullet:
                return line.indent + line.quote + "- " + line.words
            case .task:
                return line.indent + line.quote + "- [ ] " + line.words
            case .numbered:
                number += 1
                return line.indent + line.quote + "\(number). " + line.words
            }
        }
    }

    /// One line cut into its indent, `>` markers, block marker and words.
    struct Line {
        var indent = ""
        var quote = ""
        var marker = ""
        var words = ""
        var heading = 0
        var item: LineKind?

        init(_ line: String) {
            let ns = line as NSString
            guard let match = Self.shape.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else {
                words = line
                return
            }
            func part(_ index: Int) -> String {
                let range = match.range(at: index)
                return range.location == NSNotFound ? "" : ns.substring(with: range)
            }
            indent = part(1)
            quote = part(2)
            marker = part(3)
            words = part(4)
            let trimmed = marker.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("#") {
                heading = trimmed.count
            } else if trimmed.hasSuffix("]") {
                item = .task
            } else if let first = trimmed.first, first.isNumber {
                item = .numbered
            } else if !trimmed.isEmpty {
                item = .bullet
            }
        }

        /// The line without its first `>` marker.
        var dequoted: String {
            let ns = quote as NSString
            guard let match = Self.oneQuote.firstMatch(in: quote, range: NSRange(location: 0, length: ns.length)) else {
                return quote + marker + words
            }
            return ns.replacingCharacters(in: match.range, with: "") + marker + words
        }

        func `is`(_ kind: LineKind) -> Bool {
            switch kind {
            case .heading(let level): return heading == level
            case .quote: return !quote.isEmpty
            default: return item == kind
            }
        }

        private static let shape = try! NSRegularExpression(
            pattern: #"^([ \t]*)((?:>[ \t]?)*)(#{1,6}[ \t]+|(?:[-*+]|\d{1,9}[.)])[ \t]+\[[ xX]\][ \t]+|(?:[-*+]|\d{1,9}[.)])[ \t]+)?(.*)$"#,
            options: [.dotMatchesLineSeparators])
        private static let oneQuote = try! NSRegularExpression(pattern: #"^>[ \t]?"#)
    }

    private static let taskRegex = try! NSRegularExpression(pattern: #"^[ \t>]*(?:[-*+]|\d+[.)])[ \t]+\[([ xX])\]"#)
    private static let itemRegex = try! NSRegularExpression(pattern: #"^[ \t>]*(?:[-*+]|\d+[.)])[ \t]+"#)
    private static let orderedRegex = try! NSRegularExpression(pattern: #"^([ \t]*)(\d{1,9}[.)])([ \t]+|$)(.?)"#)
}

/// Blocks the iPhone and iPad insert panel puts on lines of their own: a code
/// block, a divider and a table. A block never joins the paragraph around it:
/// `---` right under a line of text makes that line a heading, and a line
/// right under a table becomes one of its rows, so a blank line goes between
/// the block and any words above or below it.
public enum BlockInsert {
    public typealias Edit = LineEdits.Edit

    /// A fenced code block with the caret on its empty middle line, or
    /// around the selected lines.
    public static func codeBlock(in text: NSString, selection: NSRange) -> Edit? {
        let lineBreak = ListContinuation.lineBreak(in: text)
        if selection.length > 0 {
            var start = 0
            var end = 0
            var contentsEnd = 0
            text.getLineStart(&start, end: &end, contentsEnd: &contentsEnd, for: selection)
            let body = text.substring(with: NSRange(location: start, length: contentsEnd - start))
            let block = "```" + lineBreak + body + lineBreak + "```"
            return place(block, caret: NSRange(location: 3, length: 0), in: text, selection: selection, replacingLines: true)
        }
        let block = "```" + lineBreak + lineBreak + "```"
        return place(block, caret: NSRange(location: 3 + (lineBreak as NSString).length, length: 0), in: text, selection: selection)
    }

    /// `---` with the caret on the line after it.
    public static func divider(in text: NSString, selection: NSRange) -> Edit? {
        let lineBreak = ListContinuation.lineBreak(in: text)
        let block = "---" + lineBreak
        return place(block, caret: NSRange(location: (block as NSString).length, length: 0), in: text, selection: selection, endsWithLine: true)
    }

    /// `TableEditing.template(headers:)` with its first header selected.
    public static func table(headers: [String], in text: NSString, selection: NSRange) -> Edit? {
        let lineBreak = ListContinuation.lineBreak(in: text)
        let template = TableEditing.template(headers: headers)
        let block = template.text.replacingOccurrences(of: "\n", with: lineBreak)
        return place(block, caret: template.selection, in: text, selection: selection)
    }

    /// Puts `block` on the caret's line when that line is empty (or in place
    /// of the selected lines), otherwise on new lines after it, with a blank
    /// line between it and words above or below. `caret` is relative to the
    /// block. A block that `endsWithLine` already brings the line after it.
    private static func place(
        _ block: String, caret: NSRange, in text: NSString, selection: NSRange,
        replacingLines: Bool = false, endsWithLine: Bool = false
    ) -> Edit? {
        guard selection.location >= 0, NSMaxRange(selection) <= text.length else { return nil }
        let lineBreak = ListContinuation.lineBreak(in: text)
        var start = 0
        var end = 0
        var contentsEnd = 0
        text.getLineStart(&start, end: &end, contentsEnd: &contentsEnd, for: selection)
        let range: NSRange
        let before: String
        if replacingLines || !hasWords(text, from: start, to: contentsEnd) {
            range = NSRange(location: start, length: contentsEnd - start)
            before = start > 0 && hasWords(lineBefore: start, in: text) ? lineBreak : ""
        } else {
            range = NSRange(location: contentsEnd, length: 0)
            before = lineBreak + lineBreak
        }
        var after = ""
        if !endsWithLine, end < text.length {
            var nextStart = 0
            var nextEnd = 0
            var nextContentsEnd = 0
            text.getLineStart(&nextStart, end: &nextEnd, contentsEnd: &nextContentsEnd, for: NSRange(location: end, length: 0))
            if hasWords(text, from: nextStart, to: nextContentsEnd) { after = lineBreak }
        }
        let offset = range.location + (before as NSString).length
        return Edit(
            range: range, replacement: before + block + after,
            selection: NSRange(location: offset + caret.location, length: caret.length))
    }

    private static func hasWords(_ text: NSString, from start: Int, to end: Int) -> Bool {
        !text.substring(with: NSRange(location: start, length: end - start)).trimmingCharacters(in: .whitespaces).isEmpty
    }

    private static func hasWords(lineBefore start: Int, in text: NSString) -> Bool {
        var aboveStart = 0
        var aboveEnd = 0
        var aboveContentsEnd = 0
        text.getLineStart(&aboveStart, end: &aboveEnd, contentsEnd: &aboveContentsEnd, for: NSRange(location: start - 1, length: 0))
        return hasWords(text, from: aboveStart, to: aboveContentsEnd)
    }
}
