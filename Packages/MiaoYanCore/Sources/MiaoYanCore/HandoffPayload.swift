import Foundation

/// Cross-device Apple Handoff (`NSUserActivity`) payload shared between Mac,
/// iPhone, and iPad so opening or editing a Markdown note on one device offers
/// the exact note and body line on the other.
public struct HandoffPayload: Equatable, Sendable {
    public static let activityType = "com.tw93.miaoyan.reading"

    public static let relativePathKey = "relativePath"
    public static let titleKey = "title"
    public static let bodyLineKey = "bodyLine"
    public static let isEditingKey = "isEditing"

    public let relativePath: String
    public let title: String
    public let bodyLine: Int
    public let isEditing: Bool

    public init(relativePath: String, title: String, bodyLine: Int = 0, isEditing: Bool = false) {
        self.relativePath = relativePath
        self.title = title
        self.bodyLine = max(0, bodyLine)
        self.isEditing = isEditing
    }

    public init?(userInfo: [AnyHashable: Any]?) {
        guard let userInfo else { return nil }
        let rawPath = (userInfo[Self.relativePathKey] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let rawTitle = (userInfo[Self.titleKey] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawPath.isEmpty || !rawTitle.isEmpty else { return nil }
        if !rawPath.isEmpty, !Self.isSafeRelativePath(rawPath) {
            return nil
        }
        let line = (userInfo[Self.bodyLineKey] as? NSNumber)?.intValue ?? (userInfo[Self.bodyLineKey] as? Int) ?? 0
        let editing = (userInfo[Self.isEditingKey] as? NSNumber)?.boolValue ?? (userInfo[Self.isEditingKey] as? Bool) ?? false
        self.init(relativePath: rawPath, title: rawTitle, bodyLine: line, isEditing: editing)
    }

    public var userInfo: [AnyHashable: Any] {
        [
            Self.relativePathKey: relativePath,
            Self.titleKey: title,
            Self.bodyLineKey: bodyLine,
            Self.isEditingKey: isEditing,
        ]
    }

    /// Computes a clean relative path under `rootURL` (`"Work/Plan.md"` or `"Plan.md"`),
    /// unwrapping `.Name.md.icloud` placeholders and rejecting paths outside `rootURL`.
    public static func relativePath(of noteURL: URL, under rootURL: URL?) -> String? {
        guard let rootURL else { return nil }
        let rootResolved = rootURL.resolvingSymlinksInPath().standardizedFileURL.path
        let prefix = rootResolved.hasSuffix("/") ? rootResolved : rootResolved + "/"
        let parentResolved = noteURL.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path
        var fileName = noteURL.lastPathComponent
        if fileName.hasPrefix("."), fileName.lowercased().hasSuffix(".icloud") {
            fileName = String(fileName.dropFirst().dropLast(".icloud".count))
        }
        let fullResolved = (parentResolved.hasSuffix("/") ? parentResolved : parentResolved + "/") + fileName
        guard fullResolved.hasPrefix(prefix) else { return nil }
        let relative = String(fullResolved.dropFirst(prefix.count))
        return isSafeRelativePath(relative) ? relative : nil
    }

    /// Resolves `relativePath` safely inside `rootURL`, returning `nil` if traversal
    /// is attempted or neither the file nor its `.icloud` placeholder exists.
    public static func resolveNoteURL(relativePath: String, under rootURL: URL) -> URL? {
        guard isSafeRelativePath(relativePath) else { return nil }
        let rootResolved = rootURL.resolvingSymlinksInPath().standardizedFileURL
        let candidate = rootResolved.appendingPathComponent(relativePath).standardizedFileURL
        let rootPrefix = rootResolved.path.hasSuffix("/") ? rootResolved.path : rootResolved.path + "/"
        guard candidate.path.hasPrefix(rootPrefix) else { return nil }
        let fm = FileManager.default
        if fm.fileExists(atPath: candidate.path) {
            return candidate
        }
        let placeholder = candidate.deletingLastPathComponent()
            .appendingPathComponent(".\(candidate.lastPathComponent).icloud")
        if fm.fileExists(atPath: placeholder.path) {
            return candidate
        }
        return nil
    }

    public static func isSafeRelativePath(_ path: String) -> Bool {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.hasPrefix("~"), !path.contains("\0") else {
            return false
        }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        for part in parts {
            if part.isEmpty || part == "." || part == ".." {
                return false
            }
        }
        return true
    }
}
