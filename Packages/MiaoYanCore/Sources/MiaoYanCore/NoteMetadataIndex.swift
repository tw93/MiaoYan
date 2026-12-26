import Foundation

/// Parsed representation of a search bar query supporting `#tag`, `todo:`,
/// `"exact phrases"`, `-exclude`, `title:`, and `path:` filters alongside plain terms.
public struct NoteSearchQuery: Equatable, Sendable {
    public let tags: [String]
    public let requiresOpenTask: Bool
    public let textTerms: [String]
    public let excludedTerms: [String]
    public let titleTerms: [String]
    public let pathTerms: [String]

    public var hasStructuredFilters: Bool {
        !tags.isEmpty || requiresOpenTask || !excludedTerms.isEmpty || !titleTerms.isEmpty || !pathTerms.isEmpty
    }

    public var isEmpty: Bool {
        tags.isEmpty && !requiresOpenTask && textTerms.isEmpty && excludedTerms.isEmpty && titleTerms.isEmpty && pathTerms.isEmpty
    }

    public init(
        tags: [String] = [],
        requiresOpenTask: Bool = false,
        textTerms: [String] = [],
        excludedTerms: [String] = [],
        titleTerms: [String] = [],
        pathTerms: [String] = []
    ) {
        self.tags = tags
        self.requiresOpenTask = requiresOpenTask
        self.textTerms = textTerms
        self.excludedTerms = excludedTerms
        self.titleTerms = titleTerms
        self.pathTerms = pathTerms
    }

    /// Splits a raw query string into tokens while preserving `"quoted phrases"`
    /// and prefixed phrases like `-"old draft"`, `title:"Q1 Plan"`, `path:"Work"`.
    public static func tokenize(_ query: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var inQuotes = false
        for ch in query {
            if ch == "\"" {
                inQuotes.toggle()
                current.append(ch)
            } else if ch.isWhitespace, !inQuotes {
                if !current.isEmpty {
                    tokens.append(current)
                    current = ""
                }
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty {
            tokens.append(current)
        }
        return tokens
    }

    public static func parse(_ query: String) -> NoteSearchQuery {
        parse(terms: tokenize(query))
    }

    private static func unquote(_ value: String) -> String {
        var s = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.count >= 2, s.hasPrefix("\""), s.hasSuffix("\"") {
            s = String(s.dropFirst().dropLast())
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func parse(terms: [String]) -> NoteSearchQuery {
        var tags: [String] = []
        var seenTags = Set<String>()
        var requiresOpenTask = false
        var textTerms: [String] = []
        var excludedTerms: [String] = []
        var titleTerms: [String] = []
        var pathTerms: [String] = []

        func appendTag(_ candidate: String) {
            guard let clean = NoteMetadataIndex.normalizeTagToken(candidate) else { return }
            let lower = clean.lowercased()
            if seenTags.insert(lower).inserted {
                tags.append(lower)
            }
        }

        for raw in terms {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let lower = trimmed.lowercased()

            if lower == "todo:" {
                requiresOpenTask = true
            } else if lower.hasPrefix("todo:") {
                requiresOpenTask = true
                let remainder = unquote(String(lower.dropFirst(5)))
                if !remainder.isEmpty { textTerms.append(remainder) }
            } else if lower.hasPrefix("title:") {
                let value = unquote(String(lower.dropFirst(6)))
                if !value.isEmpty { titleTerms.append(value) }
            } else if lower.hasPrefix("path:") || lower.hasPrefix("folder:") {
                let dropCount = lower.hasPrefix("path:") ? 5 : 7
                let value = unquote(String(lower.dropFirst(dropCount)))
                if !value.isEmpty { pathTerms.append(value) }
            } else if trimmed.hasPrefix("-"), trimmed.count > 1, !trimmed.hasPrefix("--") {
                let value = unquote(String(lower.dropFirst()))
                if !value.isEmpty { excludedTerms.append(value) }
            } else if trimmed.hasPrefix("#"), trimmed.count > 1 {
                let value = String(trimmed.dropFirst())
                if NoteMetadataIndex.normalizeTagToken(value) != nil {
                    appendTag(value)
                } else {
                    textTerms.append(lower)
                }
            } else {
                let unquoted = unquote(lower)
                if !unquoted.isEmpty {
                    textTerms.append(unquoted)
                }
            }
        }

        return NoteSearchQuery(
            tags: tags,
            requiresOpenTask: requiresOpenTask,
            textTerms: textTerms,
            excludedTerms: excludedTerms,
            titleTerms: titleTerms,
            pathTerms: pathTerms
        )
    }
}

/// Pure-Foundation extraction of `#tags`, YAML frontmatter `tags`, open tasks
/// (`- [ ]`), and first-match positions for search jump and smart filtering.
public enum NoteMetadataIndex {
    struct OpenTask: Equatable, Sendable {
        /// 0-based line index in the full Markdown file.
        public let line: Int
        /// 1-based line index after YAML frontmatter (matching preview `data-l`).
        public let bodyLine: Int
        /// Range of the `[ ]` bracket box in the full Markdown file.
        public let boxRange: NSRange
        /// Trimmed task description after `[ ]`.
        public let text: String
    }

    private static let openTaskRegex = try? NSRegularExpression(
        pattern: #"^[ \t>]*(?:[-*+]|\d{1,9}[.)])[ \t]+(\[ \])(?:[ \t]+(.*)|$)"#,
        options: [.dotMatchesLineSeparators])

    private static let inlineCodeRegex = try? NSRegularExpression(pattern: #"`+[^`\r\n]+`+"#)
    private static let markdownLinkDestRegex = try? NSRegularExpression(pattern: #"\]\([^\)\r\n]*\)"#)
    private static let bareURLRegex = try? NSRegularExpression(pattern: #"https?://[^\s\)\]>]+"#, options: [.caseInsensitive])
    private static let fullWidthTagDelimiters = "\u{FF0C}。\u{FF1B}\u{FF1A}\u{FF01}\u{FF1F}、「」『』【】《》〈〉〔〕\u{FF08}\u{FF09}\u{201C}\u{201D}\u{2018}\u{2019}"
    private static let inlineTagRegex = try? NSRegularExpression(
        pattern: #"(?:^|(?<=[\s\(\[\{,;:\#(fullWidthTagDelimiters)]))#([\p{L}\p{M}\p{N}_-]+(?:/[\p{L}\p{M}\p{N}_-]+)*)"#)
    private static let sixLetterHexWords: Set<String> = [
        "accede", "beaded", "bedded", "decade", "deface", "efface", "facade",
    ]

    /// The end of the inline `#tag` that starts at `index`, nil when none does,
    /// for the Mac's Clean Typography, which leaves a tag as written.
    public static func inlineTagEnd(in characters: [Character], at index: Int) -> Int? {
        guard characters.indices.contains(index), characters[index] == "#" else { return nil }
        if index > 0 {
            let before = characters[index - 1]
            guard before.isWhitespace || "([{,;:".contains(before) || fullWidthTagDelimiters.contains(before) else { return nil }
        }
        func isTagCharacter(_ c: Character) -> Bool {
            c == "_" || c == "-"
                || c.unicodeScalars.allSatisfy {
                    switch $0.properties.generalCategory {
                    case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter, .nonspacingMark, .spacingMark,
                        .enclosingMark, .decimalNumber, .letterNumber, .otherNumber:
                        return true
                    default: return false
                    }
                }
        }
        var end = index + 1
        while end < characters.count {
            if isTagCharacter(characters[end]) {
                end += 1
            } else if characters[end] == "/", end > index + 1, end + 1 < characters.count, isTagCharacter(characters[end + 1]) {
                end += 1
            } else {
                break
            }
        }
        return end > index + 1 ? end : nil
    }

    /// Extracts deduplicated tags from YAML frontmatter (`tags:`) and inline
    /// `#tag` / `#parent/child` tokens outside fenced/inline code, headings,
    /// URLs, pure numbers, and CSS hex colours.
    static func extractTags(from markdown: String) -> [String] {
        guard !markdown.isEmpty else { return [] }
        var ordered: [String] = []
        var seen = Set<String>()

        func record(_ raw: String) {
            guard let clean = normalizeTagToken(raw) else { return }
            let key = clean.lowercased()
            if seen.insert(key).inserted {
                ordered.append(clean)
            }
        }

        for tag in extractFrontmatterTags(from: markdown) {
            record(tag)
        }

        let ns = markdown as NSString
        let fmLines = Frontmatter.lineCount(of: markdown)
        let codeStarts = TableEditing.codeLineStarts(in: ns, covering: NSRange(location: 0, length: ns.length))
        SourceLines.forEach(in: ns) { lineIndex, lineRange in
            if lineIndex < fmLines || codeStarts.contains(lineRange.location) || lineRange.length < 2 { return true }
            let rawLine = ns.substring(with: lineRange)
            let trimmedLead = rawLine.drop { $0 == " " || $0 == "\t" }
            if trimmedLead.hasPrefix("```") || trimmedLead.hasPrefix("~~~") { return true }
            guard rawLine.contains("#") else { return true }
            let masked = maskCodeAndLinks(in: rawLine)
            inlineTagRegex?.enumerateMatches(
                in: masked, options: [], range: NSRange(location: 0, length: (masked as NSString).length)
            ) { match, _, _ in
                guard let match, match.range(at: 1).location != NSNotFound else { return }
                let token = (masked as NSString).substring(with: match.range(at: 1))
                record(token)
            }
            return true
        }

        return ordered
    }

    /// True when `markdown` carries `queryTag` or a child tag under `queryTag/`.
    static func hasTag(_ queryTag: String, in markdown: String) -> Bool {
        guard let needle = normalizeTagToken(queryTag)?.lowercased(), mayHold(needle, in: markdown) else { return false }
        let prefix = needle + "/"
        for tag in extractTags(from: markdown) {
            let lower = tag.lowercased()
            if lower == needle || lower.hasPrefix(prefix) { return true }
        }
        return false
    }

    /// False only when `needle`, lowercased, is nowhere in the text, which
    /// spares most bodies the parse. Tags in scripts where a text search and
    /// `lowercased()` can disagree (Indic, Deseret) are always parsed.
    private static func mayHold(_ needle: String, in markdown: String) -> Bool {
        let comparable = needle.unicodeScalars.allSatisfy {
            switch $0.value {
            case 0x21...0x24F, 0x3041...0x3096, 0x30A1...0x30FA, 0x3400...0x9FFF, 0xAC00...0xD7A3: return true
            default: return false
            }
        }
        guard comparable else { return true }
        // The plain search matches composed and decomposed spellings; the
        // literal one a tag followed by a character that joins onto it.
        let text = markdown as NSString
        return text.range(of: needle, options: .caseInsensitive).location != NSNotFound
            || text.range(of: needle, options: [.caseInsensitive, .literal]).location != NSNotFound
    }

    /// Aggregates the most frequent tags across note bodies, preserving first
    /// casing and sorting by note frequency descending, then case-insensitively.
    public static func topTags(in bodies: [String], limit: Int = 12) -> [String] {
        topTags(ofNotes: bodies.map(extractTags), limit: limit)
    }

    /// One note's tags, for a caller that keeps them instead of its text.
    public static func tags(in markdown: String) -> [String] {
        extractTags(from: markdown)
    }

    /// The same ranking from tags already read, one list per note.
    public static func topTags(ofNotes notes: [[String]], limit: Int) -> [String] {
        guard limit > 0 else { return [] }
        var counts: [String: Int] = [:]
        var display: [String: String] = [:]
        for tags in notes {
            for tag in tags {
                let lower = tag.lowercased()
                counts[lower, default: 0] += 1
                if display[lower] == nil { display[lower] = tag }
            }
        }
        return counts.keys
            .sorted { lhs, rhs in
                let leftCount = counts[lhs] ?? 0
                let rightCount = counts[rhs] ?? 0
                if leftCount != rightCount { return leftCount > rightCount }
                return lhs < rhs
            }
            .prefix(limit)
            .compactMap { display[$0] }
    }

    /// Extracts all open (`- [ ]`) task items outside fenced code blocks.
    static func extractOpenTasks(from markdown: String) -> [OpenTask] {
        guard markdown.contains("[ ]"), let openTaskRegex else { return [] }
        let ns = markdown as NSString
        let fmLines = Frontmatter.lineCount(of: markdown)
        let codeStarts = TableEditing.codeLineStarts(in: ns, covering: NSRange(location: 0, length: ns.length))
        var tasks: [OpenTask] = []

        SourceLines.forEach(in: ns) { lineIndex, lineRange in
            if lineIndex < fmLines || codeStarts.contains(lineRange.location) || lineRange.length < 5 { return true }
            guard let match = openTaskRegex.firstMatch(in: markdown, options: [], range: lineRange),
                match.range(at: 1).location != NSNotFound
            else { return true }
            let boxRange = match.range(at: 1)
            let descRange = match.range(at: 2)
            let desc =
                descRange.location != NSNotFound
                ? ns.substring(with: descRange).trimmingCharacters(in: .whitespaces)
                : ""
            tasks.append(
                OpenTask(
                    line: lineIndex,
                    bodyLine: max(1, lineIndex + 1 - fmLines),
                    boxRange: boxRange,
                    text: desc))
            return true
        }
        return tasks
    }

    /// Fast check stopping at the first open `- [ ]` task outside fenced code.
    public static func hasOpenTask(in markdown: String) -> Bool {
        guard markdown.contains("[ ]"), let openTaskRegex else { return false }
        let ns = markdown as NSString
        let fmLines = Frontmatter.lineCount(of: markdown)
        let codeStarts = TableEditing.codeLineStarts(in: ns, covering: NSRange(location: 0, length: ns.length))
        var found = false

        SourceLines.forEach(in: ns) { lineIndex, lineRange in
            if lineIndex < fmLines || codeStarts.contains(lineRange.location) { return true }
            if lineRange.length >= 5,
                openTaskRegex.firstMatch(in: markdown, options: [], range: lineRange) != nil
            {
                found = true
                return false
            }
            return true
        }
        return found
    }

    /// Returns a readable snippet for the first open task (preferring one that
    /// matches `terms` when supplied).
    public static func firstOpenTaskSnippet(in markdown: String, matching terms: [String] = []) -> String? {
        let tasks = extractOpenTasks(from: markdown)
        guard !tasks.isEmpty else { return nil }
        let chosen: OpenTask
        if !terms.isEmpty,
            let matched = tasks.first(where: { task in
                let lower = task.text.lowercased()
                return terms.allSatisfy { lower.contains($0) }
            })
        {
            chosen = matched
        } else {
            chosen = tasks[0]
        }
        return chosen.text.isEmpty ? "- [ ]" : "- [ ] \(chosen.text)"
    }

    /// Finds the UTF-16 range of the first search match in `markdown` so the
    /// editor can scroll directly to it when opening a search hit.
    public static func firstMatchRange(for query: String, in markdown: String) -> NSRange? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !markdown.isEmpty else { return nil }
        let ns = markdown as NSString
        let parsed = NoteSearchQuery.parse(trimmed)

        if parsed.requiresOpenTask {
            let tasks = extractOpenTasks(from: markdown)
            if !parsed.textTerms.isEmpty,
                let matchedTask = tasks.first(where: { task in
                    let lower = task.text.lowercased()
                    return parsed.textTerms.contains { lower.contains($0) }
                })
            {
                let lineRange = SourceLines.range(ofLine: matchedTask.line, in: ns) ?? matchedTask.boxRange
                for term in parsed.textTerms {
                    let hit = ns.range(of: term, options: [.caseInsensitive, .diacriticInsensitive], range: lineRange)
                    if hit.location != NSNotFound { return hit }
                }
                return matchedTask.boxRange
            }
            if let firstTask = tasks.first {
                return firstTask.boxRange
            }
        }

        let fmEnd = bodyStartOffset(in: markdown)
        let bodySearchRange = NSRange(location: fmEnd, length: max(0, ns.length - fmEnd))

        if !parsed.textTerms.isEmpty {
            let fullPhrase = parsed.textTerms.joined(separator: " ")
            for candidate in [fullPhrase] + parsed.textTerms where !candidate.isEmpty {
                let inBody = ns.range(of: candidate, options: [.caseInsensitive], range: bodySearchRange)
                if inBody.location != NSNotFound { return inBody }
                let anywhere = ns.range(of: candidate, options: [.caseInsensitive])
                if anywhere.location != NSNotFound { return anywhere }
            }
        }

        if let firstTag = parsed.tags.first {
            let hashNeedle = "#\(firstTag)"
            let inBody = ns.range(of: hashNeedle, options: [.caseInsensitive], range: bodySearchRange)
            if inBody.location != NSNotFound { return inBody }
            let anywhere = ns.range(of: firstTag, options: [.caseInsensitive])
            if anywhere.location != NSNotFound { return anywhere }
        }

        return nil
    }

    /// 1-based body line (after YAML frontmatter) of the first match, matching
    /// the rendered preview's `data-l` / `data-sourcepos` numbering.
    public static func firstMatchBodyLine(for query: String, in markdown: String) -> Int? {
        guard let range = firstMatchRange(for: query, in: markdown) else { return nil }
        let fullLine = SourceLines.line(atOffset: range.location, in: markdown as NSString)
        let fmLines = Frontmatter.lineCount(of: markdown)
        return max(1, fullLine + 1 - fmLines)
    }

    /// Character range of a Markdown ATX heading (`# ...` through `###### ...`)
    /// matching `heading` outside YAML frontmatter and fenced code blocks, so
    /// `[[Note#Section]]` lands on the heading line rather than an earlier prose
    /// mention of the same words.
    public static func headingMatchRange(for heading: String, in markdown: String) -> NSRange? {
        let needle = heading.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return nil }
        let needleSlug = headingSlug(needle)
        let ns = markdown as NSString
        let fmLines = Frontmatter.lineCount(of: markdown)
        let codeStarts = TableEditing.codeLineStarts(in: ns, covering: NSRange(location: 0, length: ns.length))
        var exactRange: NSRange?
        var fallbackRange: NSRange?

        SourceLines.forEach(in: ns) { lineIndex, lineRange in
            if lineIndex < fmLines || codeStarts.contains(lineRange.location) { return true }
            let line = ns.substring(with: lineRange)
            guard let heading = parseATXHeading(line) else { return true }
            let rawTitle = heading.title
            let titleOffsetInLine = heading.offsetInLine
            let plainTitle = stripInlineHeadingFormatting(rawTitle)
            let candidateRange = NSRange(
                location: lineRange.location + titleOffsetInLine,
                length: (rawTitle as NSString).length)
            if rawTitle == needle || plainTitle == needle {
                exactRange = candidateRange
                return false
            }
            if fallbackRange == nil,
                rawTitle.caseInsensitiveCompare(needle) == .orderedSame
                    || plainTitle.caseInsensitiveCompare(needle) == .orderedSame
                    || (!needleSlug.isEmpty && headingSlug(plainTitle) == needleSlug)
            {
                fallbackRange = candidateRange
            }
            return true
        }
        return exactRange ?? fallbackRange
    }

    /// 1-based body line (after YAML frontmatter) of the matching ATX heading.
    public static func headingMatchBodyLine(for heading: String, in markdown: String) -> Int? {
        guard let range = headingMatchRange(for: heading, in: markdown) else { return nil }
        let fullLine = SourceLines.line(atOffset: range.location, in: markdown as NSString)
        let fmLines = Frontmatter.lineCount(of: markdown)
        return max(1, fullLine + 1 - fmLines)
    }

    /// Returns the best concrete term present in `markdown` to feed native Find
    /// bars (`UIFindInteraction` / `WKWebView.find`), or nil when the query is
    /// purely structural (`todo:`) with no literal text to highlight.
    public static func firstPresentHighlightTerm(for query: String, in markdown: String) -> String? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let parsed = NoteSearchQuery.parse(trimmed)
        let ns = markdown as NSString
        // Matched as list search matches, ignoring case and accents, and
        // answered as the note writes it, so a find for "cafe" selects
        // "Café". A term the note does not hold is no answer: it opened Find
        // on a word that was not there.
        func written(_ term: String) -> String? {
            let range = ns.range(of: term, options: [.caseInsensitive, .diacriticInsensitive])
            return range.location == NSNotFound ? nil : ns.substring(with: range)
        }
        if !parsed.textTerms.isEmpty {
            if let phrase = written(parsed.textTerms.joined(separator: " ")) { return phrase }
            return parsed.textTerms.lazy.compactMap(written).first
        }
        if let tag = parsed.tags.first {
            return written("#\(tag)")
        }
        return nil
    }

    // MARK: - Helpers

    static func normalizeTagToken(_ raw: String) -> String? {
        var token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if token.hasPrefix("#") { token.removeFirst() }
        while let last = token.last, [",", ".", ";", ":", ")", "]", "}", "\"", "'"].contains(last) {
            token.removeLast()
        }
        while let first = token.first, ["\"", "'"].contains(first) {
            token.removeFirst()
        }
        guard !token.isEmpty,
            !token.hasPrefix("/"),
            !token.hasSuffix("/"),
            !token.contains("//")
        else { return nil }

        let validScalars = token.unicodeScalars.allSatisfy { scalar in
            CharacterSet.letters.contains(scalar)
                || CharacterSet.decimalDigits.contains(scalar)
                || CharacterSet.nonBaseCharacters.contains(scalar)
                || scalar == "_" || scalar == "-" || scalar == "/"
        }
        guard validScalars else { return nil }

        // Pure numbers (`#123`) are issue numbers or rankings, not tags.
        if token.unicodeScalars.allSatisfy({ CharacterSet.decimalDigits.contains($0) }) {
            return nil
        }

        // Case-insensitive CSS hex colour check (`#333`, `#fff`, `#1C5D33`,
        // `#FFFFFF`, `#ffffff`, `#fafafa`, `#aabbccdd`), keeping English words
        // whose letters happen to be a-f (`#dad`, `#ace`, `#facade`, `#decade`)
        // as valid tags regardless of upper or lower case.
        if [3, 6, 8].contains(token.utf8.count),
            token.unicodeScalars.allSatisfy({ isASCIIHex($0) })
        {
            let lower = token.lowercased()
            switch lower.utf8.count {
            case 8:
                return nil
            case 6 where !sixLetterHexWords.contains(lower):
                return nil
            case 3
            where lower.unicodeScalars.contains(where: { CharacterSet.decimalDigits.contains($0) })
                || Set(lower).count == 1:
                return nil
            default:
                break
            }
        }

        return token
    }

    struct ATXHeading {
        let level: Int
        let title: String
        /// UTF-16 offset of the title in its line.
        let offsetInLine: Int
    }

    static func parseATXHeading(_ line: String) -> ATXHeading? {
        let ns = line as NSString
        let len = ns.length
        var pos = 0
        var indent = 0
        while pos < len, ns.character(at: pos) == 0x20, indent < 4 {
            pos += 1
            indent += 1
        }
        guard indent < 4 else { return nil }
        var hashes = 0
        while pos < len, ns.character(at: pos) == 0x23 {
            pos += 1
            hashes += 1
        }
        guard (1...6).contains(hashes), pos < len,
            ns.character(at: pos) == 0x20 || ns.character(at: pos) == 0x09
        else { return nil }
        while pos < len, ns.character(at: pos) == 0x20 || ns.character(at: pos) == 0x09 {
            pos += 1
        }
        var raw = ns.substring(from: pos).trimmingCharacters(in: .whitespacesAndNewlines)
        if let closing = raw.range(of: #"\s+#+$"#, options: .regularExpression) {
            raw = String(raw[..<closing.lowerBound]).trimmingCharacters(in: .whitespaces)
        }
        guard !raw.isEmpty else { return nil }
        return ATXHeading(level: hashes, title: raw, offsetInLine: pos)
    }

    private static func stripInlineHeadingFormatting(_ text: String) -> String {
        text.replacingOccurrences(of: "`", with: "")
            .replacingOccurrences(of: "*", with: "")
            .replacingOccurrences(of: "_", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func headingSlug(_ text: String) -> String {
        var out = ""
        var prevHyphen = false
        for scalar in text.lowercased().unicodeScalars {
            if CharacterSet.letters.contains(scalar) || CharacterSet.decimalDigits.contains(scalar)
                || CharacterSet.nonBaseCharacters.contains(scalar)
            {
                out.unicodeScalars.append(scalar)
                prevHyphen = false
            } else if scalar == " " || scalar == "-" || scalar == "_" {
                if !out.isEmpty, !prevHyphen {
                    out.append("-")
                    prevHyphen = true
                }
            }
        }
        if out.hasSuffix("-") { out.removeLast() }
        return out
    }

    private static func isASCIIHex(_ scalar: Unicode.Scalar) -> Bool {
        (0x30...0x39).contains(scalar.value)
            || (0x41...0x46).contains(scalar.value)
            || (0x61...0x66).contains(scalar.value)
    }

    private static func bodyStartOffset(in markdown: String) -> Int {
        let fmLines = Frontmatter.lineCount(of: markdown)
        guard fmLines > 0, let range = SourceLines.range(ofLine: fmLines, in: markdown as NSString) else {
            return 0
        }
        return range.location
    }

    private static func extractFrontmatterTags(from markdown: String) -> [String] {
        let fmLines = Frontmatter.lineCount(of: markdown)
        guard fmLines >= 3 else { return [] }
        let ns = markdown as NSString
        var tags: [String] = []
        var inTagsList = false

        func appendYAMLTag(_ raw: String) {
            let cleaned = raw.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\"'")))
            guard !cleaned.isEmpty else { return }
            let joined = cleaned.split(whereSeparator: { $0.isWhitespace }).joined(separator: "-")
            tags.append(joined)
        }

        SourceLines.forEach(in: ns) { lineIndex, lineRange in
            if lineIndex == 0 { return true }
            if lineIndex >= fmLines - 1 { return false }
            let line = ns.substring(with: lineRange)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if inTagsList {
                if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                    appendYAMLTag(String(trimmed.dropFirst(2)))
                    return true
                } else if !trimmed.isEmpty, !line.hasPrefix(" "), !line.hasPrefix("\t") {
                    inTagsList = false
                } else {
                    return true
                }
            }
            let lower = trimmed.lowercased()
            guard lower.hasPrefix("tags:") || lower.hasPrefix("tag:") else { return true }
            let afterColon = String(trimmed.drop { $0 != ":" }.dropFirst()).trimmingCharacters(in: .whitespaces)
            if afterColon.isEmpty {
                inTagsList = true
                return true
            }
            var inner = afterColon
            let isBracketed = inner.hasPrefix("[") && inner.hasSuffix("]")
            if isBracketed {
                inner = String(inner.dropFirst().dropLast())
            }
            if isBracketed || inner.contains(",") {
                for piece in inner.split(separator: ",") {
                    appendYAMLTag(String(piece))
                }
            } else {
                for piece in inner.split(whereSeparator: { $0.isWhitespace }) {
                    appendYAMLTag(String(piece))
                }
            }
            return true
        }
        return tags
    }

    private static func maskCodeAndLinks(in line: String) -> String {
        var units = Array(line.utf16)
        let full = NSRange(location: 0, length: units.count)
        for regex in [inlineCodeRegex, markdownLinkDestRegex, bareURLRegex] {
            regex?.enumerateMatches(in: line, options: [], range: full) { match, _, _ in
                guard let r = match?.range else { return }
                for idx in r.location..<NSMaxRange(r) where idx < units.count {
                    units[idx] = 0x20
                }
            }
        }
        return String(utf16CodeUnits: units, count: units.count)
    }
}
