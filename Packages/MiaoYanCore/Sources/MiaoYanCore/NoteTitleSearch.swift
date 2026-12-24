import Foundation

/// Finds notes by part of their title, for opening one from the keyboard.
/// Case and accents are ignored, as `[[` completion ignores them.
public final class NoteTitleSearch {
    private struct Title {
        let folded: String
        let length: Int
    }

    private let count: Int
    private let raw: [String]
    /// Folded at the first letter typed, so the keys after it only compare.
    private lazy var titles = raw.map { Title(folded: WikilinkEditing.fold($0), length: $0.count) }

    /// `titles` in the order to show them in before anything is typed, the
    /// most recent first; it also settles ties.
    public init(titles: [String]) {
        raw = titles
        count = titles.count
    }

    /// The places of the best matches in `titles`: the whole title, then its
    /// beginning, the beginning of a word in it, any part of it, every word
    /// typed somewhere in it, and at last its letters in order. Among equals
    /// the shorter title comes first.
    public func matches(for query: String, limit: Int) -> [Int] {
        let needle = WikilinkEditing.fold(query.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !needle.isEmpty else { return Array(0..<min(limit, count)) }
        let words = needle.split(whereSeparator: \.isWhitespace).map(String.init)
        let letters = words.joined()
        var found: [(tier: Int, index: Int)] = []
        for (index, title) in titles.enumerated() {
            guard let tier = Self.tier(needle, words: words, letters: letters, in: title.folded) else { continue }
            found.append((tier, index))
        }
        found.sort { lhs, rhs in
            if lhs.tier != rhs.tier { return lhs.tier < rhs.tier }
            let left = titles[lhs.index].length
            let right = titles[rhs.index].length
            return left != right ? left < right : lhs.index < rhs.index
        }
        return found.prefix(limit).map(\.index)
    }

    private static func tier(_ needle: String, words: [String], letters: String, in title: String) -> Int? {
        if title == needle { return 0 }
        if title.hasPrefix(needle) { return 1 }
        if let first = title.range(of: needle) {
            var place: Range<String.Index>? = first
            while let range = place {
                let before = title[title.index(before: range.lowerBound)]
                if !before.isLetter, !before.isNumber { return 2 }
                place = title.range(of: needle, range: title.index(after: range.lowerBound)..<title.endIndex)
            }
            return 3
        }
        if words.count > 1, words.allSatisfy(title.contains) { return 4 }
        return WikilinkEditing.isSubsequence(letters, of: title) ? 5 : nil
    }
}
