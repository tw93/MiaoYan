import Compression
import Foundation
import MiaoYanCore

enum ArchiveImportSource: String, Sendable {
    case notion
    case roam
    case logseq
    case generic
}

struct ArchiveImportResult: Sendable {
    let source: ArchiveImportSource
    let destinationFolder: URL
    let importedNoteURLs: [URL]
    let importedFolderURLs: [URL]
    let noteCount: Int
    let imageCount: Int
    let attachmentCount: Int
    let csvCount: Int
    let blockRefWarnings: Int
    let remoteImageWarnings: Int
}

enum ArchiveImportError: LocalizedError {
    case invalidArchive
    case unsupportedCompression(UInt16)
    case archiveTooLarge
    case noMarkdownFiles
    case failedToDecompress

    var errorDescription: String? {
        switch self {
        case .invalidArchive: return "Invalid ZIP archive"
        case .unsupportedCompression(let method): return "Unsupported ZIP compression method (\(method))"
        case .archiveTooLarge: return "Archive exceeds safety limits"
        case .noMarkdownFiles: return "No Markdown files found in archive"
        case .failedToDecompress: return "Failed to decompress ZIP entry"
        }
    }
}

/// Imports Notion, Roam Research, Logseq, or generic Markdown `.zip` exports into
/// a clean local folder inside MiaoYan's library without shelling out or needing
/// network access (App Sandbox safe).
enum ArchiveNoteImporter {
    private static let maxNestedZipDepth = 2

    private static let archiveExtensions: Set<String> = ["zip", "bear2bk", "textpack"]
    private static let markdownExtensions: Set<String> = ["md", "markdown", "mdown", "mkd"]
    private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "svg", "avif", "bmp", "ico", "heic", "tif", "tiff",
    ]
    private static let attachmentExtensions: Set<String> = [
        "pdf", "mp4", "mov", "webm", "m4v", "mp3", "m4a", "wav", "ogg", "flac",
        "zip", "tar", "gz", "docx", "doc", "xlsx", "xls", "pptx", "ppt", "csv", "key", "pages", "numbers",
    ]
    private static let months: [String: String] = [
        "january": "01", "jan": "01",
        "february": "02", "feb": "02",
        "march": "03", "mar": "03",
        "april": "04", "apr": "04",
        "may": "05",
        "june": "06", "jun": "06",
        "july": "07", "jul": "07",
        "august": "08", "aug": "08",
        "september": "09", "sep": "09", "sept": "09",
        "october": "10", "oct": "10",
        "november": "11", "nov": "11",
        "december": "12", "dec": "12",
    ]

    /// What one import may still unpack, shared by the archive and every ZIP
    /// inside it.
    struct UnpackBudget {
        var entries = 20_000
        var bytes = 1_073_741_824  // 1 GiB
    }

    struct RawZipEntry {
        let path: String
        let data: Data
        var modifiedAt: Date?
    }

    struct CleanedMarkdown {
        let text: String
        let blockRefWarnings: Int
        let remoteImageWarnings: Int
    }

    // MARK: - Public Entry Point

    /// Extracts and cleans a Notion, Roam Research, Logseq, Bear, TextPack, or
    /// Markdown archive into a fresh unique subfolder under `parentDirectory`.
    static func importArchive(
        at zipURL: URL,
        into parentDirectory: URL
    ) throws -> ArchiveImportResult {
        let rawData = try Data(contentsOf: zipURL)
        var budget = UnpackBudget()
        let rawEntries = try extractEntriesRecursively(from: rawData, depth: 0, budget: &budget)
        let entries = normalizeTextBundleEntries(rawEntries)
        return try importEntries(entries, sourceURL: zipURL, into: parentDirectory)
    }

    /// Imports an unzipped folder (Obsidian vault, Notion export folder, Logseq
    /// graph, `.textbundle` package, or generic Markdown directory) preserving
    /// subfolders, attachments, links, and original modification dates.
    static func importDirectory(
        at directoryURL: URL,
        into parentDirectory: URL
    ) throws -> ArchiveImportResult {
        let fm = FileManager.default
        let rootPath = directoryURL.resolvingSymlinksInPath().path
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        let isTextBundle = directoryURL.pathExtension.lowercased() == "textbundle"
        let bundlePrefix = isTextBundle ? directoryURL.lastPathComponent + "/" : ""
        let skippedNames: Set<String> = [".Trash", ".git", ".obsidian", ".DS_Store", "__MACOSX"]
        var budget = UnpackBudget()
        var rawEntries: [RawZipEntry] = []

        guard
            let enumerator = fm.enumerator(
                at: directoryURL,
                includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
            )
        else {
            throw ArchiveImportError.noMarkdownFiles
        }

        for case let fileURL as URL in enumerator {
            let name = fileURL.lastPathComponent
            if skippedNames.contains(name) || name.hasPrefix("._") {
                enumerator.skipDescendants()
                continue
            }
            let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey, .fileSizeKey])
            if values?.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            if values?.isDirectory == true { continue }
            guard values?.isRegularFile == true else { continue }

            let resolvedPath = fileURL.resolvingSymlinksInPath().path
            guard resolvedPath.hasPrefix(prefix) else { continue }
            let relPath = bundlePrefix + String(resolvedPath.dropFirst(prefix.count))
            guard let safePath = sanitizedZipEntryPath(relPath) else { continue }

            guard budget.entries > 0 else { throw ArchiveImportError.archiveTooLarge }
            budget.entries -= 1
            let data = try Data(contentsOf: fileURL)
            guard data.count <= budget.bytes else { throw ArchiveImportError.archiveTooLarge }
            budget.bytes -= data.count
            rawEntries.append(RawZipEntry(path: safePath, data: data, modifiedAt: values?.contentModificationDate))
        }

        let entries = normalizeTextBundleEntries(rawEntries)
        return try importEntries(entries, sourceURL: directoryURL, into: parentDirectory)
    }

    /// Unwraps `.textbundle` packages (`Note.textbundle/text.markdown` + `assets/*`)
    /// into clean sibling Markdown files while keeping their assets adjacent.
    private static func normalizeTextBundleEntries(_ entries: [RawZipEntry]) -> [RawZipEntry] {
        var result: [RawZipEntry] = []
        result.reserveCapacity(entries.count)
        for entry in entries {
            let parts = entry.path.split(separator: "/").map(String.init)
            guard let bundleIdx = parts.firstIndex(where: { $0.lowercased().hasSuffix(".textbundle") }),
                bundleIdx + 1 < parts.count
            else {
                result.append(entry)
                continue
            }
            let bundleStem = (parts[bundleIdx] as NSString).deletingPathExtension
            let tail = Array(parts[(bundleIdx + 1)...])
            let fileName = tail.last?.lowercased() ?? ""
            if tail.count == 1 && fileName == "info.json" {
                continue
            }
            let prefix = Array(parts[..<bundleIdx])
            if tail.count == 1 && isMarkdownFile(fileName) {
                let newPath = (prefix + ["\(bundleStem).md"]).joined(separator: "/")
                result.append(RawZipEntry(path: newPath, data: entry.data, modifiedAt: entry.modifiedAt))
            } else {
                let newPath = (prefix + tail).joined(separator: "/")
                result.append(RawZipEntry(path: newPath, data: entry.data, modifiedAt: entry.modifiedAt))
            }
        }
        return result
    }

    private struct PlannedFile {
        enum Kind { case markdown, image, attachment, csv, other }
        let kind: Kind
        let rawPath: String
        let relativePath: String
        let data: Data
        let modifiedAt: Date?
    }

    private struct GeneratedTableNote {
        let relativePath: String
        let markdown: String
        let modifiedAt: Date?
    }

    private static func planFiles(
        from entries: [RawZipEntry],
        commonSingleRoot: String?,
        usedPaths: inout Set<String>
    ) -> (planned: [PlannedFile], uuidToTitle: [String: String]) {
        var uuidToTitle: [String: String] = [:]
        var planned: [PlannedFile] = []

        // Plan Markdown files first so their unique titles are finalized before link rewriting.
        for entry in entries where isMarkdownFile(entry.path) {
            let trimmed = stripCommonRoot(entry.path, root: commonSingleRoot)
            let segments = trimmed.split(separator: "/").map(String.init)
            guard let fileName = segments.last else { continue }
            let dirSegments = segments.dropLast().map { sanitizeSegment(stripNotionUUID($0)) }.filter { !$0.isEmpty }
            let cleanedName = cleanFileName(fileName, isMarkdown: true)
            let relPath = uniqueRelativePath(dirSegments: dirSegments, fileName: cleanedName, used: &usedPaths)
            let finalTitle = ((relPath as NSString).lastPathComponent as NSString).deletingPathExtension

            let rawStem = (fileName as NSString).deletingPathExtension
            if let uuid = extractNotionUUID(from: rawStem) {
                uuidToTitle[uuid] = finalTitle
            }

            planned.append(PlannedFile(kind: .markdown, rawPath: entry.path, relativePath: relPath, data: entry.data, modifiedAt: entry.modifiedAt))
        }

        // Plan non-Markdown files (images, PDFs/attachments, CSVs).
        for entry in entries where !isMarkdownFile(entry.path) {
            let trimmed = stripCommonRoot(entry.path, root: commonSingleRoot)
            let segments = trimmed.split(separator: "/").map(String.init)
            guard let fileName = segments.last else { continue }
            let rawDirs = Array(segments.dropLast())
            let ext = (fileName as NSString).pathExtension.lowercased()

            let isImage = imageExtensions.contains(ext)
            let isCSV = ext == "csv"
            let inNotionAssetDir =
                !rawDirs.isEmpty && extractNotionUUID(from: rawDirs[rawDirs.count - 1]) != nil

            if isImage, inNotionAssetDir {
                let parentCleanDirs = rawDirs.dropLast().map { sanitizeSegment(stripNotionUUID($0)) }.filter { !$0.isEmpty }
                let safeFile = AttachmentFile.normalizedName(fileName, fallbackExtension: "")
                let relPath = uniqueRelativePath(dirSegments: parentCleanDirs + ["i"], fileName: safeFile, used: &usedPaths)
                planned.append(PlannedFile(kind: .image, rawPath: entry.path, relativePath: relPath, data: entry.data, modifiedAt: entry.modifiedAt))
            } else if !isCSV, inNotionAssetDir {
                let parentCleanDirs = rawDirs.dropLast().map { sanitizeSegment(stripNotionUUID($0)) }.filter { !$0.isEmpty }
                let safeFile = AttachmentFile.normalizedName(fileName, fallbackExtension: "")
                let relPath = uniqueRelativePath(dirSegments: parentCleanDirs + ["files"], fileName: safeFile, used: &usedPaths)
                planned.append(PlannedFile(kind: .attachment, rawPath: entry.path, relativePath: relPath, data: entry.data, modifiedAt: entry.modifiedAt))
            } else {
                let cleanDirs = rawDirs.map { sanitizeSegment(stripNotionUUID($0)) }.filter { !$0.isEmpty }
                let cleanedName = cleanFileName(fileName, isMarkdown: false)
                let relPath = uniqueRelativePath(dirSegments: cleanDirs, fileName: cleanedName, used: &usedPaths)
                let kind: PlannedFile.Kind = isCSV ? .csv : (isImage ? .image : .other)
                planned.append(PlannedFile(kind: kind, rawPath: entry.path, relativePath: relPath, data: entry.data, modifiedAt: entry.modifiedAt))
            }
        }
        return (planned, uuidToTitle)
    }

    private static func buildNotionTableNotes(
        from planned: [PlannedFile],
        source: ArchiveImportSource,
        usedPaths: inout Set<String>
    ) -> [GeneratedTableNote] {
        guard source == .notion else { return [] }
        var notes: [GeneratedTableNote] = []
        for item in planned where item.kind == .csv {
            let fileName = (item.relativePath as NSString).lastPathComponent
            let stem = (fileName as NSString).deletingPathExtension
            if stem.hasSuffix("_all") { continue }
            guard let table = markdownTable(fromCSV: decodeUTF8(item.data)) else { continue }
            let dir = (item.relativePath as NSString).deletingLastPathComponent
            let dirSegments = dir.isEmpty ? [] : dir.split(separator: "/").map(String.init)
            let mdRelPath = uniqueRelativePath(dirSegments: dirSegments, fileName: "\(stem).md", used: &usedPaths)
            notes.append(GeneratedTableNote(relativePath: mdRelPath, markdown: "# \(stem)\n\n\(table)\n", modifiedAt: item.modifiedAt))
        }
        return notes
    }

    private static func importEntries(
        _ entries: [RawZipEntry],
        sourceURL: URL,
        into parentDirectory: URL
    ) throws -> ArchiveImportResult {
        guard !entries.isEmpty else {
            throw ArchiveImportError.noMarkdownFiles
        }

        let mdEntries = entries.filter { isMarkdownFile($0.path) }
        guard !mdEntries.isEmpty else {
            throw ArchiveImportError.noMarkdownFiles
        }

        let source = detectSource(entries: entries, markdownEntries: mdEntries)
        let rootName = preferredRootFolderName(zipURL: sourceURL, entries: entries, source: source)
        let destinationRoot = uniqueDirectoryURL(named: rootName, in: parentDirectory)
        let commonSingleRoot = singleTopLevelDirectory(in: entries)

        var usedPaths = Set<String>()
        let (planned, uuidToTitle) = planFiles(from: entries, commonSingleRoot: commonSingleRoot, usedPaths: &usedPaths)
        let generatedTables = buildNotionTableNotes(from: planned, source: source, usedPaths: &usedPaths)

        // Where each file went. A path without the common root wins over the
        // same path written with it.
        var titles = PathIndex()
        var assets = PathIndex()
        var assetNames = PathIndex()
        for keepsRoot in [false, true] {
            for item in planned {
                let rawPath = keepsRoot ? item.rawPath : stripCommonRoot(item.rawPath, root: commonSingleRoot)
                if item.kind == .markdown {
                    titles.add(((item.relativePath as NSString).lastPathComponent as NSString).deletingPathExtension, for: rawPath)
                } else {
                    assets.add(item.relativePath, for: rawPath)
                    assetNames.add(item.relativePath, for: (rawPath as NSString).lastPathComponent)
                }
            }
        }
        let databaseColumns = source == .notion ? notionDatabaseColumns(in: entries, commonRoot: commonSingleRoot) : [:]

        // Pass 2: Clean Markdown content and write everything to disk; roll back on error.
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: destinationRoot, withIntermediateDirectories: true)

            var importedNotes: [URL] = []
            var createdDirs = Set<URL>([destinationRoot])
            var imageCount = 0
            var attachmentCount = 0
            var csvCount = 0
            var blockRefWarnings = 0
            var remoteImageWarnings = 0

            let shouldFlatten = (source == .roam || source == .logseq)

            for item in planned {
                guard staysInside(item.relativePath, of: destinationRoot) else { throw ArchiveImportError.invalidArchive }
                let targetURL = destinationRoot.appendingPathComponent(item.relativePath)
                let parentDir = targetURL.deletingLastPathComponent()
                if !fm.fileExists(atPath: parentDir.path) {
                    try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)
                }
                if item.kind == .markdown {
                    var cursor = parentDir
                    while cursor.path.hasPrefix(destinationRoot.path), cursor.path != destinationRoot.path {
                        createdDirs.insert(cursor)
                        cursor = cursor.deletingLastPathComponent()
                    }
                    let rawText = decodeUTF8(item.data)
                    let rawBaseDir = (stripCommonRoot(item.rawPath, root: commonSingleRoot) as NSString)
                        .deletingLastPathComponent
                    let cleaned = cleanMarkdown(
                        rawText,
                        source: source,
                        flattenBullets: shouldFlatten,
                        context: CleanContext(
                            rawBaseDirectory: rawBaseDir,
                            noteDirectory: (item.relativePath as NSString).deletingLastPathComponent,
                            uuidToTitle: uuidToTitle,
                            titles: titles,
                            assets: assets,
                            assetNames: assetNames,
                            databaseColumns: databaseColumns[notionDatabaseKey(rawBaseDir)] ?? []))
                    try cleaned.text.write(to: targetURL, atomically: true, encoding: .utf8)
                    if let modifiedAt = item.modifiedAt {
                        try? fm.setAttributes([.modificationDate: modifiedAt], ofItemAtPath: targetURL.path)
                    }
                    importedNotes.append(targetURL)
                    blockRefWarnings += cleaned.blockRefWarnings
                    remoteImageWarnings += cleaned.remoteImageWarnings
                } else {
                    try item.data.write(to: targetURL, options: .atomic)
                    if let modifiedAt = item.modifiedAt {
                        try? fm.setAttributes([.modificationDate: modifiedAt], ofItemAtPath: targetURL.path)
                    }
                    switch item.kind {
                    case .image: imageCount += 1
                    case .attachment: attachmentCount += 1
                    case .csv: csvCount += 1
                    case .markdown, .other: break
                    }
                }
            }

            for generated in generatedTables {
                guard staysInside(generated.relativePath, of: destinationRoot) else { continue }
                let targetURL = destinationRoot.appendingPathComponent(generated.relativePath)
                let parentDir = targetURL.deletingLastPathComponent()
                if !fm.fileExists(atPath: parentDir.path) {
                    try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)
                }
                try generated.markdown.write(to: targetURL, atomically: true, encoding: .utf8)
                if let modifiedAt = generated.modifiedAt {
                    try? fm.setAttributes([.modificationDate: modifiedAt], ofItemAtPath: targetURL.path)
                }
                importedNotes.append(targetURL)
            }

            let sortedFolders = createdDirs.sorted { $0.path.count < $1.path.count }
            return ArchiveImportResult(
                source: source,
                destinationFolder: destinationRoot,
                importedNoteURLs: importedNotes.sorted { $0.path < $1.path },
                importedFolderURLs: sortedFolders,
                noteCount: importedNotes.count,
                imageCount: imageCount,
                attachmentCount: attachmentCount,
                csvCount: csvCount,
                blockRefWarnings: blockRefWarnings,
                remoteImageWarnings: remoteImageWarnings)
        } catch {
            try? fm.removeItem(at: destinationRoot)
            throw error
        }
    }

    /// Converts an RFC-4180 CSV document (at least a header + 1 data row) into a
    /// GFM Markdown table.
    static func markdownTable(fromCSV csv: String) -> String? {
        var text = csv
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        let rows = parseCSVRows(text).filter { row in row.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }
        guard rows.count >= 2 else { return nil }
        let colCount = rows.map(\.count).max() ?? 0
        guard colCount >= 1 else { return nil }

        func formatCell(_ value: String) -> String {
            value
                .replacingOccurrences(of: "\r\n", with: "<br>")
                .replacingOccurrences(of: "\n", with: "<br>")
                .replacingOccurrences(of: "\r", with: "<br>")
                .replacingOccurrences(of: "|", with: "\\|")
                .trimmingCharacters(in: .whitespaces)
        }

        func formatRow(_ row: [String]) -> String {
            let padded = (0..<colCount).map { idx in idx < row.count ? formatCell(row[idx]) : "" }
            return "| " + padded.joined(separator: " | ") + " |"
        }

        var lines: [String] = []
        lines.append(formatRow(rows[0]))
        lines.append("| " + Array(repeating: "---", count: colCount).joined(separator: " | ") + " |")
        for row in rows.dropFirst() {
            lines.append(formatRow(row))
        }
        return lines.joined(separator: "\n")
    }

    private static func parseCSVRows(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        var idx = text.startIndex
        while idx < text.endIndex {
            let ch = text[idx]
            if inQuotes {
                if ch == "\"" {
                    let next = text.index(after: idx)
                    if next < text.endIndex, text[next] == "\"" {
                        field.append("\"")
                        idx = text.index(after: next)
                        continue
                    }
                    inQuotes = false
                } else {
                    field.append(ch)
                }
            } else {
                if ch == "\"" {
                    inQuotes = true
                } else if ch == "," {
                    row.append(field)
                    field = ""
                } else if ch == "\r" || ch == "\n" {
                    row.append(field)
                    field = ""
                    rows.append(row)
                    row = []
                    let next = text.index(after: idx)
                    if ch == "\r", next < text.endIndex, text[next] == "\n" {
                        idx = text.index(after: next)
                        continue
                    }
                } else {
                    field.append(ch)
                }
            }
            idx = text.index(after: idx)
        }
        if !field.isEmpty || !row.isEmpty {
            row.append(field)
            rows.append(row)
        }
        return rows
    }

    /// Looks up what an archive path became: the exact name first, then
    /// without regard to case or Unicode form, as a link may be written.
    struct PathIndex {
        private var exact: [Data: String] = [:]
        private var folded: [String: String] = [:]

        mutating func add(_ value: String, for path: String) {
            let exactKey = Data(path.utf8)
            if exact[exactKey] == nil { exact[exactKey] = value }
            let foldedKey = normalizedLookupPath(path)
            if folded[foldedKey] == nil { folded[foldedKey] = value }
        }

        subscript(path: String) -> String? {
            exact[Data(path.utf8)] ?? folded[normalizedLookupPath(path)]
        }
    }

    struct CleanContext {
        var rawBaseDirectory = ""
        var noteDirectory = ""
        var uuidToTitle: [String: String] = [:]
        var titles = PathIndex()
        var assets = PathIndex()
        var assetNames = PathIndex()
        var databaseColumns: Set<String> = []

        static let empty = CleanContext()
    }

    // MARK: - Markdown Cleaning (Testable Pure Logic)

    static func cleanMarkdown(
        _ input: String,
        source: ArchiveImportSource = .generic,
        flattenBullets: Bool = false,
        context: CleanContext = .empty
    ) -> CleanedMarkdown {
        var text = input.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        if text.hasPrefix("\u{FEFF}") {
            text.removeFirst()
        }

        if source == .notion {
            text = convertNotionLeadingPropertiesToFrontmatter(text, databaseColumns: context.databaseColumns)
        }

        let segments = splitFencedCodeBlocks(text)
        var blockRefWarnings = 0
        var remoteImageWarnings = 0

        var cleanedSegments = segments.map { segment -> CodeSegment in
            guard !segment.isCode else { return segment }
            var body = segment.text

            // 1. Notion <aside> callouts -> GitHub / MiaoYan callout blockquotes.
            body = convertNotionAsides(body)

            // 2. Line-level rules: Logseq properties, Roam/Logseq tasks, Roam attributes.
            if source == .roam || source == .logseq {
                body = cleanLines(body)
            }

            // 3. Inline syntax transformations (skipping inline code spans).
            body = transformOutsideInlineCode(body) { chunk in
                cleanInlineChunk(
                    chunk,
                    source: source,
                    context: context,
                    blockRefWarnings: &blockRefWarnings,
                    remoteImageWarnings: &remoteImageWarnings)
            }

            return CodeSegment(isCode: false, text: body)
        }

        // 4. Optional top-level outliner bullet flattening (Roam / Logseq).
        if flattenBullets {
            cleanedSegments = flattenOutlinerLines(cleanedSegments)
        }

        // Blank lines and trailing spaces stay as written: two spaces at the
        // end of a line are a line break, and code keeps both.
        let output = cleanedSegments.map(\.text).joined(separator: "\n")
        return CleanedMarkdown(
            text: output,
            blockRefWarnings: blockRefWarnings,
            remoteImageWarnings: remoteImageWarnings)
    }

    // MARK: - Notion Leading Properties -> YAML Frontmatter

    /// Notion database row pages export as:
    /// ```
    /// # Page Title
    ///
    /// Status: In Progress
    /// Tags: Work, Planning
    /// Created: December 13, 2026
    ///
    /// Body paragraph...
    /// ```
    /// Converts that property block into YAML front matter so MiaoYan hides it
    /// in preview and indexes `tags:` for `#tag` search. A single line
    /// (`Summary: text`) looks the same as an opening sentence, so it counts
    /// only as a tag line or when the page's database has that column.
    static func convertNotionLeadingPropertiesToFrontmatter(_ text: String, databaseColumns: Set<String> = []) -> String {
        guard !text.hasPrefix("---\n") else { return text }
        let lines = text.components(separatedBy: "\n")
        guard lines.count >= 4, lines[0].hasPrefix("# ") else { return text }

        var idx = 1
        while idx < lines.count, lines[idx].trimmingCharacters(in: .whitespaces).isEmpty {
            idx += 1
        }
        let propStart = idx
        var props: [(key: String, value: String)] = []

        while idx < lines.count {
            let line = lines[idx]
            if line.trimmingCharacters(in: .whitespaces).isEmpty { break }
            guard let pair = parseNotionPropertyLine(line) else { return text }
            props.append(pair)
            idx += 1
        }

        let keys = props.map { $0.key.lowercased() }
        let isPropertyBlock =
            databaseColumns.isEmpty
            ? keys.count > 1 || keys.contains(where: isTagKey)
            : keys.contains { databaseColumns.contains($0) }
        guard isPropertyBlock else { return text }
        // Require a blank line or EOF after the property block so we don't eat normal prose.
        if idx < lines.count, !lines[idx].trimmingCharacters(in: .whitespaces).isEmpty {
            return text
        }

        var yamlLines = ["---"]
        for prop in props {
            if isTagKey(prop.key.lowercased()) {
                let items = prop.value
                    .split(separator: ",")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                if !items.isEmpty {
                    let rendered = items.map(yamlScalar).joined(separator: ", ")
                    yamlLines.append("tags: [\(rendered)]")
                    continue
                }
            }
            yamlLines.append("\(yamlKey(prop.key)): \(yamlScalar(prop.value))")
        }
        yamlLines.append("---")

        let remainder = idx < lines.count ? Array(lines[idx...]) : []
        let rebuilt = yamlLines + ["", lines[0]] + remainder
        // Avoid trailing blank-line duplication when propStart had extra spacing.
        _ = propStart
        return rebuilt.joined(separator: "\n")
    }

    private static func isTagKey(_ key: String) -> Bool {
        key == "tags" || key == "tag" || key == "标签"
    }

    /// The column names of each exported database (`Tasks <id>.csv`), keyed by
    /// the folder that holds its pages (`Tasks` or `Tasks <id>`).
    private static func notionDatabaseColumns(in entries: [RawZipEntry], commonRoot: String?) -> [String: Set<String>] {
        var columns: [String: Set<String>] = [:]
        for entry in entries where (entry.path as NSString).pathExtension.lowercased() == "csv" {
            var stem = (stripCommonRoot(entry.path, root: commonRoot) as NSString).deletingPathExtension
            if stem.hasSuffix("_all") { stem.removeLast(4) }
            let header = decodeUTF8(entry.data.prefix { $0 != 0x0A && $0 != 0x0D })
            let names = header.split(separator: ",").map {
                $0.trimmingCharacters(in: CharacterSet(charactersIn: "\u{FEFF}\" ")).lowercased()
            }
            columns[notionDatabaseKey(stem), default: []].formUnion(names)
        }
        return columns
    }

    private static func notionDatabaseKey(_ path: String) -> String {
        let folder = (path as NSString).deletingLastPathComponent
        return normalizedLookupPath((folder as NSString).appendingPathComponent(stripNotionUUID((path as NSString).lastPathComponent)))
    }

    private static func parseNotionPropertyLine(_ line: String) -> (key: String, value: String)? {
        guard !line.hasPrefix("- "), !line.hasPrefix("* "), !line.hasPrefix("#"), !line.hasPrefix(">"),
            !line.hasSuffix("  ")
        else {
            return nil
        }
        guard let colonRange = line.range(of: ": ") else { return nil }
        let key = String(line[..<colonRange.lowerBound]).trimmingCharacters(in: .whitespaces)
        let value = String(line[colonRange.upperBound...]).trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty, key.count <= 32, !value.isEmpty else { return nil }
        // Reject URLs or Markdown syntax in keys.
        guard !key.contains("http"), !key.contains("["), !key.contains("*"), !key.contains("`") else {
            return nil
        }
        return (key, value)
    }

    private static func yamlKey(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        let safe = trimmed.replacingOccurrences(of: " ", with: "_")
        if safe.range(of: #"^[A-Za-z0-9_\-\u4e00-\u9fff]+$"#, options: .regularExpression) != nil {
            return safe
        }
        return yamlScalar(trimmed)
    }

    private static func yamlScalar(_ raw: String) -> String {
        let escaped =
            raw
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        if raw.range(of: #"[:#\[\]{}&*!|>'\"%@`]"#, options: .regularExpression) != nil || raw.contains(",") {
            return "\"\(escaped)\""
        }
        return raw
    }

    // MARK: - Block & Line Rules

    private struct CodeSegment {
        let isCode: Bool
        let text: String
    }

    /// A fence may sit at any depth of a list and open on the bullet's own
    /// line (`- ```js`), as Logseq and Roam write it.
    private static func splitFencedCodeBlocks(_ text: String) -> [CodeSegment] {
        let lines = text.components(separatedBy: "\n")
        var segments: [CodeSegment] = []
        var buffer: [String] = []
        var inFence = false
        var fenceChar: Character = "`"
        var fenceLength = 0

        func flush(_ isCode: Bool) {
            guard !buffer.isEmpty else { return }
            segments.append(CodeSegment(isCode: isCode, text: buffer.joined(separator: "\n")))
            buffer.removeAll(keepingCapacity: true)
        }

        for line in lines {
            if !inFence {
                if let match = firstRegexMatch(in: line, pattern: #"^[ \t]*(?:(?:[-*+]|\d+[.)])[ \t]+)*(`{3,}(?=[^`]*$)|~{3,})"#),
                    let range = Range(match.range(at: 1), in: line)
                {
                    flush(false)
                    inFence = true
                    let marker = line[range]
                    fenceChar = marker.first ?? "`"
                    fenceLength = marker.count
                    buffer.append(line)
                } else {
                    buffer.append(line)
                }
            } else {
                buffer.append(line)
                if let match = firstRegexMatch(in: line, pattern: #"^[ \t]*(`{3,}|~{3,})[ \t]*$"#),
                    let range = Range(match.range(at: 1), in: line)
                {
                    let marker = line[range]
                    if marker.first == fenceChar, marker.count >= fenceLength {
                        flush(true)
                        inFence = false
                        fenceLength = 0
                    }
                }
            }
        }
        flush(inFence)
        return segments
    }

    private static func convertNotionAsides(_ text: String) -> String {
        replaceRegex(
            in: text,
            pattern: #"<aside\b[^>]*>([\s\S]*?)</aside>"#,
            options: [.caseInsensitive]
        ) { match, source in
            guard let innerRange = Range(match.range(at: 1), in: source) else {
                return String(source[Range(match.range, in: source)!])
            }
            var inner = String(source[innerRange])
            inner = inner.replacingOccurrences(
                of: #"<img\b[^>]*notion\.so/icons/[^>]*>"#,
                with: "",
                options: [.regularExpression, .caseInsensitive])
            inner = removingCommonIndent(inner).trimmingCharacters(in: .whitespacesAndNewlines)

            let (kind, body) = calloutKindAndText(from: inner)
            let quoteLines = body.components(separatedBy: "\n").map { line -> String in
                line.trimmingCharacters(in: .whitespaces).isEmpty ? ">" : "> \(line)"
            }
            return "> [!\(kind)]\n" + quoteLines.joined(separator: "\n")
        }
    }

    /// Takes off the indentation every line shares, so a callout inside a list
    /// is not read as code while the lists inside it keep their levels.
    private static func removingCommonIndent(_ text: String) -> String {
        let lines = text.components(separatedBy: "\n")
        let indents = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { $0.prefix { $0 == " " || $0 == "\t" }.count }
        guard let shared = indents.min(), shared > 0 else { return text }
        return lines.map { String($0.dropFirst(shared)) }.joined(separator: "\n")
    }

    private static func calloutKindAndText(from text: String) -> (String, String) {
        let mappings: [(prefixes: [String], kind: String)] = [
            (["💡", "👉", "✨", "🚀"], "TIP"),
            (["⚠️", "⚠", "🚨", "❗", "⚡"], "WARNING"),
            (["🔥", "🛑", "❌", "🚫"], "CAUTION"),
            (["📌", "⭐", "📣", "🎯"], "IMPORTANT"),
            (["ℹ️", "ℹ", "📝", "💬", "📎"], "NOTE"),
        ]
        for mapping in mappings {
            for prefix in mapping.prefixes where text.hasPrefix(prefix) {
                let rest = text.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
                return (mapping.kind, rest)
            }
        }
        return ("NOTE", text)
    }

    private static func cleanLines(_ text: String) -> String {
        let lines = text.components(separatedBy: "\n")
        var result: [String] = []
        result.reserveCapacity(lines.count)

        for rawLine in lines {
            var line = rawLine

            // Drop Logseq internal block property lines (id::, collapsed::, logseq.*::)
            if firstRegexMatch(
                in: line,
                pattern: #"^[ \t]*(?:id|collapsed|heading|logseq\.[a-z-]+)::[ \t]*.*$"#,
                options: [.caseInsensitive]
            ) != nil {
                continue
            }

            // Roam tasks at the start of a block: "- {{[[TODO]]}} ..." or "{{[[DONE]]}} ..."
            if firstRegexMatch(
                in: line,
                pattern: #"^[ \t]*(?:[-*]\s+)?\{\{\s*\[\[?(?:TODO|DONE)\]?\]\s*\}\}"#,
                options: [.caseInsensitive]
            ) != nil {
                line = line.replacingOccurrences(
                    of: #"^([ \t]*[-*]\s+)\{\{\s*\[\[?TODO\]?\]\s*\}\}\s*"#,
                    with: "$1[ ] ",
                    options: [.regularExpression, .caseInsensitive])
                line = line.replacingOccurrences(
                    of: #"^([ \t]*[-*]\s+)\{\{\s*\[\[?DONE\]?\]\s*\}\}\s*"#,
                    with: "$1[x] ",
                    options: [.regularExpression, .caseInsensitive])
                line = line.replacingOccurrences(
                    of: #"^([ \t]*)\{\{\s*\[\[?TODO\]?\]\s*\}\}\s*"#,
                    with: "$1- [ ] ",
                    options: [.regularExpression, .caseInsensitive])
                line = line.replacingOccurrences(
                    of: #"^([ \t]*)\{\{\s*\[\[?DONE\]?\]\s*\}\}\s*"#,
                    with: "$1- [x] ",
                    options: [.regularExpression, .caseInsensitive])
            }

            // Logseq tasks: "- TODO ..." / "- DOING ..." / "- DONE ..."
            line = line.replacingOccurrences(
                of: #"^([ \t]*[-*]\s+)(?:TODO|DOING|NOW|LATER|WAITING)\s+"#,
                with: "$1[ ] ",
                options: .regularExpression)
            line = line.replacingOccurrences(
                of: #"^([ \t]*[-*]\s+)(?:DONE|CANCELED)\s+"#,
                with: "$1[x] ",
                options: .regularExpression)

            // Roam attributes: "Author:: [[Tw93]]" -> "**Author:** [[Tw93]]"
            line = replaceRegex(
                in: line,
                pattern: #"^([ \t]*(?:[-*]\s+)?)([A-Za-z\u4e00-\u9fff][A-Za-z0-9_\u4e00-\u9fff -]{0,30})::[ \t]+(.+)$"#
            ) { match, source in
                guard let prefixR = Range(match.range(at: 1), in: source),
                    let keyR = Range(match.range(at: 2), in: source),
                    let valR = Range(match.range(at: 3), in: source)
                else { return String(source[Range(match.range, in: source)!]) }
                let key = String(source[keyR]).trimmingCharacters(in: .whitespaces)
                if key.lowercased() == "http" || key.lowercased() == "https" {
                    return String(source[Range(match.range, in: source)!])
                }
                return "\(source[prefixR])**\(key):** \(source[valR])"
            }

            result.append(line)
        }
        return result.joined(separator: "\n")
    }

    private static func flattenOutlinerLines(_ segments: [CodeSegment]) -> [CodeSegment] {
        let lines = segments.filter { !$0.isCode }.flatMap { $0.text.components(separatedBy: "\n") }
        var bulletLines = 0
        var nonEmpty = 0
        for line in lines where !line.trimmingCharacters(in: .whitespaces).isEmpty {
            nonEmpty += 1
            if firstRegexMatch(in: line, pattern: #"^[ \t]*[-*]\s+"#) != nil {
                bulletLines += 1
            }
        }
        guard nonEmpty > 0, Double(bulletLines) / Double(nonEmpty) >= 0.45 else { return segments }

        var indentUnit = 4
        for line in lines {
            if let match = firstRegexMatch(in: line, pattern: #"^( +)[-*]\s+"#),
                let range = Range(match.range(at: 1), in: line)
            {
                let count = line[range].count
                if count >= 2, count < indentUnit {
                    indentUnit = count
                }
            }
        }
        let spacesPrefix = String(repeating: " ", count: indentUnit)

        func outdented(_ line: String) -> String {
            if line.hasPrefix("\t") {
                return String(line.dropFirst())
            }
            return line.hasPrefix(spacesPrefix) ? String(line.dropFirst(indentUnit)) : line
        }

        return segments.map { segment -> CodeSegment in
            let segmentLines = segment.text.components(separatedBy: "\n")
            if segment.isCode {
                // A nested block moves up with its bullet, every line alike.
                guard let opening = segmentLines.first, outdented(opening) != opening else { return segment }
                return CodeSegment(isCode: true, text: segmentLines.map(outdented).joined(separator: "\n"))
            }
            let flattened = segmentLines.map { line -> String in
                if firstRegexMatch(in: line, pattern: #"^[-*]\s+\[[ xX]\]\s+"#) != nil {
                    return line
                }
                if firstRegexMatch(in: line, pattern: #"^[-*]\s+"#) != nil {
                    return line.replacingOccurrences(of: #"^[-*]\s+"#, with: "", options: .regularExpression)
                }
                return outdented(line)
            }
            return CodeSegment(isCode: false, text: flattened.joined(separator: "\n"))
        }
    }

    // MARK: - Inline Rules

    private static func transformOutsideInlineCode(_ text: String, transform: (String) -> String) -> String {
        let chars = Array(text)
        let count = chars.count
        var output = ""
        var idx = 0
        var plainStart = 0

        while idx < count {
            if chars[idx] == "`" {
                var ticks = 1
                while idx + ticks < count, chars[idx + ticks] == "`" {
                    ticks += 1
                }
                if let closeIdx = findClosingBackticks(in: chars, from: idx + ticks, tickCount: ticks) {
                    if idx > plainStart {
                        output += transform(String(chars[plainStart..<idx]))
                    }
                    output += String(chars[idx..<(closeIdx + ticks)])
                    idx = closeIdx + ticks
                    plainStart = idx
                    continue
                }
                idx += ticks
            } else {
                idx += 1
            }
        }
        if plainStart < count {
            output += transform(String(chars[plainStart..<count]))
        }
        return output
    }

    private static func findClosingBackticks(in chars: [Character], from start: Int, tickCount: Int) -> Int? {
        let count = chars.count
        var idx = start
        while idx <= count - tickCount {
            if chars[idx] == "`" {
                var run = 1
                while idx + run < count, chars[idx + run] == "`" {
                    run += 1
                }
                if run == tickCount {
                    return idx
                }
                idx += run
            } else {
                idx += 1
            }
        }
        return nil
    }

    private static func cleanInlineChunk(
        _ chunk: String,
        source: ArchiveImportSource,
        context: CleanContext,
        blockRefWarnings: inout Int,
        remoteImageWarnings: inout Int
    ) -> String {
        var text = chunk

        if source == .roam || source == .logseq {
            // Roam #[[Multi-word Page]] -> [[Multi-word Page]]
            text = text.replacingOccurrences(of: #"#\[\[([^\]]+)\]\]"#, with: "[[$1]]", options: .regularExpression)

            // Roam ^^highlight^^ -> ==highlight==
            text = text.replacingOccurrences(of: #"\^\^([^\n^]+)\^\^"#, with: "==$1==", options: .regularExpression)
        }

        text = rewriteAssetLinks(text, context: context)

        // Obsidian embeds: ![[photo.png|400]] or ![[Other Note]]
        text = replaceRegex(in: text, pattern: #"!\[\[([^\]|#]+)(?:#[^\]|]+)?(?:\|([^\]]+))?\]\]"#) { match, source in
            guard let targetR = Range(match.range(at: 1), in: source) else {
                return String(source[Range(match.range, in: source)!])
            }
            let target = String(source[targetR]).trimmingCharacters(in: .whitespaces)
            let alias = Range(match.range(at: 2), in: source).map { String(source[$0]).trimmingCharacters(in: .whitespaces) }
            let ext = (target as NSString).pathExtension.lowercased()
            if imageExtensions.contains(ext) {
                let base = (target as NSString).lastPathComponent
                let resolved = resolveRelativeRawPath(target, baseDirectory: context.rawBaseDirectory)
                // An embed names a file anywhere in the vault.
                let link =
                    (context.assets[resolved] ?? context.assets[target] ?? context.assetNames[base])
                    .map { linkPath(to: $0, from: context.noteDirectory) }
                    ?? "/i/\(AttachmentFile.normalizedName(base, fallbackExtension: ""))"
                let alt: String
                if let alias, alias.range(of: #"^\d+(?:x\d+)?$"#, options: .regularExpression) == nil {
                    alt = alias
                } else {
                    alt = base
                }
                return "![\(alt)](\(link))"
            }
            if !ext.isEmpty, attachmentExtensions.contains(ext) {
                let base = (target as NSString).lastPathComponent
                let resolved = resolveRelativeRawPath(target, baseDirectory: context.rawBaseDirectory)
                let link =
                    (context.assets[resolved] ?? context.assets[target] ?? context.assetNames[base])
                    .map { linkPath(to: $0, from: context.noteDirectory) }
                    ?? "/files/\(AttachmentFile.normalizedName(base, fallbackExtension: ""))"
                let label = (alias?.isEmpty == false ? alias : nil) ?? base
                return "[\(label)](\(link))"
            }
            if let alias, !alias.isEmpty {
                return "[[\(target)|\(alias)]]"
            }
            return "[[\(target)]]"
        }

        // Obsidian block links: [[Note#^block-id|alias]] -> [[Note|alias]]
        text = replaceRegex(in: text, pattern: #"\[\[([^\]|#]+)#\^[A-Za-z0-9_-]+(?:\|([^\]]+))?\]\]"#) { match, source in
            guard let targetR = Range(match.range(at: 1), in: source) else {
                return String(source[Range(match.range, in: source)!])
            }
            let target = String(source[targetR]).trimmingCharacters(in: .whitespaces)
            if let aliasR = Range(match.range(at: 2), in: source) {
                return "[[\(target)|\(source[aliasR].trimmingCharacters(in: .whitespaces))]]"
            }
            return "[[\(target)]]"
        }

        // Roam natural-language date wikilinks: [[January 2nd, 2026]] -> [[2026-01-02]]
        text = replaceRegex(in: text, pattern: #"\[\[([^\]]+)\]\]"#) { match, source in
            guard let innerR = Range(match.range(at: 1), in: source) else {
                return String(source[Range(match.range, in: source)!])
            }
            let inner = String(source[innerR])
            let parts = inner.split(separator: "|", maxSplits: 1).map(String.init)
            guard let iso = parseRoamDate(parts[0]) else {
                return String(source[Range(match.range, in: source)!])
            }
            if parts.count > 1 {
                return "[[\(iso)|\(parts[1])]]"
            }
            return "[[\(iso)]]"
        }

        // Images left without a file in the archive (and the Roam Firebase count)
        text = replaceRegex(in: text, pattern: #"!\[([^\]]*)\]\(([^)\s]+)\)"#) { match, source in
            guard let altR = Range(match.range(at: 1), in: source),
                let hrefR = Range(match.range(at: 2), in: source)
            else { return String(source[Range(match.range, in: source)!]) }
            let alt = String(source[altR])
            let href = String(source[hrefR])
            if href.lowercased().hasPrefix("http://") || href.lowercased().hasPrefix("https://") || href.lowercased().hasPrefix("data:") {
                if href.lowercased().contains("firebasestorage.googleapis.com") {
                    remoteImageWarnings += 1
                }
                return String(source[Range(match.range, in: source)!])
            }
            let decoded = href.removingPercentEncoding ?? href
            let segs = decoded.split(separator: "/").map(String.init)
            if segs.count > 1, segs.dropLast().contains(where: { extractNotionUUID(from: $0) != nil }),
                let base = segs.last
            {
                let safe = AttachmentFile.normalizedName(base, fallbackExtension: "")
                return "![\(alt.isEmpty ? base : alt)](/i/\(safe))"
            }
            return String(source[Range(match.range, in: source)!])
        }

        // Rewrite Notion internal .md links ([Label](...))
        text = replaceRegex(in: text, pattern: #"(^|[^!])\[([^\]]+)\]\(([^)\s]+)\)"#) { match, source in
            guard let leadR = Range(match.range(at: 1), in: source),
                let labelR = Range(match.range(at: 2), in: source),
                let hrefR = Range(match.range(at: 3), in: source)
            else { return String(source[Range(match.range, in: source)!]) }
            let lead = String(source[leadR])
            let label = String(source[labelR])
            let href = String(source[hrefR])
            guard !href.lowercased().hasPrefix("http://"),
                !href.lowercased().hasPrefix("https://"),
                !href.lowercased().hasPrefix("mailto:"),
                !href.hasPrefix("#")
            else { return String(source[Range(match.range, in: source)!]) }

            let rawDecoded = href.removingPercentEncoding ?? href
            let hashIdx = rawDecoded.firstIndex(of: "#")
            let decoded = hashIdx.map { String(rawDecoded[..<$0]) } ?? rawDecoded
            let fragment = hashIdx.map { String(rawDecoded[$0...]) } ?? ""
            let resolved = resolveRelativeRawPath(decoded, baseDirectory: context.rawBaseDirectory)

            // Notion .md page link -> [[Exact Deduplicated Title]] (preserving #heading)
            guard decoded.lowercased().hasSuffix(".md") else {
                return String(source[Range(match.range, in: source)!])
            }
            let fileName = (decoded as NSString).lastPathComponent
            let rawStem = (fileName as NSString).deletingPathExtension
            let uuid = extractNotionUUID(from: rawStem)
            let pathHasUUID = decoded.split(separator: "/").contains {
                extractNotionUUID(from: (String($0) as NSString).deletingPathExtension) != nil
            }
            guard uuid != nil || pathHasUUID || context.titles[resolved] != nil else {
                return String(source[Range(match.range, in: source)!])
            }

            let resolvedTitle =
                uuid.flatMap { context.uuidToTitle[$0] }
                ?? context.titles[resolved]
                ?? context.titles[decoded]
                ?? stripNotionUUID(rawStem)

            let targetWithHeading = "\(resolvedTitle)\(fragment)"
            let trimmedLabel = label.trimmingCharacters(in: .whitespaces)
            if trimmedLabel.isEmpty || trimmedLabel.lowercased() == resolvedTitle.lowercased() {
                return "\(lead)[[\(targetWithHeading)]]"
            }
            return "\(lead)[[\(targetWithHeading)|\(trimmedLabel)]]"
        }

        // Count unresolved Roam block references ((9-char-id))
        if let regex = try? NSRegularExpression(pattern: #"\(\([A-Za-z0-9_-]{8,12}\)\)"#) {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            blockRefWarnings += regex.numberOfMatches(in: text, range: range)
        }

        return text
    }

    /// Points every link at an archived image or file to where that file was
    /// written: Markdown links and images, reference definitions, HTML
    /// attributes. A link that still reaches its file is left as written.
    private static func rewriteAssetLinks(_ text: String, context: CleanContext) -> String {
        let inline = replaceRegex(in: text, pattern: #"\]\(([^()\n]*(?:\([^()\n]*\)[^()\n]*)*)\)"#) { match, source in
            let whole = String(source[Range(match.range, in: source)!])
            guard let innerR = Range(match.range(at: 1), in: source) else { return whole }
            let (href, title) = HtmlManager.linkDestination(String(source[innerR]))
            return relocatedLink(href, context: context).map { "](\($0)\(title))" } ?? whole
        }
        let definitions = replaceRegex(
            in: inline,
            pattern: #"^( {0,3}\[[^\]^\n][^\]\n]*\]:[ \t]*)(?:<([^<>\n]+)>|([^<\s][^ \t\n]*))"#,
            options: [.anchorsMatchLines]
        ) { match, source in
            let whole = String(source[Range(match.range, in: source)!])
            guard let labelR = Range(match.range(at: 1), in: source),
                let hrefR = Range(match.range(at: 2), in: source) ?? Range(match.range(at: 3), in: source)
            else { return whole }
            return relocatedLink(String(source[hrefR]), context: context).map { source[labelR] + $0 } ?? whole
        }
        return replaceRegex(
            in: definitions,
            pattern: #"(\s(?:src|href|poster)=)(?:"([^"\n]+)"|'([^'\n]+)')"#,
            options: [.caseInsensitive]
        ) { match, source in
            let whole = String(source[Range(match.range, in: source)!])
            guard let nameR = Range(match.range(at: 1), in: source),
                let hrefR = Range(match.range(at: 2), in: source) ?? Range(match.range(at: 3), in: source)
            else { return whole }
            let href = source[hrefR].replacingOccurrences(of: "&amp;", with: "&")
            return relocatedLink(href, context: context).map { "\(source[nameR])\"\($0)\"" } ?? whole
        }
    }

    /// The link from the note to the file `href` named in the archive, or nil
    /// when it names none or already reaches it.
    private static func relocatedLink(_ href: String, context: CleanContext) -> String? {
        let path = href.prefix { $0 != "#" && $0 != "?" }
        // A name may hold a bare `#`, so the whole target is tried first.
        for (candidate, suffix) in [(href, ""), (String(path), String(href[path.endIndex...]))] {
            let decoded = candidate.removingPercentEncoding ?? candidate
            guard !decoded.isEmpty,
                let target = context.assets[resolveRelativeRawPath(decoded, baseDirectory: context.rawBaseDirectory)]
                    ?? context.assets[decoded]
            else { continue }
            if resolveRelativeRawPath(decoded, baseDirectory: context.noteDirectory) == target { return nil }
            return linkPath(to: target, from: context.noteDirectory) + suffix
        }
        return nil
    }

    /// `/i/a.png` and `/files/a.pdf` for the note's own attachment folders, a
    /// relative path for anything else.
    private static func linkPath(to target: String, from noteDirectory: String) -> String {
        let base = noteDirectory.split(separator: "/")
        let parts = target.split(separator: "/")
        let shared = zip(base, parts.dropLast()).prefix { $0 == $1 }.count
        let rest = parts.dropFirst(shared)
        let ups = base.count - shared
        var link = String(repeating: "../", count: ups) + rest.joined(separator: "/")
        if ups == 0, rest.count == 2, rest.first == "i" || rest.first == "files" {
            link = "/" + link
        }
        var escaped = ""
        for scalar in link.unicodeScalars {
            if scalar.properties.isWhitespace || "%()<>\"'#?`".unicodeScalars.contains(scalar) {
                escaped += String(scalar).utf8.map { String(format: "%%%02X", $0) }.joined()
            } else {
                escaped.unicodeScalars.append(scalar)
            }
        }
        return escaped
    }

    // MARK: - Path, Date & UUID Helpers

    static func parseRoamDate(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        guard
            let match = firstRegexMatch(
                in: trimmed,
                pattern: #"^(January|February|March|April|May|June|July|August|September|October|November|December|Jan|Feb|Mar|Apr|Jun|Jul|Aug|Sep|Sept|Oct|Nov|Dec)\s+(\d{1,2})(?:st|nd|rd|th)?,\s*(\d{4})$"#,
                options: [.caseInsensitive]
            ),
            let monthR = Range(match.range(at: 1), in: trimmed),
            let dayR = Range(match.range(at: 2), in: trimmed),
            let yearR = Range(match.range(at: 3), in: trimmed),
            let month = months[String(trimmed[monthR]).lowercased()],
            let day = Int(trimmed[dayR]),
            (1...31).contains(day)
        else { return nil }
        return String(format: "%@-%@-%02d", String(trimmed[yearR]), month, day)
    }

    static func extractNotionUUID(from segment: String) -> String? {
        guard
            let match = firstRegexMatch(
                in: segment,
                pattern: #"(?:^|[ \t])([0-9a-f]{32})$"#,
                options: [.caseInsensitive]
            ),
            let range = Range(match.range(at: 1), in: segment)
        else { return nil }
        return String(segment[range]).lowercased()
    }

    static func stripNotionUUID(_ segment: String) -> String {
        let cleaned = segment.replacingOccurrences(
            of: #"[ \t]+[0-9a-f]{32}$"#,
            with: "",
            options: [.regularExpression, .caseInsensitive]
        ).trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? segment : cleaned
    }

    static func cleanFileName(_ name: String, isMarkdown: Bool) -> String {
        let raw = name.trimmingCharacters(in: .whitespaces)
        guard !raw.isEmpty else { return isMarkdown ? "Untitled.md" : "file" }
        let ext = (raw as NSString).pathExtension
        var stem = ext.isEmpty ? raw : (raw as NSString).deletingPathExtension
        stem = stripNotionUUID(stem)
        if isMarkdown, let iso = parseRoamDate(stem) {
            stem = iso
        }
        stem = sanitizeSegment(stem)
        if stem.isEmpty { stem = isMarkdown ? "Untitled" : "file" }
        return ext.isEmpty ? stem : "\(stem).\(ext)"
    }

    private static func sanitizeSegment(_ segment: String) -> String {
        let cleaned =
            segment
            .replacingOccurrences(of: #"[\\/:*?"<>|\u0000-\u001F]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // `.. ` and `:..` pass the check on the raw entry name and only
        // become a parent step here, once the cleaning is done.
        return cleaned == "." || cleaned == ".." ? "" : cleaned
    }

    /// Whether `path` stays below `root` once every `.` and `..` is resolved.
    /// Both sides start from the same standardised root: for a file not made
    /// yet the system keeps a `/private` it drops from an existing folder.
    static func staysInside(_ path: String, of root: URL) -> Bool {
        let base = root.standardizedFileURL
        let prefix = base.path.hasSuffix("/") ? base.path : base.path + "/"
        return base.appendingPathComponent(path).standardizedFileURL.path.hasPrefix(prefix)
    }

    private static func isMarkdownFile(_ path: String) -> Bool {
        markdownExtensions.contains((path as NSString).pathExtension.lowercased())
    }

    private static func detectSource(entries: [RawZipEntry], markdownEntries: [RawZipEntry]) -> ArchiveImportSource {
        var notionScore = 0
        var roamScore = 0
        var logseqScore = 0

        for entry in entries.prefix(200) {
            for seg in entry.path.split(separator: "/") {
                let stem = (String(seg) as NSString).deletingPathExtension
                if extractNotionUUID(from: stem) != nil {
                    notionScore += 2
                }
                if parseRoamDate(stem) != nil {
                    roamScore += 2
                }
            }
        }

        for entry in markdownEntries.prefix(30) {
            let text = decodeUTF8(entry.data)
            if text.contains("<aside") { notionScore += 3 }
            if firstRegexMatch(in: text, pattern: #"\{\{\s*\[\[?(?:TODO|DONE)\]?\]\s*\}\}|\^\^[^\n]+\^\^|#\[\[[^\]]+\]\]"#) != nil {
                roamScore += 3
            }
            if firstRegexMatch(in: text, pattern: #"^[ \t]*(?:id|collapsed|logseq\.[a-z-]+)::"#, options: [.anchorsMatchLines]) != nil {
                logseqScore += 3
            }
        }

        if notionScore >= roamScore, notionScore >= logseqScore, notionScore > 0 { return .notion }
        if roamScore >= logseqScore, roamScore > 0 { return .roam }
        if logseqScore > 0 { return .logseq }
        return .generic
    }

    private static func singleTopLevelDirectory(in entries: [RawZipEntry]) -> String? {
        var top: String?
        for entry in entries {
            let parts = entry.path.split(separator: "/")
            guard parts.count >= 2 else { return nil }
            let first = String(parts[0])
            if let existing = top {
                if existing != first { return nil }
            } else {
                top = first
            }
        }
        return top
    }

    private static func stripCommonRoot(_ path: String, root: String?) -> String {
        guard let root, path.hasPrefix(root + "/") else { return path }
        return String(path.dropFirst(root.count + 1))
    }

    private static func preferredRootFolderName(
        zipURL: URL,
        entries: [RawZipEntry],
        source: ArchiveImportSource
    ) -> String {
        if let singleRoot = singleTopLevelDirectory(in: entries) {
            let cleaned = sanitizeSegment(stripNotionUUID(singleRoot))
            if !cleaned.isEmpty,
                cleaned.range(of: #"^Export-[0-9a-f-]+$"#, options: [.regularExpression, .caseInsensitive]) == nil,
                cleaned.range(of: #"^ExportPart-\d+$"#, options: [.regularExpression, .caseInsensitive]) == nil
            {
                return cleaned
            }
        }
        let stem = sanitizeSegment(stripNotionUUID(zipURL.deletingPathExtension().lastPathComponent))
        let isGenericExportName =
            stem.isEmpty
            || stem.range(of: #"^Export-[0-9a-f-]+$"#, options: [.regularExpression, .caseInsensitive]) != nil
            || stem.range(of: #"^Roam-Export-\d+$"#, options: [.regularExpression, .caseInsensitive]) != nil
        if !isGenericExportName {
            return stem
        }
        switch source {
        case .notion: return "Notion Import"
        case .roam: return "Roam Import"
        case .logseq: return "Logseq Import"
        case .generic: return "Imported Notes"
        }
    }

    private static func uniqueDirectoryURL(named baseName: String, in parent: URL) -> URL {
        let fm = FileManager.default
        let first = parent.appendingPathComponent(baseName, isDirectory: true)
        if !fm.fileExists(atPath: first.path) { return first }
        var index = 2
        while true {
            let candidate = parent.appendingPathComponent("\(baseName) \(index)", isDirectory: true)
            if !fm.fileExists(atPath: candidate.path) { return candidate }
            index += 1
        }
    }

    private static func uniqueRelativePath(
        dirSegments: [String],
        fileName: String,
        used: inout Set<String>
    ) -> String {
        // One key for the names a Mac volume takes as the same file: composed
        // or decomposed accents, upper or lower case.
        func key(_ path: String) -> String {
            path.precomposedStringWithCanonicalMapping.folding(options: .caseInsensitive, locale: nil)
        }
        let dirPrefix = dirSegments.isEmpty ? "" : dirSegments.joined(separator: "/") + "/"
        let initial = dirPrefix + fileName
        if used.insert(key(initial)).inserted {
            return initial
        }
        let ext = (fileName as NSString).pathExtension
        let stem = ext.isEmpty ? fileName : (fileName as NSString).deletingPathExtension
        var index = 2
        while true {
            let numbered = ext.isEmpty ? "\(stem) \(index)" : "\(stem) \(index).\(ext)"
            let candidate = dirPrefix + numbered
            if used.insert(key(candidate)).inserted {
                return candidate
            }
            index += 1
        }
    }

    private static func normalizedLookupPath(_ path: String) -> String {
        path.replacingOccurrences(of: "\\", with: "/")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            .precomposedStringWithCanonicalMapping
            .lowercased()
    }

    private static func resolveRelativeRawPath(_ href: String, baseDirectory: String) -> String {
        var components: [String] = baseDirectory.isEmpty ? [] : baseDirectory.split(separator: "/").map(String.init)
        for seg in href.split(separator: "/").map(String.init) {
            if seg == "." || seg.isEmpty { continue }
            if seg == ".." {
                if !components.isEmpty { components.removeLast() }
            } else {
                components.append(seg)
            }
        }
        return components.joined(separator: "/")
    }

    private static func decodeUTF8(_ data: Data) -> String {
        // swiftlint:disable:next optional_data_string_conversion
        String(data: data, encoding: .utf8) ?? NoteText.decode(data) ?? String(decoding: data, as: UTF8.self)
    }

    // MARK: - Regex Helpers

    private static func firstRegexMatch(
        in text: String,
        pattern: String,
        options: NSRegularExpression.Options = []
    ) -> NSTextCheckingResult? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return nil }
        return regex.firstMatch(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text))
    }

    private static func replaceRegex(
        in text: String,
        pattern: String,
        options: NSRegularExpression.Options = [],
        replacement: (NSTextCheckingResult, String) -> String
    ) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return text }
        let matches = regex.matches(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text))
        guard !matches.isEmpty else { return text }
        var output = ""
        var cursor = text.startIndex
        for match in matches {
            guard let fullRange = Range(match.range, in: text) else { continue }
            output += text[cursor..<fullRange.lowerBound]
            output += replacement(match, text)
            cursor = fullRange.upperBound
        }
        output += text[cursor..<text.endIndex]
        return output
    }

    // MARK: - Pure-Swift Sandboxed ZIP Reader

    static func extractEntriesRecursively(from data: Data, depth: Int, budget: inout UnpackBudget) throws -> [RawZipEntry] {
        let entries = try readZipEntries(from: data, budget: &budget)
        let filtered = entries.filter { entry in
            !entry.path.hasPrefix("__MACOSX/")
                && !entry.path.hasSuffix("/.DS_Store")
                && entry.path != ".DS_Store"
                && !((entry.path as NSString).lastPathComponent.hasPrefix("._"))
        }
        let nestedZips = filtered.filter { $0.path.lowercased().hasSuffix(".zip") }
        if depth < maxNestedZipDepth, !nestedZips.isEmpty, nestedZips.count == filtered.count {
            var merged: [RawZipEntry] = []
            for zipEntry in nestedZips {
                // Only what is imported counts: a nested ZIP gives back its own
                // size, or a large Notion export would be counted twice.
                budget.bytes += zipEntry.data.count
                let inner = try extractEntriesRecursively(from: zipEntry.data, depth: depth + 1, budget: &budget)
                merged.append(contentsOf: inner)
            }
            return merged
        }
        return filtered
    }

    static func readZipEntries(from data: Data, budget: inout UnpackBudget) throws -> [RawZipEntry] {
        let count = data.count
        guard count >= 22 else { throw ArchiveImportError.invalidArchive }

        // Locate End of Central Directory (0x06054b50)
        let minOffset = max(0, count - 65_557)
        var eocdOffset: Int?
        var scan = count - 22
        while scan >= minOffset {
            if readUInt32LE(data, at: scan) == 0x0605_4b50 {
                eocdOffset = scan
                break
            }
            scan -= 1
        }
        guard let eocd = eocdOffset else { throw ArchiveImportError.invalidArchive }

        var entryCount = Int(readUInt16LE(data, at: eocd + 10))
        var cdOffset = Int(readUInt32LE(data, at: eocd + 16))

        // Support ZIP64 EOCD when standard fields overflow to 0xFFFF / 0xFFFFFFFF.
        if entryCount == 0xFFFF || cdOffset == Int(UInt32.max), eocd >= 20 {
            let locatorOffset = eocd - 20
            if readUInt32LE(data, at: locatorOffset) == 0x0706_4b50 {
                let zip64Offset = try checkedInt(readUInt64LE(data, at: locatorOffset + 8))
                if zip64Offset <= count - 56,
                    readUInt32LE(data, at: zip64Offset) == 0x0606_4b50
                {
                    entryCount = try checkedInt(readUInt64LE(data, at: zip64Offset + 32))
                    cdOffset = try checkedInt(readUInt64LE(data, at: zip64Offset + 48))
                }
            }
        }

        guard entryCount <= budget.entries else { throw ArchiveImportError.archiveTooLarge }
        budget.entries -= entryCount
        guard cdOffset <= count else { throw ArchiveImportError.invalidArchive }

        var results: [RawZipEntry] = []
        var pos = cdOffset

        for _ in 0..<entryCount {
            guard pos + 46 <= count, readUInt32LE(data, at: pos) == 0x0201_4b50 else {
                throw ArchiveImportError.invalidArchive
            }
            let namesAreUTF8 = readUInt16LE(data, at: pos + 8) & 0x0800 != 0
            let method = readUInt16LE(data, at: pos + 10)
            let dosTime = readUInt16LE(data, at: pos + 12)
            let dosDate = readUInt16LE(data, at: pos + 14)
            var compSize = UInt64(readUInt32LE(data, at: pos + 20))
            var uncompSize = UInt64(readUInt32LE(data, at: pos + 24))
            let nameLen = Int(readUInt16LE(data, at: pos + 28))
            let extraLen = Int(readUInt16LE(data, at: pos + 30))
            let commentLen = Int(readUInt16LE(data, at: pos + 32))
            var localOffset = UInt64(readUInt32LE(data, at: pos + 42))

            let nameStart = pos + 46
            let extraStart = nameStart + nameLen
            let nextPos = extraStart + extraLen + commentLen
            guard nextPos <= count else { throw ArchiveImportError.invalidArchive }

            let extraRange = extraStart..<(extraStart + extraLen)
            let modifiedAt = parseExtendedTimestamp(in: data, range: extraRange) ?? decodeDOSTimestamp(date: dosDate, time: dosTime)

            // Parse ZIP64 extra field (header ID 0x0001) when sizes or offsets overflow.
            if compSize == UInt64(UInt32.max) || uncompSize == UInt64(UInt32.max) || localOffset == UInt64(UInt32.max) {
                parseZip64Extra(
                    in: data,
                    range: extraRange,
                    uncompSize: &uncompSize,
                    compSize: &compSize,
                    localOffset: &localOffset)
            }

            let rawNameData = data.subdata(in: nameStart..<(nameStart + nameLen))
            let rawName = decodeEntryName(rawNameData, flaggedUTF8: namesAreUTF8)
            pos = nextPos

            if rawName.isEmpty || rawName.hasSuffix("/") { continue }
            guard let safePath = sanitizedZipEntryPath(rawName) else { continue }

            let lOffset = try checkedInt(localOffset)
            guard lOffset <= count - 30, readUInt32LE(data, at: lOffset) == 0x0403_4b50 else {
                throw ArchiveImportError.invalidArchive
            }
            let localNameLen = Int(readUInt16LE(data, at: lOffset + 26))
            let localExtraLen = Int(readUInt16LE(data, at: lOffset + 28))
            let dataStart = lOffset + 30 + localNameLen + localExtraLen
            let storedSize = try checkedInt(compSize)
            guard dataStart <= count, storedSize <= count - dataStart else { throw ArchiveImportError.invalidArchive }
            let dataEnd = dataStart + storedSize

            let compressedSlice = data.subdata(in: dataStart..<dataEnd)
            let entryData: Data
            switch method {
            case 0:
                entryData = compressedSlice
            case 8:
                entryData = try inflateRawDeflate(compressedSlice, maxOutputBytes: budget.bytes)
            default:
                throw ArchiveImportError.unsupportedCompression(method)
            }

            guard entryData.count <= budget.bytes else {
                throw ArchiveImportError.archiveTooLarge
            }
            budget.bytes -= entryData.count
            results.append(RawZipEntry(path: safePath, data: entryData, modifiedAt: modifiedAt))
        }

        return results
    }

    private static func checkedInt(_ value: UInt64) throws -> Int {
        guard let number = Int(exactly: value) else { throw ArchiveImportError.invalidArchive }
        return number
    }

    /// Chinese Windows tools write names in GBK without setting the UTF-8 flag.
    private static func decodeEntryName(_ bytes: Data, flaggedUTF8: Bool) -> String {
        if let name = String(data: bytes, encoding: .utf8) { return name }
        let gb18030 = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        if !flaggedUTF8, let name = String(data: bytes, encoding: String.Encoding(rawValue: gb18030)) { return name }
        return String(data: bytes, encoding: .isoLatin1) ?? ""
    }

    private static func parseExtendedTimestamp(in data: Data, range: Range<Int>) -> Date? {
        var cursor = range.lowerBound
        while cursor + 4 <= range.upperBound {
            let headerID = readUInt16LE(data, at: cursor)
            let size = Int(readUInt16LE(data, at: cursor + 2))
            cursor += 4
            guard cursor + size <= range.upperBound else { break }
            if headerID == 0x5455, size >= 5 {
                let flags = data[cursor]
                if flags & 0x01 != 0 {
                    let unixSeconds = Int32(bitPattern: readUInt32LE(data, at: cursor + 1))
                    if unixSeconds > 0 {
                        return Date(timeIntervalSince1970: TimeInterval(unixSeconds))
                    }
                }
            }
            cursor += size
        }
        return nil
    }

    private static func decodeDOSTimestamp(date: UInt16, time: UInt16) -> Date? {
        guard date != 0 else { return nil }
        let year = Int((date >> 9) & 0x7F) + 1980
        let month = Int((date >> 5) & 0x0F)
        let day = Int(date & 0x1F)
        let hour = Int((time >> 11) & 0x1F)
        let minute = Int((time >> 5) & 0x3F)
        let second = Int(time & 0x1F) * 2
        guard (1...12).contains(month), (1...31).contains(day), hour < 24, minute < 60, second < 60 else {
            return nil
        }
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        components.second = second
        return Calendar(identifier: .gregorian).date(from: components)
    }

    private static func parseZip64Extra(
        in data: Data,
        range: Range<Int>,
        uncompSize: inout UInt64,
        compSize: inout UInt64,
        localOffset: inout UInt64
    ) {
        var cursor = range.lowerBound
        while cursor + 4 <= range.upperBound {
            let headerID = readUInt16LE(data, at: cursor)
            let size = Int(readUInt16LE(data, at: cursor + 2))
            cursor += 4
            guard cursor + size <= range.upperBound else { break }
            if headerID == 0x0001 {
                var fieldPos = cursor
                if uncompSize == UInt64(UInt32.max), fieldPos + 8 <= cursor + size {
                    uncompSize = readUInt64LE(data, at: fieldPos)
                    fieldPos += 8
                }
                if compSize == UInt64(UInt32.max), fieldPos + 8 <= cursor + size {
                    compSize = readUInt64LE(data, at: fieldPos)
                    fieldPos += 8
                }
                if localOffset == UInt64(UInt32.max), fieldPos + 8 <= cursor + size {
                    localOffset = readUInt64LE(data, at: fieldPos)
                }
                break
            }
            cursor += size
        }
    }

    private static func sanitizedZipEntryPath(_ raw: String) -> String? {
        let normalized = raw.replacingOccurrences(of: "\\", with: "/")
        guard !normalized.contains("\0") else { return nil }
        let parts = normalized.split(separator: "/").map(String.init)
        guard !parts.isEmpty else { return nil }
        for part in parts {
            if part == ".." || part == "." { return nil }
        }
        return parts.joined(separator: "/")
    }

    private static func inflateRawDeflate(_ compressed: Data, maxOutputBytes: Int) throws -> Data {
        if compressed.isEmpty { return Data() }
        let dummyDst = UnsafeMutablePointer<UInt8>.allocate(capacity: 1)
        let dummySrc = UnsafeMutablePointer<UInt8>.allocate(capacity: 1)
        defer {
            dummyDst.deallocate()
            dummySrc.deallocate()
        }
        var stream = compression_stream(
            dst_ptr: dummyDst,
            dst_size: 0,
            src_ptr: UnsafePointer(dummySrc),
            src_size: 0,
            state: nil)
        guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            throw ArchiveImportError.failedToDecompress
        }
        defer { compression_stream_destroy(&stream) }

        let chunkSize = 65_536
        let outBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: chunkSize)
        defer { outBuffer.deallocate() }

        var output = Data()
        try compressed.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.bindMemory(to: UInt8.self).baseAddress else { return }
            stream.src_ptr = base
            stream.src_size = compressed.count

            while true {
                stream.dst_ptr = outBuffer
                stream.dst_size = chunkSize
                let status = compression_stream_process(&stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                let produced = chunkSize - stream.dst_size
                if produced > 0 {
                    guard output.count + produced <= maxOutputBytes else {
                        throw ArchiveImportError.archiveTooLarge
                    }
                    output.append(outBuffer, count: produced)
                }
                if status == COMPRESSION_STATUS_END {
                    break
                }
                if status != COMPRESSION_STATUS_OK {
                    throw ArchiveImportError.failedToDecompress
                }
            }
        }
        return output
    }

    private static func readUInt16LE(_ data: Data, at offset: Int) -> UInt16 {
        UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private static func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }

    private static func readUInt64LE(_ data: Data, at offset: Int) -> UInt64 {
        let low = UInt64(readUInt32LE(data, at: offset))
        let high = UInt64(readUInt32LE(data, at: offset + 4))
        return low | (high << 32)
    }

    struct ImportSelection {
        let archives: [URL]
        let directories: [URL]
        let others: [URL]
    }

    /// Splits a mixed open-panel pick into export archives (`.zip`, `.bear2bk`,
    /// `.textpack`), directories (including `.textbundle` packages), and
    /// individual files.
    static func partitionImportSelection(_ urls: [URL]) -> ImportSelection {
        var archives: [URL] = []
        var directories: [URL] = []
        var others: [URL] = []
        let fm = FileManager.default
        for url in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                directories.append(url)
            } else if archiveExtensions.contains(url.pathExtension.lowercased()) {
                archives.append(url)
            } else {
                others.append(url)
            }
        }
        return ImportSelection(archives: archives, directories: directories, others: others)
    }

    @MainActor
    static func summaryToast(for results: [ArchiveImportResult], failedCount: Int) -> (message: String, style: ToastStyle) {
        let notes = results.reduce(0) { $0 + $1.noteCount }
        if failedCount > 0 {
            return (String(format: I18n.str("Imported %d notes, but some ZIP archives could not be imported"), notes), .failure)
        }
        let assets = results.reduce(0) { $0 + $1.imageCount + $1.attachmentCount }
        if assets > 0 {
            return (String(format: I18n.str("Imported %d notes and %d attachments"), notes, assets), .success)
        }
        return (String(format: I18n.str("Imported %d notes"), notes), .success)
    }
}
