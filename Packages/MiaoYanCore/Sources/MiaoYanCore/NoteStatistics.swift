import Foundation

/// Prose statistics the Mac info popover and the iPhone and iPad Note Info
/// sheet agree on: words (each CJK ideograph, kana or hangul syllable counts
/// as one, and each contiguous alphanumeric word counts as one, skipping
/// Markdown syntax marks), non-newline characters, paragraphs and reading time
/// at 300 words per minute, all measured after stripping YAML frontmatter.
public struct NoteStatistics: Equatable, Sendable {
    public let words: Int
    public let characters: Int
    public let paragraphs: Int
    public let readingMinutes: Int

    public init(words: Int, characters: Int, paragraphs: Int, readingMinutes: Int) {
        self.words = words
        self.characters = characters
        self.paragraphs = paragraphs
        self.readingMinutes = readingMinutes
    }

    public static func measure(_ markdown: String) -> NoteStatistics {
        let body = Frontmatter.body(of: markdown)
        let words = countWords(in: body)
        let characters = body.reduce(0) { $1.isNewline ? $0 : $0 + 1 }
        let paragraphs = countParagraphs(in: body)
        let readingMinutes = words == 0 ? 0 : max(1, (words + 299) / 300)
        return NoteStatistics(
            words: words, characters: characters, paragraphs: paragraphs, readingMinutes: readingMinutes)
    }

    /// Word count on a plain or already-stripped fragment, shared with `String.noteWordCount`.
    public static func wordCount(of text: String) -> Int {
        countWords(in: text[...])
    }

    public func formattedReadingTime(locale: Locale = .current) -> String {
        if #available(macOS 13.0, iOS 16.0, *) {
            var style = Duration.UnitsFormatStyle(allowedUnits: [.minutes], width: .abbreviated)
            style.locale = locale
            return Duration.seconds(readingMinutes * 60).formatted(style)
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        let formatter = DateComponentsFormatter()
        formatter.calendar = calendar
        formatter.allowedUnits = [.minute]
        formatter.unitsStyle = .short
        formatter.zeroFormattingBehavior = [.pad]
        return formatter.string(from: TimeInterval(readingMinutes * 60)) ?? "\(readingMinutes) min"
    }

    private static func countWords(in text: Substring) -> Int {
        var count = 0
        var inWord = false
        for scalar in text.unicodeScalars {
            if isCJKScalar(scalar) {
                count += 1
                inWord = false
            } else if CharacterSet.alphanumerics.contains(scalar)
                || (inWord && (scalar == "'" || scalar == "\u{2019}"))
            {
                if !inWord { count += 1 }
                inWord = true
            } else {
                inWord = false
            }
        }
        return count
    }

    private static func isCJKScalar(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3040...0x30FF,
            0x3400...0x4DBF,
            0x4E00...0x9FFF,
            0xAC00...0xD7AF,
            0xF900...0xFAFF,
            0x20000...0x2FA1F:
            return true
        default:
            return false
        }
    }

    private static func countParagraphs(in text: Substring) -> Int {
        var count = 0
        var inBlock = false
        for rawLine in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed == "```" {
                inBlock = false
            } else if !inBlock {
                count += 1
                inBlock = true
            }
        }
        return count
    }
}
