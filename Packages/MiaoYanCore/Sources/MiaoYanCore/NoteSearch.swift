import Foundation

/// A note as the background matcher sees it: plain values only, so reading and
/// lowercasing bodies can leave the main thread without touching an app's
/// note model.
public struct NoteSearchCandidate: Sendable {
    public let index: Int
    /// Lowercased file name without the extension, so `.` or `md` no longer
    /// matches every note through `.md`.
    public let title: String
    public let url: URL
    /// The in-memory text of a loaded note, which can be newer than the file.
    /// Nil means read the file.
    public let loadedText: String?
    /// Lowercased relative folder path for `path:` / `folder:` filtering.
    public let folderPath: String

    public init(index: Int, title: String, url: URL, loadedText: String?, folderPath: String? = nil) {
        self.index = index
        self.title = title
        self.url = url
        self.loadedText = loadedText
        self.folderPath = (folderPath ?? url.deletingLastPathComponent().lastPathComponent).lowercased()
    }
}

public enum NoteContentMatcher {
    /// Matching candidates in their original order with a priority. Every
    /// note whose title holds all the terms is kept, since those rank first
    /// and cost no file read; body matches then fill up to `limit`. Stopping
    /// at `limit` in list order used to drop an exact title match that sat
    /// after a hundred body matches. A note only online is matched by its
    /// title, so a search never downloads the library. Runs off the main thread.
    public static func match(
        _ candidates: [NoteSearchCandidate],
        terms: [String],
        limit: Int,
        isOnlineOnly: (URL) -> Bool = NoteText.isOnlineOnly,
        isCancelled: () -> Bool
    ) -> [(index: Int, priority: Int)] {
        guard !terms.isEmpty else { return candidates.map { ($0.index, 0) } }
        let parsed = NoteSearchQuery.parse(terms: terms)
        if parsed.hasStructuredFilters {
            var matches: [(index: Int, priority: Int)] = []
            for candidate in candidates {
                if matches.count >= limit { break }
                if isCancelled() { return [] }
                let body = {
                    candidate.loadedText ?? NoteText.readDownloaded(candidate.url, isOnlineOnly: isOnlineOnly) ?? ""
                }
                guard let score = evaluate(title: candidate.title, folder: candidate.folderPath, body: body, parsed: parsed) else {
                    continue
                }
                matches.append((candidate.index, score))
            }
            return matches.sorted { $0.index < $1.index }
        }

        let plainTerms = parsed.textTerms
        var matches: [(index: Int, priority: Int)] = []
        var titleMatched = Set<Int>()
        for candidate in candidates where plainTerms.allSatisfy({ candidate.title.contains($0) }) {
            if isCancelled() { return [] }
            matches.append((candidate.index, 4))
            titleMatched.insert(candidate.index)
        }
        for candidate in candidates where !titleMatched.contains(candidate.index) {
            if matches.count >= limit { break }
            if isCancelled() { return [] }
            let body = {
                candidate.loadedText ?? NoteText.readDownloaded(candidate.url, isOnlineOnly: isOnlineOnly) ?? ""
            }
            guard let priority = plainPriority(title: candidate.title, body: body, terms: plainTerms) else { continue }
            matches.append((candidate.index, priority))
        }
        return matches.sorted { $0.index < $1.index }
    }

    /// 4 when every term is in the title, then 3, 2, 1 as more of the match
    /// comes from the body; nil when some term is in neither. `body` is only
    /// read when the title alone does not settle it (unless structured `#tag`
    /// or `todo:` filters are present).
    public static func priority(title: String, body: () -> String, terms: [String]) -> Int? {
        guard !terms.isEmpty else { return 0 }
        let parsed = NoteSearchQuery.parse(terms: terms)
        if parsed.hasStructuredFilters {
            return evaluate(title: title, folder: "", body: body, parsed: parsed)
        }
        return plainPriority(title: title, body: body, terms: parsed.textTerms)
    }

    /// Evaluates a parsed query against a single note's lowercased `title`,
    /// lowercased `folder`, and lazy `body`. Used by both `NoteContentMatcher`
    /// and `NoteSearchIndex` so both paths share identical semantics.
    public static func evaluate(title: String, folder: String, body: () -> String, parsed: NoteSearchQuery) -> Int? {
        for pathTerm in parsed.pathTerms where !folder.contains(pathTerm) {
            return nil
        }
        for titleTerm in parsed.titleTerms where !title.contains(titleTerm) {
            return nil
        }
        for excluded in parsed.excludedTerms where title.contains(excluded) {
            return nil
        }

        let needsBody =
            !parsed.tags.isEmpty || parsed.requiresOpenTask || !parsed.excludedTerms.isEmpty
            || !parsed.textTerms.allSatisfy { title.contains($0) }
        guard needsBody else {
            return 4
        }

        let rawBody = body()
        let searchableBody = searchable(rawBody)

        for excluded in parsed.excludedTerms where bodyContains(searchableBody, excluded) {
            return nil
        }
        for tag in parsed.tags where !NoteMetadataIndex.hasTag(tag, in: rawBody) {
            return nil
        }
        if parsed.requiresOpenTask, !NoteMetadataIndex.hasOpenTask(in: rawBody) {
            return nil
        }
        guard !parsed.textTerms.isEmpty else { return !parsed.titleTerms.isEmpty ? 4 : 3 }
        if parsed.requiresOpenTask,
            NoteMetadataIndex.extractOpenTasks(from: rawBody).contains(where: { task in
                let lower = task.text.lowercased()
                return parsed.textTerms.allSatisfy { lower.contains($0) }
            })
        {
            return 4
        }
        return plainPriority(title: title, searchableBody: searchableBody, terms: parsed.textTerms)
    }

    private static func plainPriority(title: String, body: () -> String, terms: [String]) -> Int? {
        guard !terms.isEmpty else { return 0 }
        let titleMatches = terms.filter { title.contains($0) }.count
        if titleMatches == terms.count { return 4 }
        return plainPriority(title: title, searchableBody: searchable(body()), terms: terms)
    }

    private static func plainPriority(title: String, searchableBody: NSString, terms: [String]) -> Int? {
        guard !terms.isEmpty else { return 0 }

        let titleMatches = terms.filter { title.contains($0) }.count
        if titleMatches == terms.count { return 4 }

        var contentMatches = 0
        for term in terms where !title.contains(term) {
            guard bodyContains(searchableBody, term) else { return nil }
            contentMatches += 1
        }

        if titleMatches > contentMatches { return 3 }
        return titleMatches > 0 ? 2 : 1
    }

    /// The body in composed form, so a literal search still finds `café`
    /// whether it was stored precomposed or as `e` plus a combining accent.
    /// Text without combining marks, nearly every note, is used as it is.
    static func searchable(_ body: String) -> NSString {
        let text = body as NSString
        guard text.rangeOfCharacter(from: .nonBaseCharacters).location != NSNotFound else { return text }
        return body.precomposedStringWithCanonicalMapping as NSString
    }

    /// Case-insensitive and diacritic-sensitive, like the `lowercased()` and
    /// `contains` it replaces, without building a lowercased copy of every
    /// body for every query: on 3,000 notes that copy cost about 0.8s.
    static func bodyContains(_ content: NSString, _ term: String) -> Bool {
        content.range(of: term.precomposedStringWithCanonicalMapping, options: [.caseInsensitive, .literal]).location != NSNotFound
    }
}
