import Foundation

/// Shared wikilink (`[[Title]]` / `[[Title|label]]`) query detection, candidate
/// ranking for live editor completion, and safe library-wide target refactoring
/// when a note is renamed. Skips fenced and inline code in every operation.
public enum WikilinkEditing {
    public struct ActiveQuery: Equatable, Sendable {
        /// UTF-16 offset of the opening `[[`.
        public let openLocation: Int
        /// Full range from `[[` through the caret, or through the `]]` of a link already closed.
        public let replaceRange: NSRange
        /// Text typed between `[[` and `caret`.
        public let query: String
        /// The `#heading` and `|label` of a link that was already closed,
        /// which stay when its target is replaced.
        public let kept: String

        public init(openLocation: Int, replaceRange: NSRange, query: String) {
            self.init(openLocation: openLocation, replaceRange: replaceRange, query: query, kept: "")
        }

        init(openLocation: Int, replaceRange: NSRange, query: String, kept: String) {
            self.openLocation = openLocation
            self.replaceRange = replaceRange
            self.query = query
            self.kept = kept
        }
    }

    private static let maxQueryLength = 120
    /// `[[1]](https://x)` is an ordinary link whose text is `[1]`.
    private static let linkRegex = try! NSRegularExpression(pattern: #"(?<!\\)\[\[([^\[\]\r\n]+)\]\](?!\()"#)
    /// A `$$…$$` or `$…$` formula within one line, paired as the preview pairs
    /// it: no space inside the single dollars, no digit after the closing one,
    /// and `$5` is a price.
    private static let mathRegex = try! NSRegularExpression(
        pattern: #"(?<!\\)(?:\$\$.+?\$\$|\$(?![\s$])(?![0-9]++(?:[.,][0-9]++)?+(?![A-Za-z0-9(*+\-/<=>\\^_$]))(?:\\.|[^\\$])+(?<!\s)\$(?![0-9]))"#)

    /// Returns the open `[[...` query at `caret`, or `nil` when `caret` is outside
    /// a wikilink target, after a `|` alias bar, or inside fenced/inline code.
    public static func activeQuery(in text: NSString, caret: Int) -> ActiveQuery? {
        activeQuery(in: text, caret: caret, codeLines: CodeLines())
    }

    /// The same, with what `codeLines` remembers of the text above the caret.
    public static func activeQuery(in text: NSString, caret: Int, codeLines: CodeLines) -> ActiveQuery? {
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
        let lineLead = text.substring(with: lineRange).drop { $0 == " " || $0 == "\t" }
        guard !lineLead.hasPrefix("```"), !lineLead.hasPrefix("~~~"),
            !isInsideInlineCode(in: text, lineRange: lineRange, offset: open),
            !codeLines.isCode(lineStart: lineRange.location, in: text)
        else { return nil }

        let queryRange = NSRange(location: open + 2, length: caret - (open + 2))
        let query = text.substring(with: queryRange)

        if let rest = restOfLink(from: caret, to: NSMaxRange(lineRange), in: text) {
            return ActiveQuery(
                openLocation: open, replaceRange: NSRange(location: open, length: rest.end - open), query: query, kept: rest.kept)
        }
        let trailingClose = caret < NSMaxRange(lineRange) && text.character(at: caret) == 0x5D ? 1 : 0
        let replaceRange = NSRange(location: open, length: (caret - open) + trailingClose)
        return ActiveQuery(openLocation: open, replaceRange: replaceRange, query: query)
    }

    /// The end of the `]]` that closes the link holding `caret`, and what
    /// stands between its target and that `]]`; nil when nothing closes it
    /// before another bracket or the end of the line.
    private static func restOfLink(from caret: Int, to lineEnd: Int, in text: NSString) -> (end: Int, kept: String)? {
        var cursor = caret
        var keptFrom: Int?
        while cursor < lineEnd {
            switch text.character(at: cursor) {
            case 0x5B:
                return nil
            case 0x5D:
                guard cursor + 1 < lineEnd, text.character(at: cursor + 1) == 0x5D else { return nil }
                let from = keptFrom ?? cursor
                return (cursor + 2, text.substring(with: NSRange(location: from, length: cursor - from)))
            case 0x23, 0x7C:
                if keptFrom == nil {
                    // `\|` is how a table row writes the bar, so the backslash stays with it.
                    let escaped = text.character(at: cursor) == 0x7C && cursor > caret && text.character(at: cursor - 1) == 0x5C
                    keptFrom = escaped ? cursor - 1 : cursor
                }
            default:
                break
            }
            cursor += 1
        }
        return nil
    }

    /// Note titles ready to be ranked: trimmed, without repeats or titles a
    /// link cannot name, and folded at the first letter typed, so the keys
    /// after it only compare them.
    public final class Candidates {
        fileprivate let titles: [String]
        fileprivate lazy var folded = titles.map { (text: fold($0), length: $0.count) }

        public init(titles: [String]) {
            var seen = Set<String>()
            self.titles = titles.compactMap { raw in
                let title = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                // `[`, `]` and `|` cannot sit in a link's target: `[[Plan [v2]]]`
                // reads as no link, so such a title is not offered.
                guard !title.isEmpty, !cannotBeLinked(title), seen.insert(title).inserted else { return nil }
                return title
            }
        }
    }

    /// Ranks note `titles` against `query`. When `query` is empty, preserves the
    /// caller's ordering (so recent notes surface first).
    public static func rankCandidates(
        titles: [String],
        query: String,
        excluding currentTitle: String? = nil,
        limit: Int = 8
    ) -> [String] {
        rankCandidates(Candidates(titles: titles), query: query, excluding: currentTitle, limit: limit)
    }

    /// The same for titles prepared once and ranked again at every key.
    public static func rankCandidates(
        _ candidates: Candidates, query: String, excluding currentTitle: String? = nil, limit: Int = 8
    ) -> [String] {
        guard limit > 0 else { return [] }
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        // The open note is offered only once its whole title is typed.
        let hidden = currentTitle.flatMap { trimmedQuery.caseInsensitiveCompare($0) == .orderedSame ? nil : $0 }

        if trimmedQuery.isEmpty {
            return Array(candidates.titles.lazy.filter { $0 != hidden }.prefix(limit))
        }

        let needle = fold(trimmedQuery)
        var scored: [ScoredTitle] = []
        for (index, title) in candidates.titles.enumerated() where title != hidden {
            let (hay, length) = candidates.folded[index]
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
            scored.append(ScoredTitle(tier: tier, length: length, order: index, title: title))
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

    /// A title a link cannot name: `]` ends the link, `[` makes it unreadable
    /// and `|` starts its label.
    static func cannotBeLinked(_ title: String) -> Bool {
        title.contains { $0 == "[" || $0 == "]" || $0 == "|" }
    }

    /// Replacement edit that inserts `[[title]]`, with the heading and label a
    /// link already had, and places the caret right after `]]`.
    public static func completionEdit(for title: String, query: ActiveQuery) -> LineEdits.Edit {
        let replacement = "[[\(title)\(query.kept)]]"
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
        guard !oldClean.isEmpty, !newClean.isEmpty, oldClean != newClean, !cannotBeLinked(newClean), markdown.contains("[[") else {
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
            // `[[C# X#H]]` would read as the note "C" with a heading, so a
            // link with a heading keeps its old target when the new title
            // holds a `#`.
            guard target.heading.isEmpty || !newClean.contains("#") else { return }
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

    /// Splits a path-qualified wikilink target like `"Work/Design"` into its
    /// folder path `"Work"` and note title `"Design"`. Returns `(nil, raw)` when
    /// there is no `/` or when `titleExists(raw)` confirms the whole string is a
    /// note title containing a literal slash (such as `"S3 / R2"`).
    public static func splitPathTarget(_ rawTarget: String, titleExists: (String) -> Bool = { _ in false }) -> (folderPath: String?, title: String) {
        let trimmed = rawTarget.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("/"), !titleExists(trimmed) else { return (nil, trimmed) }
        let parts = trimmed.split(separator: "/").map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard parts.count >= 2, let title = parts.last else { return (nil, trimmed) }
        let folder = parts.dropLast().joined(separator: "/")
        return (folder, title)
    }

    /// Replaces `[[Target]]`, `[[Folder/Target]]`, `[[Target#Heading]]`, and
    /// `[[Target|Alias]]` outside fenced/inline code and `$$` math with their
    /// plain display text for standalone export.
    public static func flattenForExport(in markdown: String) -> String {
        guard markdown.contains("[[") else { return markdown }
        var replacements: [(range: NSRange, display: String)] = []
        forEachLink(in: markdown) { innerRange, inner in
            let display: String
            if let pipe = inner.firstIndex(of: "|") {
                display = String(inner[inner.index(after: pipe)...]).trimmingCharacters(in: .whitespaces)
            } else if let hash = inner.firstIndex(of: "#"), hash != inner.startIndex {
                let target = String(inner[..<hash]).trimmingCharacters(in: .whitespaces)
                display = splitPathTarget(target).title
            } else {
                display = splitPathTarget(inner.trimmingCharacters(in: .whitespaces)).title
            }
            guard !display.isEmpty else { return }
            let fullRange = NSRange(location: innerRange.location - 2, length: innerRange.length + 4)
            replacements.append((fullRange, display))
        }
        guard !replacements.isEmpty else { return markdown }
        let mutable = NSMutableString(string: markdown)
        for item in replacements.reversed() {
            mutable.replaceCharacters(in: item.range, with: item.display)
        }
        return mutable as String
    }

    /// Rewrites `[[targetTitle#oldHeading]]` / `[[targetTitle#oldHeading|alias]]`
    /// outside code when a heading inside `targetTitle` is renamed.
    public static func rewriteRenamedHeading(
        in markdown: String,
        targetTitle: String,
        from oldHeading: String,
        to newHeading: String,
        titleExists: (String) -> Bool = { _ in false }
    ) -> String? {
        let oldH = oldHeading.trimmingCharacters(in: .whitespacesAndNewlines)
        let newH = newHeading.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetKey = targetTitle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !oldH.isEmpty, !newH.isEmpty, oldH != newH, !targetKey.isEmpty, markdown.contains("[[") else { return nil }

        var edits: [RenameEdit] = []
        forEachLink(in: markdown) { innerRange, inner in
            let parts = inner.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            let resolved = resolveTarget(String(parts[0]), titleExists: titleExists)
            let leafTitle = splitPathTarget(resolved.title, titleExists: titleExists).title.lowercased()
            guard leafTitle == targetKey, resolved.heading.hasPrefix("#") else { return }
            let currentHeading = String(resolved.heading.dropFirst()).trimmingCharacters(in: .whitespaces)
            guard currentHeading.caseInsensitiveCompare(oldH) == .orderedSame else { return }
            let newTarget = "\(resolved.title)#\(newH)"
            let replacement = parts.count > 1 ? "\(newTarget)|\(parts[1])" : newTarget
            if replacement != inner {
                edits.append(RenameEdit(range: innerRange, replacement: replacement))
            }
        }
        guard !edits.isEmpty else { return nil }
        let mutable = NSMutableString(string: markdown)
        for edit in edits.reversed() {
            mutable.replaceCharacters(in: edit.range, with: edit.replacement)
        }
        return mutable as String
    }

    /// Rewrites relative Markdown links `[label](oldRelPath)` / `[label](oldRelPath#heading)`
    /// outside fenced/inline code when a referenced note is renamed or moved.
    public static func rewriteRelativeMarkdownLink(
        in markdown: String,
        from oldRelativePath: String,
        to newRelativePath: String
    ) -> String? {
        guard !oldRelativePath.isEmpty, !newRelativePath.isEmpty, oldRelativePath != newRelativePath, markdown.contains("](") else {
            return nil
        }
        let targetFolded = oldRelativePath.precomposedStringWithCanonicalMapping.lowercased()
        guard let regex = try? NSRegularExpression(pattern: #"(?<!!)\[([^\]]+)\]\((<[^>\r\n]+>|[^)\r\n]+)\)"#) else { return nil }
        let ns = markdown as NSString
        let codeStarts = TableEditing.codeLineStarts(in: ns, covering: NSRange(location: 0, length: ns.length))
        var edits: [RenameEdit] = []

        SourceLines.forEach(in: ns) { _, lineRange in
            guard !codeStarts.contains(lineRange.location) else { return true }
            let line = ns.substring(with: lineRange)
            guard line.contains("](") else { return true }
            let localNS = line as NSString
            regex.enumerateMatches(in: line, range: NSRange(location: 0, length: localNS.length)) { match, _, _ in
                guard let match, match.range(at: 2).location != NSNotFound else { return }
                let absStart = lineRange.location + match.range.location
                if isInsideInlineCode(in: ns, lineRange: lineRange, offset: absStart) { return }
                let destRange = match.range(at: 2)
                let rawDest = localNS.substring(with: destRange)
                let isAngle = rawDest.hasPrefix("<") && rawDest.hasSuffix(">")
                let unwrapped = isAngle ? String(rawDest.dropFirst().dropLast()) : rawDest
                let hashIdx = unwrapped.firstIndex(of: "#")
                let pathPart = hashIdx.map { String(unwrapped[..<$0]) } ?? unwrapped
                let fragment = hashIdx.map { String(unwrapped[$0...]) } ?? ""
                let rawDecoded = pathPart.removingPercentEncoding ?? pathPart
                let trimmedLeadingDot = rawDecoded.hasPrefix("./") ? String(rawDecoded.dropFirst(2)) : rawDecoded
                let decoded = trimmedLeadingDot.precomposedStringWithCanonicalMapping.lowercased()
                guard decoded == targetFolded else { return }
                let encoded =
                    newRelativePath.contains(" ") && !isAngle
                    ? newRelativePath.replacingOccurrences(of: " ", with: "%20")
                    : newRelativePath
                let replacement = isAngle ? "<\(encoded)\(fragment)>" : "\(encoded)\(fragment)"
                let absDest = NSRange(location: lineRange.location + destRange.location, length: destRange.length)
                edits.append(RenameEdit(range: absDest, replacement: replacement))
            }
            return true
        }
        guard !edits.isEmpty else { return nil }
        let mutable = NSMutableString(string: markdown)
        for edit in edits.reversed() {
            mutable.replaceCharacters(in: edit.range, with: edit.replacement)
        }
        return mutable as String
    }

    /// A line occurrence of a backlink or unlinked mention with clean display context.
    public struct BacklinkContext: Equatable, Sendable {
        /// 1-based line number in the source document.
        public let line: Int
        public let snippet: String

        public init(line: Int, snippet: String) {
            self.line = line
            self.snippet = snippet
        }
    }

    /// Finds every line in `markdown` linking to `title` (optionally scoped to `folderPath`),
    /// returning 1-based line numbers and cleaned snippets.
    public static func backlinkSnippets(
        in markdown: String,
        targeting title: String,
        folderPath: String? = nil,
        titleExists: (String) -> Bool = { _ in false }
    ) -> [BacklinkContext] {
        let wantedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let wantedFolder = folderPath?.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        guard !wantedTitle.isEmpty, markdown.contains("[[") else { return [] }
        let ns = markdown as NSString
        var contexts: [BacklinkContext] = []
        var seenLines = Set<Int>()

        forEachLink(in: markdown) { innerRange, inner in
            let parts = inner.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            let resolved = resolveTarget(String(parts[0]), titleExists: titleExists)
            let split = splitPathTarget(resolved.title, titleExists: titleExists)
            guard split.title.lowercased() == wantedTitle else { return }
            if let linkFolder = split.folderPath?.lowercased(), let wantedFolder, !wantedFolder.isEmpty {
                guard wantedFolder == linkFolder || wantedFolder.hasSuffix("/" + linkFolder) else { return }
            }
            var lineNumber = 1
            for offset in 0..<innerRange.location where ns.character(at: offset) == 0x0A {
                lineNumber += 1
            }
            guard seenLines.insert(lineNumber).inserted else { return }
            let lineRange = SourceLines.range(around: innerRange.location, in: ns)
            let rawLine = ns.substring(with: lineRange)
            let cleaned = NotePreview.stripEmphasisMarkers(NotePreview.stripNoise(NotePreview.stripMarkdownMarkers(rawLine)))
                .split(whereSeparator: { $0.isWhitespace })
                .joined(separator: " ")
            if !cleaned.isEmpty {
                contexts.append(BacklinkContext(line: lineNumber, snippet: String(cleaned.prefix(120))))
            }
        }
        return contexts
    }

    /// Finds unlinked plain-text mentions of `title` in `markdown` (outside YAML
    /// frontmatter, code fences, inline code, and existing links).
    public static func unlinkedMentions(in markdown: String, of title: String, limit: Int = 5) -> [BacklinkContext] {
        let needle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard needle.count >= 2, !markdown.isEmpty else { return [] }
        let ns = markdown as NSString
        let fmLines = Frontmatter.lineCount(of: markdown)
        let codeStarts = TableEditing.codeLineStarts(in: ns, covering: NSRange(location: 0, length: ns.length))
        let isASCIIWord = needle.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "_" || $0 == "-") }
        let escaped = NSRegularExpression.escapedPattern(for: needle)
        let pattern = isASCIIWord ? #"(?<![A-Za-z0-9_])"# + escaped + #"(?![A-Za-z0-9_])"# : escaped
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }

        var results: [BacklinkContext] = []
        SourceLines.forEach(in: ns) { lineIndex, lineRange in
            if results.count >= limit { return false }
            if lineIndex < fmLines || codeStarts.contains(lineRange.location) || lineRange.length < needle.utf16.count {
                return true
            }
            let rawLine = ns.substring(with: lineRange)
            guard rawLine.range(of: needle, options: .caseInsensitive) != nil else { return true }
            let masked = maskLinksAndCode(in: rawLine)
            if regex.firstMatch(in: masked, range: NSRange(location: 0, length: (masked as NSString).length)) != nil {
                let cleaned = NotePreview.stripEmphasisMarkers(NotePreview.stripNoise(NotePreview.stripMarkdownMarkers(rawLine)))
                    .split(whereSeparator: { $0.isWhitespace })
                    .joined(separator: " ")
                if !cleaned.isEmpty {
                    results.append(BacklinkContext(line: lineIndex + 1, snippet: String(cleaned.prefix(120))))
                }
            }
            return true
        }
        return results
    }

    private static func maskLinksAndCode(in line: String) -> String {
        var units = Array(line.utf16)
        let full = NSRange(location: 0, length: units.count)
        let patterns = [#"`+[^`\r\n]+`+"#, #"\[\[[^\[\]\r\n]+\]\]"#, #"\[[^\]]*\]\([^)\r\n]*\)"#, #"https?://\S+"#]
        for pat in patterns {
            guard let re = try? NSRegularExpression(pattern: pat, options: [.caseInsensitive]) else { continue }
            re.enumerateMatches(in: line, range: full) { match, _, _ in
                guard let r = match?.range else { return }
                for idx in r.location..<NSMaxRange(r) where idx < units.count { units[idx] = 0x20 }
            }
        }
        return String(utf16CodeUnits: units, count: units.count)
    }

    // MARK: - Helpers

    /// Calls `body` with each `[[...]]` outside fenced, indented and inline
    /// code and outside formulas, unless a `(` makes it an ordinary link: the range of its inner text in `markdown` (UTF-16) and that text.
    private static func forEachLink(in markdown: String, _ body: (NSRange, String) -> Void) {
        let ns = markdown as NSString
        let codeStarts = TableEditing.codeLineStarts(in: ns, covering: NSRange(location: 0, length: ns.length))
        SourceLines.forEach(in: ns) { _, lineRange in
            guard !codeStarts.contains(lineRange.location), lineRange.length >= 5 else { return true }
            let rawLine = ns.substring(with: lineRange)
            let lead = rawLine.drop { $0 == " " || $0 == "\t" }
            guard !lead.hasPrefix("```"), !lead.hasPrefix("~~~") else { return true }
            let line = rawLine as NSString
            guard line.range(of: "[[").location != NSNotFound else { return true }
            guard !TableEditing.isIndentedCodeLine(lineRange, in: ns) else { return true }
            let masked = maskMath(in: maskInlineCode(in: line))
            for match in linkRegex.matches(in: masked, range: NSRange(location: 0, length: line.length)) {
                let inner = match.range(at: 1)
                body(NSRange(location: lineRange.location + inner.location, length: inner.length), line.substring(with: inner))
            }
            return true
        }
    }

    private static func maskMath(in line: String) -> String {
        guard line.contains("$") else { return line }
        let masked = NSMutableString(string: line)
        for match in mathRegex.matches(in: line, range: NSRange(location: 0, length: masked.length)) {
            masked.replaceCharacters(in: match.range, with: String(repeating: " ", count: match.range.length))
        }
        return masked as String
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

    private static func isEscapedUnit(_ units: [unichar], at index: Int) -> Bool {
        var slashes = 0
        var cursor = index
        while cursor > 0, units[cursor - 1] == 0x5C {
            slashes += 1
            cursor -= 1
        }
        return slashes % 2 == 1
    }

    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }

    static func isSubsequence(_ needle: String, of hay: String) -> Bool {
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
