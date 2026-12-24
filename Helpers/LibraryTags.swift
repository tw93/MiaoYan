import Foundation
import MiaoYanCore

/// Every note's tags, read once and again only when its file changes. The
/// core says what a tag is and ranks them (`NoteMetadataIndex`); this keeps
/// what it read, since the search field asks each time it takes the focus.
actor LibraryTags {
    struct File: Sendable {
        let url: URL
        let modified: Date
    }

    private struct Known {
        let modified: Date
        let tags: [String]
    }

    private var known: [String: Known] = [:]
    /// Files read so far, for tests.
    private(set) var reads = 0

    /// The tags of `files`, the most used first. A note iCloud keeps only
    /// online is not downloaded for this and keeps the tags it was read with.
    func ranked(_ files: [File], isOnlineOnly: @Sendable (URL) -> Bool = { NoteText.isOnlineOnly($0) }) -> [String] {
        var next: [String: Known] = [:]
        for file in files {
            let path = file.url.path
            if let old = known[path], old.modified == file.modified {
                next[path] = old
            } else if let text = NoteText.readDownloaded(file.url, isOnlineOnly: isOnlineOnly) {
                reads += 1
                next[path] = Known(modified: file.modified, tags: NoteMetadataIndex.tags(in: text))
            } else if let old = known[path] {
                next[path] = old
            }
        }
        known = next
        return NoteMetadataIndex.topTags(ofNotes: next.values.map(\.tags), limit: .max)
    }

    /// Those a search text asks for: all of them for nothing, and for `#tr`
    /// the ones with a part that starts so. Nil when the text is not about tags.
    static func matching(_ text: String, in ranked: [String]) -> [String]? {
        guard !text.isEmpty else { return ranked }
        guard text.hasPrefix("#"), !text.contains(where: \.isWhitespace) else { return nil }
        let start = text.dropFirst().lowercased()
        guard !start.isEmpty else { return ranked }
        return ranked.filter {
            let tag = $0.lowercased()
            return tag != start && (tag.hasPrefix(start) || tag.contains("/" + start))
        }
    }
}
