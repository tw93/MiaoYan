import Foundation

/// The marks the Format commands put around words.
public enum InlineMark: CaseIterable, Equatable, Sendable {
    case bold, italic, underline, strikethrough, code

    var open: String {
        switch self {
        case .bold: return "**"
        case .italic: return "*"
        case .underline: return "<u>"
        case .strikethrough: return "~~"
        case .code: return "`"
        }
    }

    var close: String { self == .underline ? "</u>" : open }
}

/// Bold, italic, underline, strikethrough and inline code as switches: a
/// second press takes off what the first put on, and the words stay selected
/// so another mark can follow.
public enum InlineMarks {
    /// The one replacement that turns `mark` on or off, and the selection to
    /// leave. A selection whose words all carry the mark loses it, alone when
    /// it is part of a longer marked phrase; otherwise every line it touches
    /// gets the mark around its own words, past a list, quote or heading
    /// marker, since a mark does not reach across lines. A caret in a marked
    /// phrase takes that mark off, and anywhere else gets an empty pair.
    /// Nil when there is nothing to mark.
    public static func toggle(_ mark: InlineMark, in text: NSString, selection: NSRange) -> LineEdits.Edit? {
        guard selection.location >= 0, NSMaxRange(selection) <= text.length else { return nil }
        if selection.length == 0 { return toggleAtCaret(mark, in: text, caret: selection.location) }

        let lines = markedLines(in: text, selection: selection)
        guard let first = lines.first?.segments.first, let last = lines.last?.segments.last else { return nil }
        let isOn = lines.allSatisfy { line in line.segments.allSatisfy { line.carries(mark, $0, in: text) } }
        var changes = Changes()
        for line in lines {
            if isOn {
                line.remove(mark, in: text, &changes)
            } else {
                for segment in line.segments where !line.carries(mark, segment, in: text) {
                    line.add(mark, to: segment, in: text, &changes)
                }
            }
        }
        return changes.edit(of: text, from: first.location, to: NSMaxRange(last))
    }

    private static func toggleAtCaret(_ mark: InlineMark, in text: NSString, caret: Int) -> LineEdits.Edit? {
        let line = MarkedLine(SourceLines.range(around: caret, in: text), in: text)
        var changes = Changes()
        let around = line.spans.filter { $0.mark == mark && $0.full.location <= caret && caret <= NSMaxRange($0.full) }
        if let span = around.min(by: { $0.full.length < $1.full.length }) {
            changes.delete(span.open)
            changes.delete(span.close)
        } else if isInEmptyPair(of: mark, in: text, caret: caret) {
            changes.delete(NSRange(location: caret - mark.open.utf16.count, length: mark.open.utf16.count))
            changes.delete(NSRange(location: caret, length: mark.close.utf16.count))
        } else {
            changes.insert(mark.open + mark.close, at: caret)
            return LineEdits.Edit(
                range: NSRange(location: caret, length: 0), replacement: mark.open + mark.close,
                selection: NSRange(location: caret + mark.open.utf16.count, length: 0))
        }
        return changes.edit(of: text, from: caret, to: caret)
    }

    /// Whether the caret is between the marks a first press wrote. `***|***`
    /// is bold and italic, `**|**` bold alone.
    private static func isInEmptyPair(of mark: InlineMark, in text: NSString, caret: Int) -> Bool {
        if mark == .bold || mark == .italic {
            var before = 0
            while caret - before > 0, text.character(at: caret - before - 1) == 0x2A { before += 1 }
            var after = 0
            while caret + after < text.length, text.character(at: caret + after) == 0x2A { after += 1 }
            guard before == after, before <= 3 else { return false }
            return mark == .bold ? before >= 2 : before % 2 == 1
        }
        let open = mark.open.utf16.count
        let close = mark.close.utf16.count
        guard caret >= open, caret + close <= text.length else { return false }
        return text.substring(with: NSRange(location: caret - open, length: open)) == mark.open
            && text.substring(with: NSRange(location: caret, length: close)) == mark.close
    }

    /// The lines the selection touches that hold words to mark. Over several
    /// lines, code and lines of dashes or fences alone are left as they are.
    private static func markedLines(in text: NSString, selection: NSRange) -> [MarkedLine] {
        let first = SourceLines.range(around: selection.location, in: text)
        let last = SourceLines.range(around: NSMaxRange(selection), in: text)
        let several = first.location != last.location
        let code = several ? TableEditing.codeLineStarts(in: text, covering: NSUnionRange(first, last)) : []
        var result: [MarkedLine] = []
        var location = first.location
        while location <= last.location {
            let range = SourceLines.range(around: location, in: text)
            if !code.contains(range.location) {
                var line = MarkedLine(range, in: text)
                line.select(NSIntersectionRange(selection, range), in: text)
                if !line.segments.isEmpty { result.append(line) }
            }
            location = NSMaxRange(range) + 1
            if location < text.length, text.character(at: location - 1) == 0x0D, text.character(at: location) == 0x0A { location += 1 }
        }
        return result
    }
}

/// A marked phrase: the mark before it and the mark after it.
private struct MarkSpan {
    let mark: InlineMark
    let open: NSRange
    let close: NSRange
    var full: NSRange { NSUnionRange(open, close) }
    var content: NSRange { NSRange(location: NSMaxRange(open), length: close.location - NSMaxRange(open)) }
}

/// Deletions and insertions gathered over the text, made one replacement.
private struct Changes {
    private var deleted = IndexSet()
    private var inserted: [Int: String] = [:]

    mutating func delete(_ range: NSRange) { deleted.insert(integersIn: range.location..<NSMaxRange(range)) }
    mutating func insert(_ string: String, at offset: Int) { inserted[offset, default: ""] += string }

    /// `start` and `end` are the selected words in the old text: what goes in
    /// at either edge stays outside the new selection.
    func edit(of text: NSString, from start: Int, to end: Int) -> LineEdits.Edit? {
        let lows = [deleted.first, inserted.keys.min()].compactMap { $0 }
        let highs = [deleted.last.map { $0 + 1 }, inserted.keys.max()].compactMap { $0 }
        guard let low = lows.min(), let high = highs.max() else { return nil }
        let replacement = NSMutableString(string: text.substring(with: NSRange(location: low, length: high - low)))
        for offset in stride(from: high, through: low, by: -1) {
            if deleted.contains(offset) { replacement.deleteCharacters(in: NSRange(location: offset - low, length: 1)) }
            if let string = inserted[offset] { replacement.insert(string, at: offset - low) }
        }
        func moved(_ offset: Int, pastInsertion: Bool) -> Int {
            let added = inserted.filter { $0.key < offset || (pastInsertion && $0.key == offset) }.reduce(0) { $0 + $1.value.utf16.count }
            return offset + added - deleted.count(in: 0..<offset)
        }
        let newStart = moved(start, pastInsertion: start < end)
        let newEnd = moved(end, pastInsertion: false)
        return LineEdits.Edit(
            range: NSRange(location: low, length: high - low), replacement: replacement as String,
            selection: NSRange(location: newStart, length: max(0, newEnd - newStart)))
    }
}

/// One line, the marked phrases in it, and the selected words.
private struct MarkedLine {
    let words: NSRange
    let spans: [MarkSpan]
    /// The selected words: one run, or one per cell in a table row.
    private(set) var segments: [NSRange] = []

    init(_ line: NSRange, in text: NSString) {
        let parts = LineEdits.Line(text.substring(with: line))
        let marker = (parts.indent + parts.quote + parts.marker).utf16.count
        words = NSRange(location: line.location + marker, length: line.length - marker)
        spans = MarkScanner.spans(in: text, range: words)
    }

    mutating func select(_ selection: NSRange, in text: NSString) {
        let onlyDrawing = CharacterSet(charactersIn: "|:-*_=~` \t")
        guard text.substring(with: words).unicodeScalars.contains(where: { !onlyDrawing.contains($0) }) else { return }
        var pieces = [NSIntersectionRange(selection, words)]
        if words.length > 0, text.character(at: words.location) == 0x7C {
            let pipes = (words.location..<NSMaxRange(words)).filter { text.character(at: $0) == 0x7C && text.character(at: max($0 - 1, 0)) != 0x5C }
            pieces = pieces[0].without(pipes.map { NSRange(location: $0, length: 1) })
        }
        segments = pieces.map { $0.trimmed(in: text) }.filter { holdsWords($0, in: text) }
    }

    private func isMarkUnit(_ offset: Int) -> Bool {
        spans.contains { NSLocationInRange(offset, $0.open) || NSLocationInRange(offset, $0.close) }
    }

    private func holdsWords(_ range: NSRange, in text: NSString) -> Bool {
        (range.location..<NSMaxRange(range)).contains { !text.isBlank(at: $0) && !isMarkUnit($0) }
    }

    /// Whether every word of `segment` is inside a phrase with `mark`.
    func carries(_ mark: InlineMark, _ segment: NSRange, in text: NSString) -> Bool {
        let marked = spans.filter { $0.mark == mark }
        guard !marked.isEmpty else { return false }
        return (segment.location..<NSMaxRange(segment)).allSatisfy { offset in
            text.isBlank(at: offset) || isMarkUnit(offset) || marked.contains { NSLocationInRange(offset, $0.content) }
        }
    }

    /// Takes `mark` off the selected words; the words around them in the same
    /// phrase keep it.
    func remove(_ mark: InlineMark, in text: NSString, _ changes: inout Changes) {
        for span in spans where span.mark == mark {
            let parts = segments.map { NSIntersectionRange($0, span.content) }.filter { $0.length > 0 }
            guard var core = parts.first else { continue }
            for part in parts.dropFirst() { core = NSUnionRange(core, part) }
            // A phrase with another mark is never cut in two.
            let inner = spans.filter { $0.mark != mark && span.content.covers($0.full) }
            core = core.grown { core in inner.first { NSIntersectionRange($0.full, core).length > 0 && !core.covers($0.full) }?.full }
            var before = NSRange(location: span.content.location, length: core.location - span.content.location).trimmed(in: text)
            var after = NSRange(location: NSMaxRange(core), length: NSMaxRange(span.content) - NSMaxRange(core)).trimmed(in: text)
            // `_` marks nothing inside a word, so such a phrase is not cut.
            if text.character(at: span.open.location) == 0x5F { (before.length, after.length) = (0, 0) }
            if before.length > 0 { changes.insert(text.substring(with: span.close), at: NSMaxRange(before)) } else { changes.delete(span.open) }
            if after.length > 0 { changes.insert(text.substring(with: span.open), at: after.location) } else { changes.delete(span.close) }
        }
    }

    /// Puts `mark` around `segment`. A phrase that already has it and touches
    /// the segment joins it, and one with another mark that the segment cuts
    /// into is marked on each side of the cut, so marks always nest.
    func add(_ mark: InlineMark, to segment: NSRange, in text: NSString, _ changes: inout Changes) {
        var whole = segment.grown { range in
            for span in spans where !range.covers(span.full) {
                if span.mark == mark {
                    if span.full.location <= NSMaxRange(range), range.location <= NSMaxRange(span.full) { return span.full }
                } else if NSIntersectionRange(span.full, range).length > 0 {
                    // Marks are plain characters inside inline code.
                    let cutsBoth = NSIntersectionRange(span.open, range).length > 0 && NSIntersectionRange(span.close, range).length > 0
                    if span.mark == .code || cutsBoth { return span.full }
                }
            }
            return nil
        }
        // Inline code shows other marks as characters, so it goes inside them.
        while mark == .code, let around = spans.first(where: { $0.mark != .code && $0.full == whole }) { whole = around.content }
        var cuts: [NSRange] = []
        for span in spans where NSIntersectionRange(span.full, whole).length > 0 {
            if span.mark == mark {
                changes.delete(span.open)
                changes.delete(span.close)
            } else if !whole.covers(span.full) {
                cuts += [span.open, span.close]
            }
        }
        for piece in whole.without(cuts).map({ $0.trimmed(in: text) }) where piece.length > 0 {
            var (open, close) = (mark.open, mark.close)
            if mark == .code {
                // A backtick in the words needs a longer run around them.
                let runs = text.substring(with: piece).split { $0 != "`" }.map(\.count).max() ?? 0
                let merged = spans.contains { $0.mark == .code && piece.covers($0.full) }
                if runs > 0, !merged { (open, close) = (String(repeating: "`", count: runs + 1), String(repeating: "`", count: runs + 1)) }
            }
            changes.insert(open, at: piece.location)
            changes.insert(close, at: NSMaxRange(piece))
        }
    }
}

/// Finds the marked phrases of one line as cmark-gfm pairs them, short of its
/// punctuation rule: `**(a)**b` does not render bold there, but it is what a
/// first press wrote, and a second has to take it off.
private enum MarkScanner {
    private struct Run {
        let unit: unichar
        let length: Int
        var range: NSRange
        let opens: Bool
        let closes: Bool
    }

    static func spans(in text: NSString, range: NSRange) -> [MarkSpan] {
        var spans: [MarkSpan] = []
        var runs: [Run] = []
        var underlines: [NSRange] = []
        let end = NSMaxRange(range)
        var index = range.location
        while index < end {
            let unit = text.character(at: index)
            var length = 1
            switch unit {
            case 0x5C:  // A backslash and the character it escapes.
                length = 2
            case 0x60:
                length = runLength(from: index, to: end, in: text)
                let open = NSRange(location: index, length: length)
                if let close = closingBackticks(after: open, to: end, in: text) {
                    spans.append(MarkSpan(mark: .code, open: open, close: close))
                    length = NSMaxRange(close) - index
                }
            case 0x2A, 0x5F, 0x7E:
                length = runLength(from: index, to: end, in: text)
                let next = index + length
                let opens = next < end && !text.isBlank(at: next)
                let closes = index > range.location && !text.isBlank(at: index - 1)
                let intoWord = unit == 0x5F && next < end && text.isWordUnit(at: next)
                let outOfWord = unit == 0x5F && index > range.location && text.isWordUnit(at: index - 1)
                runs.append(
                    Run(
                        unit: unit, length: length, range: NSRange(location: index, length: length),
                        opens: opens && !outOfWord, closes: closes && !intoWord))
            case 0x3C:
                if let tag = tag("<u>", at: index, to: end, in: text) {
                    underlines.append(tag)
                    length = tag.length
                } else if let tag = tag("</u>", at: index, to: end, in: text) {
                    if let open = underlines.popLast() { spans.append(MarkSpan(mark: .underline, open: open, close: tag)) }
                    length = tag.length
                }
            default:
                break
            }
            index += length
        }
        return spans + paired(runs)
    }

    /// CommonMark's pairing of `*` and `_` runs, with `~~` beside them.
    private static func paired(_ found: [Run]) -> [MarkSpan] {
        var runs = found
        var spans: [MarkSpan] = []
        for closer in runs.indices where runs[closer].closes {
            while runs[closer].range.length > 0, let opener = opener(for: closer, in: runs) {
                let tilde = runs[closer].unit == 0x7E
                let count = min(runs[opener].range.length, runs[closer].range.length) >= 2 ? 2 : 1
                let open = NSRange(location: NSMaxRange(runs[opener].range) - count, length: count)
                let close = NSRange(location: runs[closer].range.location, length: count)
                spans.append(MarkSpan(mark: tilde ? .strikethrough : count == 2 ? .bold : .italic, open: open, close: close))
                runs[opener].range.length -= count
                runs[closer].range = NSRange(location: close.location + count, length: runs[closer].range.length - count)
                for between in (opener + 1)..<closer { runs[between].range.length = 0 }
            }
        }
        return spans
    }

    private static func opener(for closer: Int, in runs: [Run]) -> Int? {
        let close = runs[closer]
        return runs[..<closer].indices.last { index in
            let open = runs[index]
            guard open.unit == close.unit, open.opens, open.range.length > 0 else { return false }
            if close.unit == 0x7E { return open.length == 2 && close.length == 2 }
            // The rule of three keeps `*a**b*` one phrase.
            let either = open.closes || close.opens
            return !(either && (open.length + close.length) % 3 == 0 && open.length % 3 != 0)
        }
    }

    private static func runLength(from index: Int, to end: Int, in text: NSString) -> Int {
        let unit = text.character(at: index)
        var length = 1
        while index + length < end, text.character(at: index + length) == unit { length += 1 }
        return length
    }

    private static func closingBackticks(after open: NSRange, to end: Int, in text: NSString) -> NSRange? {
        var index = NSMaxRange(open)
        while index < end {
            guard text.character(at: index) == 0x60 else {
                index += 1
                continue
            }
            let length = runLength(from: index, to: end, in: text)
            if length == open.length { return NSRange(location: index, length: length) }
            index += length
        }
        return nil
    }

    private static func tag(_ tag: String, at index: Int, to end: Int, in text: NSString) -> NSRange? {
        let range = NSRange(location: index, length: tag.utf16.count)
        guard NSMaxRange(range) <= end, text.substring(with: range).lowercased() == tag else { return nil }
        return range
    }
}

extension NSRange {
    fileprivate func covers(_ other: NSRange) -> Bool {
        location <= other.location && NSMaxRange(other) <= NSMaxRange(self)
    }

    fileprivate func trimmed(in text: NSString) -> NSRange {
        var start = location
        var end = NSMaxRange(self)
        while start < end, text.isBlank(at: start) { start += 1 }
        while end > start, text.isBlank(at: end - 1) { end -= 1 }
        return NSRange(location: start, length: end - start)
    }

    /// Takes in what `next` names until it names nothing more.
    fileprivate func grown(_ next: (NSRange) -> NSRange?) -> NSRange {
        var range = self
        while let more = next(range) { range = NSUnionRange(range, more) }
        return range
    }

    /// What is left on either side of `cuts`.
    fileprivate func without(_ cuts: [NSRange]) -> [NSRange] {
        var pieces: [NSRange] = []
        var start = location
        for cut in cuts.sorted(by: { $0.location < $1.location }) where NSIntersectionRange(cut, self).length > 0 {
            if cut.location > start { pieces.append(NSRange(location: start, length: cut.location - start)) }
            start = max(start, NSMaxRange(cut))
        }
        if start < NSMaxRange(self) { pieces.append(NSRange(location: start, length: NSMaxRange(self) - start)) }
        return pieces
    }
}

extension NSString {
    fileprivate func isBlank(at offset: Int) -> Bool {
        guard let scalar = Unicode.Scalar(character(at: offset)) else { return false }
        return CharacterSet.whitespacesAndNewlines.contains(scalar)
    }

    /// A letter or digit; half of a surrogate pair counts as one.
    fileprivate func isWordUnit(at offset: Int) -> Bool {
        guard let scalar = Unicode.Scalar(character(at: offset)) else { return true }
        return CharacterSet.alphanumerics.contains(scalar)
    }
}
