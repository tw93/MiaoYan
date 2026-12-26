import Foundation

/// What one saved version changed against the version before it, line by
/// line: how many lines it added and removed, for the version list, and
/// which of its own lines are new or rewritten, for the preview. Where a
/// run of new lines replaced old ones, as many as were replaced are
/// rewrites and the rest additions. Removed lines leave no mark in the
/// newer text: the older version shows them.
public struct VersionChanges: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case added, rewritten
    }

    public struct Mark: Equatable, Sendable {
        /// Zero-based line in the newer text.
        public let line: Int
        public let kind: Kind

        public init(line: Int, kind: Kind) {
            self.line = line
            self.kind = kind
        }
    }

    public let added: Int
    public let removed: Int
    public let marks: [Mark]

    /// Past this many lines on both sides together the diff is skipped:
    /// `CollectionDifference` grows with lines times changes, and a note
    /// that long is not read line by line in this panel anyway.
    public static let longestDiffed = 20000

    public static func between(older: String, newer: String) -> VersionChanges? {
        let old = lines(of: older)
        let new = lines(of: newer)
        guard old.count + new.count <= longestDiffed else { return nil }

        var removedLines = Set<Int>()
        var insertedLines = Set<Int>()
        for change in new.difference(from: old) {
            switch change {
            case .remove(let offset, _, _): removedLines.insert(offset)
            case .insert(let offset, _, _): insertedLines.insert(offset)
            }
        }

        // Walk both texts together; every stretch where the old side drops
        // lines or the new side gains them is one hunk.
        var marks: [Mark] = []
        var i = 0
        var j = 0
        while i < old.count || j < new.count {
            guard removedLines.contains(i) || insertedLines.contains(j) else {
                i += 1
                j += 1
                continue
            }
            var dropped = 0
            while removedLines.contains(i) {
                i += 1
                dropped += 1
            }
            var gained: [Int] = []
            while insertedLines.contains(j) {
                gained.append(j)
                j += 1
            }
            // As many new lines as the hunk dropped stand in for them; the
            // rest are new.
            marks += gained.enumerated().map { Mark(line: $1, kind: $0 < dropped ? .rewritten : .added) }
        }
        return VersionChanges(added: insertedLines.count, removed: removedLines.count, marks: marks)
    }

    /// Lines without their ending, so a file saved with CRLF compares equal
    /// to the same text with LF. "\r\n" is one Character in Swift, so it is
    /// a separator of its own: splitting on "\n" alone never sees it.
    public static func lines(of text: String) -> [Substring] {
        text.split(omittingEmptySubsequences: false) { $0 == "\n" || $0 == "\r\n" }
    }

    /// The UTF-16 range of each marked line in `text`, its line break
    /// included, for drawing.
    public static func ranges(of marks: [Mark], in text: String) -> [(range: NSRange, kind: Kind)] {
        guard !marks.isEmpty else { return [] }
        let ns = text as NSString
        // Only "\n" ends a line, as in `lines(of:)`: NSString's own line
        // ranges also break at a lone "\r" and U+2028, and the marks would
        // land on the wrong lines.
        var starts: [Int] = [0]
        for index in 0..<ns.length where ns.character(at: index) == 0x0A {
            starts.append(index + 1)
        }
        return marks.compactMap { mark in
            guard mark.line < starts.count else { return nil }
            let start = starts[mark.line]
            let end = mark.line + 1 < starts.count ? starts[mark.line + 1] : ns.length
            return (NSRange(location: start, length: max(0, end - start)), mark.kind)
        }
    }

    /// UTF-16 ranges inside `newer` where individual CJK characters or Latin words
    /// were inserted or changed on rewritten lines (ported from `markdown-diff.js`).
    public static func inlineChangedRanges(older: String, newer: String) -> [NSRange] {
        let old = lines(of: older)
        let new = lines(of: newer)
        guard old.count + new.count <= longestDiffed else { return [] }

        var removedLines = Set<Int>()
        var insertedLines = Set<Int>()
        for change in new.difference(from: old) {
            switch change {
            case .remove(let offset, _, _): removedLines.insert(offset)
            case .insert(let offset, _, _): insertedLines.insert(offset)
            }
        }

        let nsNew = newer as NSString
        var lineStarts: [Int] = [0]
        for idx in 0..<nsNew.length where nsNew.character(at: idx) == 0x0A {
            lineStarts.append(idx + 1)
        }

        var highlights: [NSRange] = []
        var i = 0
        var j = 0
        while i < old.count || j < new.count {
            guard removedLines.contains(i) || insertedLines.contains(j) else {
                i += 1
                j += 1
                continue
            }
            var dropped: [Int] = []
            while removedLines.contains(i) {
                dropped.append(i)
                i += 1
            }
            var gained: [Int] = []
            while insertedLines.contains(j) {
                gained.append(j)
                j += 1
            }
            let pairCount = min(dropped.count, gained.count)
            for k in 0..<pairCount {
                let newLineIdx = gained[k]
                guard newLineIdx < lineStarts.count else { continue }
                let oldLine = String(old[dropped[k]])
                let newLine = String(new[newLineIdx])
                let localRanges = inlineInsertedTokenRanges(oldLine: oldLine, newLine: newLine)
                let base = lineStarts[newLineIdx]
                for local in localRanges {
                    highlights.append(NSRange(location: base + local.location, length: local.length))
                }
            }
        }
        return highlights
    }

    private static let inlineTokenRegex = try? NSRegularExpression(
        pattern: #"[\u3040-\u30FF\u3400-\u4DBF\u4E00-\u9FFF\uAC00-\uD7AF]|[A-Za-z0-9_]+|\s+|."#)

    private struct Token {
        let text: String
        let range: NSRange
    }

    private static func tokenizeInline(_ line: String) -> [Token] {
        guard let regex = inlineTokenRegex else { return [] }
        let ns = line as NSString
        return regex.matches(in: line, range: NSRange(location: 0, length: ns.length)).map {
            Token(text: ns.substring(with: $0.range), range: $0.range)
        }
    }

    private static func inlineInsertedTokenRanges(oldLine: String, newLine: String) -> [NSRange] {
        let a = tokenizeInline(oldLine)
        let b = tokenizeInline(newLine)
        guard !b.isEmpty else { return [] }
        if a.isEmpty { return [NSRange(location: 0, length: (newLine as NSString).length)] }
        guard a.count * b.count <= 40_000 else { return [] }

        var start = 0
        var aEnd = a.count
        var bEnd = b.count
        while start < aEnd, start < bEnd, a[start].text == b[start].text { start += 1 }
        while aEnd > start, bEnd > start, a[aEnd - 1].text == b[bEnd - 1].text {
            aEnd -= 1
            bEnd -= 1
        }
        let n = aEnd - start
        let m = bEnd - start
        guard m > 0 else { return [] }

        let rowStride = m + 1
        var dp = [Int](repeating: 0, count: (n + 1) * rowStride)
        if n > 0 {
            for i in stride(from: n - 1, through: 0, by: -1) {
                for j in stride(from: m - 1, through: 0, by: -1) {
                    if a[start + i].text == b[start + j].text {
                        dp[i * rowStride + j] = dp[(i + 1) * rowStride + (j + 1)] + 1
                    } else {
                        dp[i * rowStride + j] = max(dp[(i + 1) * rowStride + j], dp[i * rowStride + (j + 1)])
                    }
                }
            }
        }

        var inserted: [NSRange] = []
        var x = 0
        var y = 0
        while x < n && y < m {
            if a[start + x].text == b[start + y].text {
                x += 1
                y += 1
            } else if dp[(x + 1) * rowStride + y] >= dp[x * rowStride + (y + 1)] {
                x += 1
            } else {
                inserted.append(b[start + y].range)
                y += 1
            }
        }
        while y < m {
            inserted.append(b[start + y].range)
            y += 1
        }

        // Coalesce adjacent ranges for cleaner drawing.
        var merged: [NSRange] = []
        for r in inserted {
            if let last = merged.last, NSMaxRange(last) == r.location {
                merged[merged.count - 1] = NSRange(location: last.location, length: last.length + r.length)
            } else {
                merged.append(r)
            }
        }
        return merged
    }
}
