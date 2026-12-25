import Foundation

/// The Markdown characters an editor draws in its quiet markup face: `*`, a
/// backtick, `#`, `[` and `]` anywhere, and `>`, `-` and `+` that open a line.
///
/// A character's face follows from itself and what stands before it on its
/// line, never from what comes after. Faces used to change once a pair closed,
/// so the last `*` of `**bold**` narrowed the first two and pulled the words
/// between them to the left (maintainer, 2026-12-25). Everything else that
/// marks (`_`, `~`, `=`, `(`, `)`, `$`, a list's number) keeps the text face
/// and takes only the markup colour.
public enum MarkupGlyphs {
    public static func ranges(in text: NSString, range: NSRange) -> [NSRange] {
        guard range.length > 0, NSMaxRange(range) <= text.length else { return [] }
        var units = [unichar](repeating: 0, count: range.length)
        text.getCharacters(&units, range: range)

        var found: [NSRange] = []
        func add(_ index: Int) {
            let location = range.location + index
            if let last = found.last, NSMaxRange(last) == location {
                found[found.count - 1].length += 1
            } else {
                found.append(NSRange(location: location, length: 1))
            }
        }

        // Only line openers before this one: spaces, and quotes' own `>`.
        var opens = range.location == 0 || isNewline(text.character(at: range.location - 1))
        var openingRun: unichar?
        for (index, unit) in units.enumerated() {
            if let run = openingRun {
                if unit == run {
                    add(index)
                    continue
                }
                openingRun = nil
            }
            switch unit {
            case 0x0A, 0x0D, 0x2028, 0x2029:
                opens = true
            case 0x20, 0x09, 0xA0, 0x3000:
                break
            case 0x3E where opens:
                add(index)
            case 0x2D where opens, 0x2B where opens:
                add(index)
                opens = false
                openingRun = unit
            case 0x2A, 0x60, 0x23, 0x5B, 0x5D:
                add(index)
                opens = false
            default:
                opens = false
            }
        }
        return found
    }

    private static func isNewline(_ unit: unichar) -> Bool {
        unit == 0x0A || unit == 0x0D || unit == 0x2028 || unit == 0x2029
    }
}
