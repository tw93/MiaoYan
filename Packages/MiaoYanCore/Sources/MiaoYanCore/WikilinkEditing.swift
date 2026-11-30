import Foundation

/// Shared wikilink (`[[Title]]` / `[[Title|label]]`) query detection, candidate
/// ranking for live editor completion, and safe library-wide target refactoring
/// when a note is renamed. Skips fenced and inline code in every operation.
public enum WikilinkEditing {
    public struct ActiveQuery: Equatable, Sendable {
        /// UTF-16 offset of the opening `[[`.
        public let openLocation: Int
        /// Full range from `[[` through the caret (plus any paired closing `]}`/`]]` right after the caret).
        public let replaceRange: NSRange
        /// Text typed between `[[` and `caret`.
        public let query: String

        public init(openLocation: Int, replaceRange: NSRange, query: String) {
            self.openLocation = openLocation
            self.replaceRange = replaceRange
            self.query = query
        }
    }

    private static let maxQueryLength = 120
    private static let linkRegex = try! NSRegularExpression(pattern: #"(?<!\\)\[\[([^\[\]\r\n]+)\]\]"#)

    /// Returns the open `[[...` query at `caret`, or `nil` when `caret` is outside
    /// a wikilink target, after a `|` alias bar, or inside fenced/inline code.
    public static func activeQuery(in text: NSString, caret: Int) -> ActiveQuery? {
        guard caret >= 2, caret <= text.length else { return nil }
        let lineRange = SourceLines.range(around: caret, in: text)
        guard caret >= lineRange.location + 2 else { return nil }

        let scanFloor = max(lineRange.location, caret - maxQueryLength - 2)
        var cursor = caret - 1
        var foundOpen: Int?
        while cursor > scanFloor {
            let right = text.character(at: cursor)
            if right == 0x5D || right == 0x7C || right == 0x0A || right == 0x0D {
                // Hit `]`, `|`, or line break before `[[`.
                return nil
            }
            if right == 0x5B, text.character(at: cursor - 1) == 0x5B {
                let open = cursor - 1
                // Reject `\[[` and `[[[`.
                if open > lineRange.location {
                    let prev = text.character(at: open - 1)
                    if prev == 0x5C || prev == 0x5B { return nil }
                }
                foundOpen = open
                break
            }
            cursor -= 1
        }
        // Check exact boundary `scanFloor` as well when `cursor == scanFloor`.
        if foundOpen == nil, cursor == scanFloor, cursor > lineRange.location,
            text.character(at: cursor) == 0x5B, text.character(at: cursor - 1) == 0x5B
        {
            let open = cursor - 1
            if open > lineRange.location {
                let prev = text.character(at: open - 1)
                if prev == 0x5C || prev == 0x5B { return nil }
            }
            foundOpen = open
        }

        guard let open = foundOpen else { return nil }
        guard !isInsideInlineCode(in: text, lineRange: lineRange, offset: open),
            !isInsideFencedCode(in: text, beforeLineContaining: open)
        else { return nil }

        let queryRange = NSRange(location: open + 2, length: caret - (open + 2))
        let query = text.substring(with: queryRange)

        var trailingClose = 0
        if caret + 2 <= NSMaxRange(lineRange),
            text.character(at: caret) == 0x5D,
            text.character(at: caret + 1) == 0x5D
        {
            trailingClose = 2
        } else if caret + 1 <= NSMaxRange(lineRange),
            text.character(at: caret) == 0x5D
        {
            trailingClose = 1
        }
        let replaceRange = NSRange(location: open, length: (caret - open) + trailingClose)
        return ActiveQuery(openLocation: open, replaceRange: replaceRange, query: query)
    }

    /// Ranks note `titles` against `query`. When `query` is empty, preserves the
    /// caller's ordering (so recent notes surface first).
    public static func rankCandidates(
        titles: [String],
        query: String,
        excluding currentTitle: String? = nil,
        limit: Int = 8
    ) -> [String] {
        guard limit > 0 else { return [] }
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var seen = Set<String>()
        var unique: [String] = []
        unique.reserveCapacity(titles.count)
        for raw in titles {
            let title = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty, seen.insert(title).inserted else { continue }
            if let currentTitle, title == currentTitle, trimmedQuery.caseInsensitiveCompare(title) != .orderedSame {
                continue
            }
            unique.append(title)
        }

        if trimmedQuery.isEmpty {
            return Array(unique.prefix(limit))
        }

        let needle = fold(trimmedQuery)
        var scored: [ScoredTitle] = []
        for (index, title) in unique.enumerated() {
            let hay = fold(title)
            let tier: Int
            if hay == needle {
                tier = 0
            } else if hay.hasPrefix(needle) {
                tier = 1
            } else if hay.contains(needle) {
                tier = 2
            } else if isSubsequence(needle, of: hay) {
                tier = 3
            } else {
                continue
            }
            scored.append(ScoredTitle(tier: tier, length: title.count, order: index, title: title))
        }

        scored.sort { lhs, rhs in
            if lhs.tier != rhs.tier { return lhs.tier < rhs.tier }
            if lhs.length != rhs.length { return lhs.length < rhs.length }
            return lhs.order < rhs.order
        }
        return scored.prefix(limit).map(\.title)
    }

    private struct ScoredTitle {
        let tier: Int
        let length: Int
        let order: Int
        let title: String
    }

    private struct FenceMarker {
        let char: unichar
        let count: Int
        let isClosingCandidate: Bool
    }

    /// Replacement edit that inserts `[[title]]` and places the caret right after `]]`.
    public static func completionEdit(for title: String, query: ActiveQuery) -> LineEdits.Edit {
        let replacement = "[[\(title)]]"
        let newCaret = query.replaceRange.location + (replacement as NSString).length
        return LineEdits.Edit(
            range: query.replaceRange,
            replacement: replacement,
            selection: NSRange(location: newCaret, length: 0))
    }

    /// One link target to replace, in UTF-16 positions of the whole text.
    public struct RenameEdit: Equatable, Sendable {
        public let range: NSRange
        public let replacement: String
    }

    /// Rewrites `[[oldTitle]]` and `[[oldTitle|alias]]` outside fenced and inline
    /// code to `newTitle`, preserving line endings and aliases. Returns `nil` when
    /// no link in `markdown` pointed at `oldTitle`. `titleExists` answers for the
    /// library's other titles, so `[[C# Notes]]` stays a link to the note
    /// "C# Notes" when "C" is renamed.
    public static func rewriteRenamedTarget(
        in markdown: String,
        from oldTitle: String,
        to newTitle: String,
        titleExists: (String) -> Bool = { _ in false }
    ) -> String? {
        let edits = renamedTargetEdits(in: markdown, from: oldTitle, to: newTitle, titleExists: titleExists)
        guard !edits.isEmpty else { return nil }
        let mutable = NSMutableString(string: markdown)
        for edit in edits.reversed() {
            mutable.replaceCharacters(in: edit.range, with: edit.replacement)
        }
        return mutable as String
    }

    /// The edits `rewriteRenamedTarget` makes, in ascending order, so an open
    /// editor can apply them in place and keep its undo history. A U+FFFC
    /// attachment character in `markdown` is never part of a link, so the
    /// positions hold for an editor's text with its images loaded.
    public static func renamedTargetEdits(
        in markdown: String,
        from oldTitle: String,
        to newTitle: String,
        titleExists: (String) -> Bool = { _ in false }
    ) -> [RenameEdit] {
        let oldClean = oldTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let newClean = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !oldClean.isEmpty, !newClean.isEmpty, oldClean != newClean, markdown.contains("[[") else {
            return []
        }
        // The renamed note no longer has its old title on disk, but its old
        // links still mean it, so the whole old title wins over a cut at `#`.
        let oldKey = oldClean.lowercased()
        var edits: [RenameEdit] = []
        forEachLink(in: markdown) { innerRange, inner in
            let parts = inner.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            let target = resolveTarget(String(parts[0])) { $0.lowercased() == oldKey || titleExists($0) }
            // Case-insensitive like the lookup that opens a link (the Mac's
            // `Storage.getBy(title:)`): `[[foo]]` opens Foo, so renaming Foo
            // rewrites it too.
            guard target.title.lowercased() == oldKey else { return }
            let rewrittenTarget = newClean + target.heading
            let replacementInner = parts.count > 1 ? "\(rewrittenTarget)|\(parts[1])" : rewrittenTarget
            if replacementInner != inner {
                edits.append(RenameEdit(range: innerRange, replacement: replacementInner))
            }
        }
        return edits
    }

    /// The note titles `markdown` links to outside fenced and inline code,
    /// each resolved by `resolveTarget`, in their written case.
    public static func linkedTitles(in markdown: String, titleExists: (String) -> Bool = { _ in false }) -> Set<String> {
        guard markdown.contains("[[") else { return [] }
        var titles = Set<String>()
        forEachLink(in: markdown) { _, inner in
            let left = inner.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)[0]
            let title = resolveTarget(String(left), titleExists: titleExists).title
            if !title.isEmpty { titles.insert(title) }
        }
        return titles
    }

    /// The note a link's target (the part before `|`) names, and the
    /// `#Heading` after it. The whole target is a title when a note has it, as
    /// opening a link tries the whole title first; otherwise a `#` past the
    /// first character starts a heading.
    public static func resolveTarget(_ rawLeft: String, titleExists: (String) -> Bool) -> (title: String, heading: String) {
        let left = rawLeft.trimmingCharacters(in: .whitespaces)
        guard let hash = left.firstIndex(of: "#"), hash != left.startIndex, !titleExists(left) else {
            return (left, "")
        }
        return (String(left[..<hash]).trimmingCharacters(in: .whitespaces), String(left[hash...]))
    }

    // MARK: - Helpers

    /// Calls `body` with each `[[...]]` outside fenced and inline code: the
    /// range of its inner text in `markdown` (UTF-16) and that text.
    private static func forEachLink(in markdown: String, _ body: (NSRange, String) -> Void) {
        let ns = markdown as NSString
        var activeFence: (char: unichar, count: Int)?
        var cursor = 0
        while cursor < ns.length {
            let (lineEnd, nextLine) = lineBounds(from: cursor, in: ns)
            let lineRange = NSRange(location: cursor, length: lineEnd - cursor)

            if let fence = parseFenceMarker(in: ns, range: lineRange) {
                if let current = activeFence {
                    if fence.char == current.char, fence.count >= current.count, fence.isClosingCandidate {
                        activeFence = nil
                    }
                } else {
                    activeFence = (fence.char, fence.count)
                }
                cursor = nextLine
                continue
            }

            if activeFence == nil {
                let line = ns.substring(with: lineRange) as NSString
                if line.range(of: "[[").location != NSNotFound {
                    let masked = maskInlineCode(in: line)
                    for match in linkRegex.matches(in: masked, range: NSRange(location: 0, length: line.length)) {
                        let inner = match.range(at: 1)
                        body(NSRange(location: cursor + inner.location, length: inner.length), line.substring(with: inner))
                    }
                }
            }
            cursor = nextLine
        }
    }

    private static func maskInlineCode(in line: NSString) -> String {
        guard line.contains("`") else { return line as String }
        var units = [unichar](repeating: 0, count: line.length)
        line.getCharacters(&units, range: NSRange(location: 0, length: line.length))
        var i = 0
        while i < units.count {
            guard units[i] == 0x60, !isEscapedUnit(units, at: i) else {
                i += 1
                continue
            }
            var run = 1
            while i + run < units.count, units[i + run] == 0x60 { run += 1 }
            var close = i + run
            var found: Int?
            while close < units.count {
                if units[close] == 0x60 {
                    var cRun = 1
                    while close + cRun < units.count, units[close + cRun] == 0x60 { cRun += 1 }
                    if cRun == run {
                        found = close
                        break
                    }
                    close += cRun
                } else {
                    close += 1
                }
            }
            guard let end = found else {
                i += run
                continue
            }
            for k in i..<(end + run) { units[k] = 0x20 }
            i = end + run
        }
        return String(utf16CodeUnits: units, count: units.count)
    }

    private static func isInsideInlineCode(in text: NSString, lineRange: NSRange, offset: Int) -> Bool {
        let line = text.substring(with: lineRange) as NSString
        var units = [unichar](repeating: 0, count: line.length)
        line.getCharacters(&units, range: NSRange(location: 0, length: line.length))
        let target = offset - lineRange.location
        var i = 0
        while i < units.count, i <= target {
            guard units[i] == 0x60, !isEscapedUnit(units, at: i) else {
                i += 1
                continue
            }
            var run = 1
            while i + run < units.count, units[i + run] == 0x60 { run += 1 }
            if target >= i && target < i + run { return true }
            var close = i + run
            var found: Int?
            while close < units.count {
                if units[close] == 0x60 {
                    var cRun = 1
                    while close + cRun < units.count, units[close + cRun] == 0x60 { cRun += 1 }
                    if cRun == run {
                        found = close
                        break
                    }
                    close += cRun
                } else {
                    close += 1
                }
            }
            if let end = found {
                if target >= i && target < end + run { return true }
                i = end + run
            } else {
                // Unclosed backtick before `[[` means the writer is typing inline code.
                return true
            }
        }
        return false
    }

    private static func isInsideFencedCode(in text: NSString, beforeLineContaining offset: Int) -> Bool {
        let prefixRange = NSRange(location: 0, length: min(offset, text.length))
        guard
            text.range(of: "```", options: [], range: prefixRange).location != NSNotFound
                || text.range(of: "~~~", options: [], range: prefixRange).location != NSNotFound
        else {
            return false
        }
        var activeFence: (char: unichar, count: Int)?
        var cursor = 0
        while cursor < text.length {
            let (lineEnd, nextLine) = lineBounds(from: cursor, in: text)
            if offset >= cursor && offset <= lineEnd {
                return activeFence != nil
            }
            let lineRange = NSRange(location: cursor, length: lineEnd - cursor)
            if let fence = parseFenceMarker(in: text, range: lineRange) {
                if let current = activeFence {
                    if fence.char == current.char, fence.count >= current.count, fence.isClosingCandidate {
                        activeFence = nil
                    }
                } else {
                    activeFence = (fence.char, fence.count)
                }
            }
            if nextLine <= cursor { break }
            cursor = nextLine
        }
        return activeFence != nil
    }

    private static func parseFenceMarker(in text: NSString, range: NSRange) -> FenceMarker? {
        var idx = range.location
        let end = NSMaxRange(range)
        var spaces = 0
        while idx < end, text.character(at: idx) == 0x20, spaces < 4 {
            idx += 1
            spaces += 1
        }
        guard spaces < 4, idx + 3 <= end else { return nil }
        let ch = text.character(at: idx)
        guard ch == 0x60 || ch == 0x7E else { return nil }
        var count = 0
        while idx < end, text.character(at: idx) == ch {
            count += 1
            idx += 1
        }
        guard count >= 3 else { return nil }
        var onlyTrailingSpaces = true
        while idx < end {
            let rest = text.character(at: idx)
            if ch == 0x60 && rest == 0x60 { return nil }
            if rest != 0x20 && rest != 0x09 { onlyTrailingSpaces = false }
            idx += 1
        }
        return FenceMarker(char: ch, count: count, isClosingCandidate: onlyTrailingSpaces)
    }

    private static func lineBounds(from start: Int, in text: NSString) -> (end: Int, next: Int) {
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

    private static func isEscapedUnit(_ units: [unichar], at index: Int) -> Bool {
        var slashes = 0
        var cursor = index
        while cursor > 0, units[cursor - 1] == 0x5C {
            slashes += 1
            cursor -= 1
        }
        return slashes % 2 == 1
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }

    private static func isSubsequence(_ needle: String, of hay: String) -> Bool {
        var iter = hay.makeIterator()
        for ch in needle {
            var matched = false
            while let next = iter.next() {
                if next == ch {
                    matched = true
                    break
                }
            }
            if !matched { return false }
        }
        return true
    }
}
