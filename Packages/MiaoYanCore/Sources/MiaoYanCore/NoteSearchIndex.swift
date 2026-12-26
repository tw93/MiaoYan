import Foundation
import SQLite3

/// Persistent SQLite FTS5 (`trigram`) full-text search index shared by Mac and
/// iPhone/iPad. Stored strictly in local Caches / Application Support (never
/// inside iCloud Drive) and incrementally synced by `(mtime, size)` per path.
public final class NoteSearchIndex: @unchecked Sendable {
    public struct Document: Sendable {
        public let path: String
        public let folder: String
        public let title: String
        public let body: String
        public let mtime: Double
        public let size: Int64

        public init(path: String, folder: String, title: String, body: String, mtime: Double, size: Int64) {
            self.path = path
            self.folder = folder
            self.title = title
            self.body = body
            self.mtime = mtime
            self.size = size
        }
    }

    public struct FileStamp: Sendable {
        public let path: String
        public let mtime: Double
        public let size: Int64

        public init(path: String, mtime: Double, size: Int64) {
            self.path = path
            self.mtime = mtime
            self.size = size
        }
    }

    public struct SearchHit: Equatable, Sendable {
        public let path: String
        public let priority: Int
        public let score: Double

        public init(path: String, priority: Int, score: Double) {
            self.path = path
            self.priority = priority
            self.score = score
        }
    }

    private static let schemaVersion = "1"
    private let lock = NSLock()
    private var db: OpaquePointer?
    private let databaseURL: URL?

    public init(databaseURL: URL?) {
        self.databaseURL = databaseURL
        openDatabase()
    }

    deinit {
        lock.lock()
        if let db {
            sqlite3_close(db)
            self.db = nil
        }
        lock.unlock()
    }

    public var isAvailable: Bool {
        lock.lock()
        defer { lock.unlock() }
        return db != nil
    }

    private func openDatabase() {
        lock.lock()
        defer { lock.unlock() }

        let targetPath: String
        if let url = databaseURL {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            targetPath = url.path
        } else {
            targetPath = ":memory:"
        }

        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(targetPath, &handle, flags, nil) == SQLITE_OK, let handle else {
            if let handle { sqlite3_close(handle) }
            db = nil
            return
        }
        db = handle

        execute("PRAGMA journal_mode = WAL;")
        execute("PRAGMA synchronous = NORMAL;")
        execute("PRAGMA temp_store = MEMORY;")

        let schema = """
            CREATE TABLE IF NOT EXISTS meta (
                key TEXT PRIMARY KEY,
                value TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS docs (
                id INTEGER PRIMARY KEY,
                path TEXT UNIQUE NOT NULL,
                folder TEXT NOT NULL,
                title TEXT NOT NULL,
                body TEXT NOT NULL,
                mtime REAL NOT NULL,
                size INTEGER NOT NULL,
                has_open_task INTEGER NOT NULL,
                tags TEXT NOT NULL
            );
            CREATE VIRTUAL TABLE IF NOT EXISTS docs_fts USING fts5(
                title,
                folder,
                body,
                content='docs',
                content_rowid='id',
                tokenize='trigram'
            );
            CREATE TRIGGER IF NOT EXISTS docs_ai AFTER INSERT ON docs BEGIN
                INSERT INTO docs_fts(rowid, title, folder, body) VALUES (new.id, new.title, new.folder, new.body);
            END;
            CREATE TRIGGER IF NOT EXISTS docs_ad AFTER DELETE ON docs BEGIN
                INSERT INTO docs_fts(docs_fts, rowid, title, folder, body) VALUES ('delete', old.id, old.title, old.folder, old.body);
            END;
            CREATE TRIGGER IF NOT EXISTS docs_au AFTER UPDATE ON docs BEGIN
                INSERT INTO docs_fts(docs_fts, rowid, title, folder, body) VALUES ('delete', old.id, old.title, old.folder, old.body);
                INSERT INTO docs_fts(rowid, title, folder, body) VALUES (new.id, new.title, new.folder, new.body);
            END;
            """
        guard execute(schema) else {
            sqlite3_close(handle)
            db = nil
            return
        }
        execute("INSERT OR REPLACE INTO meta(key, value) VALUES ('schema_version', '\(Self.schemaVersion)');")
    }

    @discardableResult
    private func execute(_ sql: String) -> Bool {
        guard let db else { return false }
        return sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK
    }

    /// Incrementally brings the index into sync with `stamps`: skips unchanged
    /// files, reads and indexes only added/modified files via `readDocument`,
    /// and deletes paths that no longer exist.
    public func sync(stamps: [FileStamp], readDocument: (String) -> Document?) {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return }

        var existing: [String: (mtime: Double, size: Int64)] = [:]
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT path, mtime, size FROM docs;", -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let cPath = sqlite3_column_text(stmt, 0) {
                    let path = String(cString: cPath)
                    let mtime = sqlite3_column_double(stmt, 1)
                    let size = sqlite3_column_int64(stmt, 2)
                    existing[path] = (mtime, size)
                }
            }
            sqlite3_finalize(stmt)
        }

        var livePaths = Set<String>()
        livePaths.reserveCapacity(stamps.count)
        var toUpsert: [String] = []

        for stamp in stamps {
            livePaths.insert(stamp.path)
            if let old = existing[stamp.path], abs(old.mtime - stamp.mtime) < 0.001, old.size == stamp.size {
                continue
            }
            toUpsert.append(stamp.path)
        }

        let toDelete = existing.keys.filter { !livePaths.contains($0) }
        guard !toUpsert.isEmpty || !toDelete.isEmpty else { return }

        execute("BEGIN IMMEDIATE;")
        for path in toDelete {
            deleteLocked(path: path)
        }
        for path in toUpsert {
            if let doc = readDocument(path) {
                upsertLocked(doc)
            }
        }
        execute("COMMIT;")
    }

    public func upsert(_ document: Document) {
        lock.lock()
        defer { lock.unlock() }
        upsertLocked(document)
    }

    public func remove(path: String) {
        lock.lock()
        defer { lock.unlock() }
        deleteLocked(path: path)
    }

    private func upsertLocked(_ doc: Document) {
        guard let db else { return }
        let hasTask: Int32 = NoteMetadataIndex.hasOpenTask(in: doc.body) ? 1 : 0
        let tagsJoined =
            NoteMetadataIndex.extractTags(from: doc.body)
            .map { $0.lowercased() }
            .joined(separator: "\n")

        let sql = """
            INSERT INTO docs(path, folder, title, body, mtime, size, has_open_task, tags)
            VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)
            ON CONFLICT(path) DO UPDATE SET
                folder = excluded.folder,
                title = excluded.title,
                body = excluded.body,
                mtime = excluded.mtime,
                size = excluded.size,
                has_open_task = excluded.has_open_task,
                tags = excluded.tags;
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: doc.path)
        bindText(stmt, index: 2, value: doc.folder)
        bindText(stmt, index: 3, value: doc.title)
        bindText(stmt, index: 4, value: doc.body)
        sqlite3_bind_double(stmt, 5, doc.mtime)
        sqlite3_bind_int64(stmt, 6, doc.size)
        sqlite3_bind_int(stmt, 7, hasTask)
        bindText(stmt, index: 8, value: tagsJoined)
        _ = sqlite3_step(stmt)
    }

    private func deleteLocked(path: String) {
        guard let db else { return }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "DELETE FROM docs WHERE path = ?1;", -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: path)
        _ = sqlite3_step(stmt)
    }

    /// Searches indexed documents using FTS5 `trigram` + BM25 column weighting
    /// (title 10x, folder 2x, body 1x), verifying exact Unicode/diacritic parity,
    /// exclusions (`-term`), `title:`, `path:`, `#tag`, and `todo:`.
    public func search(query: String, allowedPaths: Set<String>? = nil, limit: Int = 500) -> [SearchHit] {
        let parsed = NoteSearchQuery.parse(query)
        guard !parsed.isEmpty else { return [] }

        lock.lock()
        defer { lock.unlock() }
        guard let db else { return [] }

        let ftsTerms = buildFTSTerms(from: parsed)
        var hits: [SearchHit] = []

        if !ftsTerms.isEmpty {
            let matchExpr = ftsTerms.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }.joined(separator: " AND ")
            let sql = """
                SELECT d.path, d.folder, d.title, d.body, d.has_open_task, d.tags, -bm25(docs_fts, 10.0, 2.0, 1.0) AS rank
                FROM docs_fts
                JOIN docs d ON d.id = docs_fts.rowid
                WHERE docs_fts MATCH ?1
                ORDER BY rank DESC;
                """
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                defer { sqlite3_finalize(stmt) }
                bindText(stmt, index: 1, value: matchExpr)
                while sqlite3_step(stmt) == SQLITE_ROW {
                    if let hit = evaluateRow(stmt, parsed: parsed, allowedPaths: allowedPaths, hasRank: true) {
                        hits.append(hit)
                        if hits.count >= limit { break }
                    }
                }
            }
        } else {
            let sql = "SELECT path, folder, title, body, has_open_task, tags FROM docs;"
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                defer { sqlite3_finalize(stmt) }
                while sqlite3_step(stmt) == SQLITE_ROW {
                    if let hit = evaluateRow(stmt, parsed: parsed, allowedPaths: allowedPaths, hasRank: false) {
                        hits.append(hit)
                        if hits.count >= limit { break }
                    }
                }
            }
        }

        hits.sort { lhs, rhs in
            if lhs.priority != rhs.priority { return lhs.priority > rhs.priority }
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.path < rhs.path
        }
        return hits
    }

    private func buildFTSTerms(from parsed: NoteSearchQuery) -> [String] {
        var terms: [String] = []
        for term in parsed.textTerms + parsed.titleTerms + parsed.pathTerms {
            // FTS5 trigram tokenizer indexes 3+ Unicode scalar sequences; skip
            // combining-mark terms so diacritic-folding fallback never misses.
            let hasCombining = (term as NSString).rangeOfCharacter(from: .nonBaseCharacters).location != NSNotFound
            if term.count >= 3, !hasCombining {
                terms.append(term)
            }
        }
        return terms
    }

    private func evaluateRow(
        _ stmt: OpaquePointer?,
        parsed: NoteSearchQuery,
        allowedPaths: Set<String>?,
        hasRank: Bool
    ) -> SearchHit? {
        guard let cPath = sqlite3_column_text(stmt, 0) else { return nil }
        let path = String(cString: cPath)
        if let allowedPaths, !allowedPaths.contains(path) { return nil }

        let folder = sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? ""
        let title = sqlite3_column_text(stmt, 2).map { String(cString: $0) } ?? ""
        let body = sqlite3_column_text(stmt, 3).map { String(cString: $0) } ?? ""
        let hasTask = sqlite3_column_int(stmt, 4) != 0
        let tagsBlob = sqlite3_column_text(stmt, 5).map { String(cString: $0) } ?? ""

        if parsed.requiresOpenTask, !hasTask { return nil }
        if !parsed.tags.isEmpty {
            let noteTags = tagsBlob.split(separator: "\n").map(String.init)
            for tag in parsed.tags {
                let prefix = tag + "/"
                let matched = noteTags.contains { $0 == tag || $0.hasPrefix(prefix) }
                if !matched { return nil }
            }
        }

        let lowerTitle = title.lowercased()
        let lowerFolder = folder.lowercased()
        guard
            let priority = NoteContentMatcher.evaluate(
                title: lowerTitle,
                folder: lowerFolder,
                body: { body },
                parsed: parsed
            )
        else { return nil }

        let rank = hasRank ? sqlite3_column_double(stmt, 6) : Double(priority)
        return SearchHit(path: path, priority: priority, score: rank)
    }

    private func bindText(_ stmt: OpaquePointer?, index: Int32, value: String) {
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(stmt, index, value, -1, transient)
    }
}
