import Cocoa
import Foundation

extension Notification.Name {
    static let splitViewModeChanged = Notification.Name("SplitViewModeChanged")
    static let alwaysOnTopChanged = Notification.Name("alwaysOnTopChanged")
}
// MARK: - App Identifier
enum AppIdentifier {
    static let bundleID: String = Bundle.main.bundleIdentifier ?? "com.tw93.miaoyan"
    static let legacyBundleID: String = "com.tw93.miaoyan"

    // xattr keys (follow bundleID, with legacy fallback for reading)
    static var pinKey: String { "\(bundleID).pin" }
    static var legacyPinKey: String { "\(legacyBundleID).pin" }
    static var cursorKey: String { "\(bundleID).cursor" }
    static var legacyCursorKey: String { "\(legacyBundleID).cursor" }
    static let removedFromTrashKey = "\(legacyBundleID).removedFromTrash"

    // NSAttributedString.Key (image metadata in attributed strings)
    static var imagePathKey: String { "\(bundleID).image.path" }
    static var imageURLKey: String { "\(bundleID).image.url" }
    static var imageTitleKey: String { "\(bundleID).image.title" }

    // NSAttributedString.Key (internal, fixed identifiers)
    static let codeBlockKey = "\(legacyBundleID).code.block"
    static let codeLanguageKey = "\(legacyBundleID).code.language"

}

enum StorageLocationValidator {
    static func validateWritableDirectory(_ url: URL) throws {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw StorageLocationValidationError.notDirectory
        }

        do {
            _ = try fm.contentsOfDirectory(
                at: url,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )
        } catch {
            throw StorageLocationValidationError.cannotRead
        }

        let checkURL = url.appendingPathComponent(".miaoyan-folder-check-\(UUID().uuidString)", isDirectory: false)
        do {
            try Data("MiaoYan folder check\n".utf8).write(to: checkURL, options: .atomic)
            try fm.removeItem(at: checkURL)
        } catch {
            try? fm.removeItem(at: checkURL)
            throw StorageLocationValidationError.cannotWrite
        }
    }
}

enum StorageLocationValidationError: Error {
    case notDirectory
    case cannotRead
    case cannotWrite

    @MainActor
    var localizedMessage: String {
        switch self {
        case .notDirectory:
            return I18n.str("Selected storage folder is not a folder.")
        case .cannotRead:
            return I18n.str("MiaoYan cannot read this folder. If it is on a cloud drive, open that drive's app and make sure the folder shows in Finder.")
        case .cannotWrite:
            return I18n.str("MiaoYan cannot write to this folder. Choose a writable folder or enable offline access in the cloud drive app.")
        }
    }
}

@MainActor
public enum UserDefaultsManagement {
    typealias Color = NSColor
    typealias Image = NSImage
    typealias Font = NSFont
    static var DefaultFontSize = 16
    static var DefaultPreviewFontSize = 16
    static var DefaultPresentationFontSize = 24
    static let FullWidthValue = "Full Width"
    static var DefaultFontColor = Color(red: 0.38, green: 0.38, blue: 0.38, alpha: 1.00)
    static var DefaultBgColor = Color.white
    static var linkColor = Color(red: 0.23, green: 0.23, blue: 0.23, alpha: 1.00)
    static var fullScreen = false
    static var isWillFullScreen = false
    static var editorLineSpacing = 3.0
    static var editorLineHeight = 1.3
    /// Tracking as a share of the font size, the same figure the preview uses
    /// in typography.css. The fixed 0.5pt and 0.6pt it replaces, and the
    /// preview's 0.04em, were tuned in 2022 around LXGW WenKai, a tight face;
    /// on PingFang, and on Latin in any face, they spread the text apart.
    static let letterSpacingEm = 0.02
    static var editorLetterSpacing: Double { Double(fontSize) * letterSpacingEm }
    static var titleFontSize = 20
    static var emptyEditTitleFontSize = 14
    static var nameFontSize = 14
    static var searchFontSize = 12
    /// The list's dates; the interface floor is 12pt (AGENTS.md).
    static var dateFontSize = 12
    static var marginSize = 24
    static var realSidebarSize = 138
    static var sidebarSize = 280
    static var isOnExport = false
    static var isOnExportPPT = false
    static var isOnExportHtml = false
    private enum Constants {
        static let AppearanceTypeKey = "appearanceType"
        static let BgColorKey = "bgColorKeyed"

        static let CodeFontNameKey = "codeFont"
        static let FontSizeKey = "fontsize"
        static let FontColorKey = "fontColorKeyed"
        static let ImagesWidthKey = "imagesWidthKey"
        static let DefaultLanguageKey = "defaultLanguage"
        static let DefaultPicUpload = "defaultPicUpload"
        static let LastSelectedPath = "lastSelectedPath"
        static let LastProject = "lastProject"
        static let LastProjectPath = "lastProjectPath"
        static let SidebarRowsIncludeBrand = "sidebarRowsIncludeBrand"
        static let MarkdownPreviewCSS = "markdownPreviewCSS"
        static let PreviewFontSize = "previewFontSize"
        static let PresentationFontSize = "presentationFontSize"
        static let ProjectsKey = "projects"
        static let SortBy = "sortBy"
        static let StoragePathKey = "storageUrl"
        static let FontName = "fontName"
        static let WindowFontName = "windowFontName"
        static let PreviewFontName = "previewFontName"
        static let IsFirstLaunch = "isFirstLaunch"
        static let SortDirection = "sortDirection"
        static let IsSingleMode = "isSingleMode"
        static let SingleModePath = "singleModePath"
        static let SingleModeBookmark = "singleModeBookmark"
        static let SingleModeAccessBookmark = "singleModeAccessBookmark"
        static let RecentSingleModeLocations = "recentSingleModeLocations"
        static let OpenedFolderBookmarks = "openedFolderBookmarks"
        static let PreviewWidth = "previewWidth"
        static let CentersText = "centersText"
        static let ChecksSpelling = "checksSpelling"
        static let ChecksGrammar = "checksGrammar"
        static let CorrectsSpelling = "correctsSpelling"
        static let PreviewLocation = "previewLocation"
        static let EditorLineBreak = "editorLineBreak"
        static let ButtonShow = "buttonShow"
        static let NotesTableScrollPosition = "notesTableScrollPosition"
        static let AlwaysOnTop = "alwaysOnTop"
        static let HasShownImagePreviewTip = "hasShownImagePreviewTip"
        static let SplitViewMode = "splitViewMode"
        static let EditorContentSplitPosition = "editorContentSplitPosition"
        static let EditorModeKey = "editorMode"
    }

    /// The stored choice, even when that face is not installed right now. A
    /// font manager that activates late or a font the user has yet to install
    /// used to get the choice overwritten with the default for good; renderers
    /// fall back on their own, and the choice takes effect once the face
    /// appears.
    private static func resolvedFontName(forKey key: String) -> String {
        if let stored = UserDefaults.standard.string(forKey: key)?.trimmingCharacters(in: .whitespacesAndNewlines),
            !stored.isEmpty
        {
            return stored
        }

        let defaultFont =
            key == Constants.CodeFontNameKey ? FontConfiguration.defaultCodeFont : FontConfiguration.firstRunTextFont()
        UserDefaults.standard.set(defaultFont, forKey: key)
        return defaultFont
    }

    static var appearanceType: AppearanceType {
        get {
            if let result = UserDefaults.standard.object(forKey: Constants.AppearanceTypeKey) as? Int {
                return AppearanceType(rawValue: result)!
            }
            return AppearanceType.System
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: Constants.AppearanceTypeKey)
        }
    }
    static var lastProject: Int {
        get {
            UserDefaults.standard.object(forKey: Constants.LastProject) as? Int ?? 0
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Constants.LastProject)
        }
    }

    /// The folder selected in the sidebar, by path: a row number points at a
    /// different folder once others are expanded, added or removed. Nil for
    /// rows that are not folders (All Notes, Trash), which keep lastProject.
    static var lastProjectPath: String? {
        get {
            UserDefaults.standard.string(forKey: Constants.LastProjectPath)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Constants.LastProjectPath)
        }
    }
    /// V4.5.0 kept only a row number, counted with All Notes at row 0. The
    /// brand row now sits above All Notes, so such a number would reopen the
    /// folder above the one that was left. Runs once; a folder saved by path
    /// needs no shift, and row 0 already falls back to All Notes.
    static func migrateLegacySidebarRow(_ defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey: Constants.SidebarRowsIncludeBrand) else { return }
        defaults.set(true, forKey: Constants.SidebarRowsIncludeBrand)
        guard defaults.string(forKey: Constants.LastProjectPath) == nil,
            let row = defaults.object(forKey: Constants.LastProject) as? Int, row > 0
        else { return }
        defaults.set(row + 1, forKey: Constants.LastProject)
    }

    static var defaultLanguage: Int {
        get {
            if let dl = UserDefaults.standard.object(forKey: Constants.DefaultLanguageKey) as? Int {
                return dl
            }
            return LanguageType.systemDefault.rawValue
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Constants.DefaultLanguageKey)
        }
    }
    static var defaultPicUpload: String {
        get {
            if let dl = UserDefaults.standard.object(forKey: Constants.DefaultPicUpload) as? String {
                return dl
            }
            return "None"
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Constants.DefaultPicUpload)
        }
    }
    /// Line breaks follow CommonMark for a new install, so one Return in a
    /// paragraph reads as a space and a blank line starts the next one, as
    /// on GitHub; an install that ran before keeps breaking on every Return,
    /// the default it has always had (maintainer 2026-11-21). Runs once, at
    /// launch, before anything else is stored: `stored` is the preferences
    /// domain as it was then, and any key in it besides the old-domain
    /// migration's own mark says the app ran here before.
    static func settleLineBreakDefault(in defaults: UserDefaults = .standard, stored: [String: Any]?) {
        guard defaults.object(forKey: Constants.EditorLineBreak) == nil else { return }
        let ranBefore = (stored ?? [:]).keys.contains { $0 != AppDelegate.legacyMigrationKey }
        defaults.set(ranBefore ? "MiaoYan" : "Github", forKey: Constants.EditorLineBreak)
    }

    static var editorLineBreak: String {
        get {
            if let dl = UserDefaults.standard.object(forKey: Constants.EditorLineBreak) as? String {
                return dl
            }
            return "MiaoYan"
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Constants.EditorLineBreak)
        }
    }
    static var buttonShow: String {
        get {
            if let dl = UserDefaults.standard.object(forKey: Constants.ButtonShow) as? String {
                return dl
            }
            return "Always"
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Constants.ButtonShow)
        }
    }

    static var alwaysOnTop: Bool {
        get {
            if let result = UserDefaults.standard.object(forKey: Constants.AlwaysOnTop) as? Bool {
                return result
            }
            return false
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Constants.AlwaysOnTop)
        }
    }

    static var imagePreviewTipShowCount: Int {
        get {
            if let result = UserDefaults.standard.object(forKey: Constants.HasShownImagePreviewTip) as? Int {
                return result
            }
            return 0
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Constants.HasShownImagePreviewTip)
        }
    }

    static var isFirstLaunch: Bool {
        get {
            if let result = UserDefaults.standard.object(forKey: Constants.IsFirstLaunch) as? Bool {
                return result
            }
            return true
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Constants.IsFirstLaunch)
        }
    }

    static var hasCreatedInitContent: Bool {
        get { UserDefaults.standard.bool(forKey: "hasCreatedInitContent") }
        set { UserDefaults.standard.set(newValue, forKey: "hasCreatedInitContent") }
    }

    static var hasFixedInitialization: Bool {
        get {
            return UserDefaults.standard.bool(forKey: "hasFixedInitialization")
        }
        set {
            UserDefaults.standard.set(newValue, forKey: "hasFixedInitialization")
        }
    }

    static var hasMigratedFontDefaults: Bool {
        get { UserDefaults.standard.bool(forKey: "hasMigratedFontDefaults_v2") }
        set { UserDefaults.standard.set(newValue, forKey: "hasMigratedFontDefaults_v2") }
    }

    static var hasMigratedCodeFontDefault: Bool {
        get { UserDefaults.standard.bool(forKey: "hasMigratedCodeFontDefault_v1") }
        set { UserDefaults.standard.set(newValue, forKey: "hasMigratedCodeFontDefault_v1") }
    }

    static var hasMigratedCodeFontToText: Bool {
        get { UserDefaults.standard.bool(forKey: "hasMigratedCodeFontToText_v1") }
        set { UserDefaults.standard.set(newValue, forKey: "hasMigratedCodeFontToText_v1") }
    }

    static func migrateFontDefaultsIfNeeded() {
        // A stored text face is left exactly as it is, whatever version wrote
        // it; a TsangerJinKai02 that is not installed already renders in the
        // system face. Only the code font moves off it, to following the text
        // font, which renders the same.
        if !UserDefaults.standard.bool(forKey: "hasMigratedSystemFonts_v1") {
            if UserDefaults.standard.string(forKey: Constants.CodeFontNameKey) == "TsangerJinKai02-W04" {
                UserDefaults.standard.set(FontConfiguration.defaultCodeFont, forKey: Constants.CodeFontNameKey)
            }
            UserDefaults.standard.set(true, forKey: "hasMigratedSystemFonts_v1")
        }
        if !hasMigratedCodeFontDefault {
            hasMigratedCodeFontDefault = true
            let storedCode = UserDefaults.standard.string(forKey: Constants.CodeFontNameKey) ?? ""
            if storedCode.isEmpty || storedCode == "TsangerJinKai02-W04" {
                UserDefaults.standard.set(FontConfiguration.defaultCodeFont, forKey: Constants.CodeFontNameKey)
            }
        }
        // Menlo was the shipped default, and the migration above wrote it into
        // almost every install, so a stored Menlo says nothing about a choice.
        if !hasMigratedCodeFontToText {
            hasMigratedCodeFontToText = true
            if UserDefaults.standard.string(forKey: Constants.CodeFontNameKey) == "Menlo" {
                UserDefaults.standard.set(FontConfiguration.followTextFont, forKey: Constants.CodeFontNameKey)
            }
        }

        guard !hasMigratedFontDefaults else { return }
        hasMigratedFontDefaults = true

        if let storedSize = UserDefaults.standard.object(forKey: Constants.FontSizeKey) as? Int, storedSize < 14 {
            UserDefaults.standard.set(DefaultFontSize, forKey: Constants.FontSizeKey)
        }

        if let storedPreviewSize = UserDefaults.standard.object(forKey: Constants.PreviewFontSize) as? Int, storedPreviewSize < 14 {
            UserDefaults.standard.set(DefaultPreviewFontSize, forKey: Constants.PreviewFontSize)
        }
    }

    static var hasShownTOCTip: Bool {
        get {
            return UserDefaults.standard.bool(forKey: "hasShownTOCTip")
        }
        set {
            UserDefaults.standard.set(newValue, forKey: "hasShownTOCTip")
        }
    }

    static var isSingleMode: Bool {
        get {
            if let result = UserDefaults.standard.object(forKey: Constants.IsSingleMode) as? Bool {
                return result
            }
            return false
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Constants.IsSingleMode)
        }
    }
    static var singleModePath: String {
        get {
            if let dl = UserDefaults.standard.object(forKey: Constants.SingleModePath) as? String {
                return dl
            }
            return ""
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Constants.SingleModePath)
        }
    }
    static var singleModeBookmark: Data? {
        get {
            UserDefaults.standard.data(forKey: Constants.SingleModeBookmark)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Constants.SingleModeBookmark)
        }
    }
    static var singleModeAccessBookmark: Data? {
        get {
            UserDefaults.standard.data(forKey: Constants.SingleModeAccessBookmark)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Constants.SingleModeAccessBookmark)
        }
    }

    /// Security-scoped bookmarks of folders the user let the sandboxed build
    /// read, so images beside a file opened from Finder show (#582). Newest
    /// last; `Storage.rememberOpenedFolder` keeps the list short.
    static var openedFolderBookmarks: [Data] {
        get {
            UserDefaults.standard.array(forKey: Constants.OpenedFolderBookmarks) as? [Data] ?? []
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Constants.OpenedFolderBookmarks)
        }
    }

    private static func resolveSecurityScopedURL(
        bookmarkData: Data?,
        bookmarkKey: String,
        context: String,
        resolveSymlinks: Bool = true
    ) -> URL? {
        guard let bookmarkData else {
            return nil
        }

        var isStale = false
        do {
            let url = try URL(
                resolvingBookmarkData: bookmarkData,
                options: .withSecurityScope,
                relativeTo: nil,
                bookmarkDataIsStale: &isStale)
            if isStale {
                let started = url.startAccessingSecurityScopedResource()
                defer { if started { url.stopAccessingSecurityScopedResource() } }
                do {
                    let newBookmark = try url.bookmarkData(
                        options: .withSecurityScope,
                        includingResourceValuesForKeys: nil,
                        relativeTo: nil)
                    UserDefaults.standard.set(newBookmark, forKey: bookmarkKey)
                } catch {
                    AppDelegate.trackError(error, context: "\(context).refreshStaleBookmark")
                }
            }
            return resolveSymlinks ? url.resolvingSymlinksInPath() : url
        } catch {
            AppDelegate.trackError(error, context: "\(context).resolveBookmark")
        }

        return nil
    }

    static var singleModeURL: URL? {
        if let url = resolveSecurityScopedURL(
            bookmarkData: singleModeBookmark,
            bookmarkKey: Constants.SingleModeBookmark,
            context: "UserDefaultsManagement.singleModeURL"
        ) {
            return url
        }

        guard !singleModePath.isEmpty else {
            return nil
        }

        return URL(fileURLWithPath: singleModePath).resolvingSymlinksInPath()
    }

    static var singleModeScopeURL: URL? {
        if let url = resolveSecurityScopedURL(
            bookmarkData: singleModeAccessBookmark,
            bookmarkKey: Constants.SingleModeAccessBookmark,
            context: "UserDefaultsManagement.singleModeScopeURL",
            resolveSymlinks: false
        ) {
            return url
        }

        guard let resolvedURL = singleModeURL else {
            return nil
        }

        let accessURL = FileManager.default.directoryExists(atUrl: resolvedURL) ? resolvedURL : resolvedURL.deletingLastPathComponent()

        do {
            singleModeAccessBookmark = try accessURL.bookmarkData(
                options: .withSecurityScope,
                includingResourceValuesForKeys: nil,
                relativeTo: nil)
            return accessURL
        } catch {
            AppDelegate.trackError(error, context: "UserDefaultsManagement.singleModeScopeURL.createAccessBookmark")
            return resolvedURL
        }
    }

    static func beginSingleMode(for url: URL) {
        let started = url.startAccessingSecurityScopedResource()
        defer { if started { url.stopAccessingSecurityScopedResource() } }
        let resolvedURL = url.resolvingSymlinksInPath()
        let bookmarkURL = url
        let accessBookmarkURL =
            FileManager.default.directoryExists(atUrl: bookmarkURL)
            ? bookmarkURL
            : bookmarkURL.deletingLastPathComponent()
        singleModePath = resolvedURL.path
        isSingleMode = true

        do {
            singleModeBookmark = try bookmarkURL.bookmarkData(
                options: .withSecurityScope,
                includingResourceValuesForKeys: nil,
                relativeTo: nil)
        } catch {
            singleModeBookmark = nil
            AppDelegate.trackError(error, context: "UserDefaultsManagement.beginSingleMode.bookmarkData")
        }

        do {
            singleModeAccessBookmark = try accessBookmarkURL.bookmarkData(
                options: .withSecurityScope,
                includingResourceValuesForKeys: nil,
                relativeTo: nil)
        } catch {
            singleModeAccessBookmark = nil
            AppDelegate.trackError(error, context: "UserDefaultsManagement.beginSingleMode.accessBookmarkData")
        }

        let existingBookmark = recentSingleLocations.first(where: { $0.path == resolvedURL.path })?.bookmark
        recordRecentSingleLocation(resolvedURL, bookmark: singleModeBookmark ?? existingBookmark)
    }

    struct RecentSingleLocation: Codable, Equatable {
        let path: String
        let bookmark: Data?
    }

    private static let maxRecentSingleLocations = 8

    static var recentSingleLocations: [RecentSingleLocation] {
        get {
            guard let data = UserDefaults.standard.data(forKey: Constants.RecentSingleModeLocations) else {
                return []
            }
            return (try? JSONDecoder().decode([RecentSingleLocation].self, from: data)) ?? []
        }
        set {
            guard let data = try? JSONEncoder().encode(newValue) else { return }
            UserDefaults.standard.set(data, forKey: Constants.RecentSingleModeLocations)
        }
    }

    static func recordRecentSingleLocation(_ url: URL, bookmark: Data?) {
        let resolved = url.resolvingSymlinksInPath()
        if let libraryPath = storageUrl?.resolvingSymlinksInPath().path, libraryPath == resolved.path {
            return
        }
        var list = recentSingleLocations.filter { $0.path != resolved.path }
        list.insert(RecentSingleLocation(path: resolved.path, bookmark: bookmark), at: 0)
        if list.count > maxRecentSingleLocations {
            list = Array(list.prefix(maxRecentSingleLocations))
        }
        recentSingleLocations = list
    }

    static func resolveRecentSingleLocation(_ entry: RecentSingleLocation) -> URL? {
        if let data = entry.bookmark {
            var isStale = false
            do {
                let url = try URL(
                    resolvingBookmarkData: data,
                    options: .withSecurityScope,
                    relativeTo: nil,
                    bookmarkDataIsStale: &isStale
                )
                let started = url.startAccessingSecurityScopedResource()
                defer { if started { url.stopAccessingSecurityScopedResource() } }
                let resolvedPath = url.resolvingSymlinksInPath().path
                let refreshedBookmark: Data? =
                    isStale
                    ? (try? url.bookmarkData(
                        options: .withSecurityScope,
                        includingResourceValuesForKeys: nil,
                        relativeTo: nil
                    ))
                    : nil
                if refreshedBookmark != nil || resolvedPath != entry.path {
                    var list = recentSingleLocations
                    if let index = list.firstIndex(where: { $0.path == entry.path }) {
                        list[index] = RecentSingleLocation(
                            path: resolvedPath,
                            bookmark: refreshedBookmark ?? entry.bookmark
                        )
                        // Deduplicate if the moved path already existed in the list.
                        var seen = Set<String>()
                        recentSingleLocations = list.filter { seen.insert($0.path).inserted }
                    }
                }
                if FileManager.default.fileExists(atPath: url.path) {
                    return url
                }
            } catch {
                AppDelegate.trackError(error, context: "UserDefaultsManagement.resolveRecentSingleLocation")
            }
        }
        let fallback = URL(fileURLWithPath: entry.path)
        return FileManager.default.fileExists(atPath: fallback.path) ? fallback : nil
    }

    static func clearRecentSingleLocations() {
        recentSingleLocations = []
    }

    static func recordLibrarySelectedURL(_ url: URL) {
        if !isSingleMode {
            lastSelectedURL = url
        }
    }

    static func clearSingleMode() {
        isSingleMode = false
        singleModePath = ""
        singleModeBookmark = nil
        singleModeAccessBookmark = nil
    }
    static var sortDirection: Bool {
        get {
            if let result = UserDefaults.standard.object(forKey: Constants.SortDirection) as? Bool {
                return result
            }
            return true
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Constants.SortDirection)
        }
    }
    static var fontSize: Int {
        get {
            UserDefaults.standard.object(forKey: Constants.FontSizeKey) as? Int ?? DefaultFontSize
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Constants.FontSizeKey)
        }
    }
    static var previewWidth: String {
        get {
            if let result = UserDefaults.standard.object(forKey: Constants.PreviewWidth) as? String {
                return result
            }
            return "1000px"
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Constants.PreviewWidth)
        }
    }
    /// Text Position in Settings: the text stands in the middle of a window
    /// wider than Preview Width instead of at its left edge.
    static var centersText: Bool {
        get { UserDefaults.standard.bool(forKey: Constants.CentersText) }
        set { UserDefaults.standard.set(newValue, forKey: Constants.CentersText) }
    }
    /// Edit > Spelling and Grammar: off until the writer turns one on, and
    /// then kept for the next launch.
    static var checksSpelling: Bool {
        get { UserDefaults.standard.bool(forKey: Constants.ChecksSpelling) }
        set { UserDefaults.standard.set(newValue, forKey: Constants.ChecksSpelling) }
    }
    static var checksGrammar: Bool {
        get { UserDefaults.standard.bool(forKey: Constants.ChecksGrammar) }
        set { UserDefaults.standard.set(newValue, forKey: Constants.ChecksGrammar) }
    }
    static var correctsSpelling: Bool {
        get { UserDefaults.standard.bool(forKey: Constants.CorrectsSpelling) }
        set { UserDefaults.standard.set(newValue, forKey: Constants.CorrectsSpelling) }
    }
    /// How far from its usual place the text starts in a pane this wide: the
    /// one figure behind the editor, the preview's left margin and the
    /// title, so none of them moves when the mode changes.
    static func centeredTextShift(in paneWidth: CGFloat) -> CGFloat {
        guard centersText, previewWidth != FullWidthValue, let column = Double(previewWidth.replacingOccurrences(of: "px", with: "")) else { return 0 }
        return max(0, (paneWidth - CGFloat(column)) / 2)
    }
    static var previewLocation: String {
        get {
            if let result = UserDefaults.standard.object(forKey: Constants.PreviewLocation) as? String {
                return result
            }
            return "Editing"
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Constants.PreviewLocation)
        }
    }
    static var previewFontSize: Int {
        get {
            if let result = UserDefaults.standard.object(forKey: Constants.PreviewFontSize) as? Int {
                return result
            }
            return DefaultPreviewFontSize
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Constants.PreviewFontSize)
        }
    }
    static var presentationFontSize: Int {
        get {
            if let result = UserDefaults.standard.object(forKey: Constants.PresentationFontSize) as? Int {
                return result
            }
            return DefaultPresentationFontSize
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Constants.PresentationFontSize)
        }
    }
    static var fontName: String {
        get { resolvedFontName(forKey: Constants.FontName) }
        set { UserDefaults.standard.set(newValue, forKey: Constants.FontName) }
    }
    static var windowFontName: String {
        get { resolvedFontName(forKey: Constants.WindowFontName) }
        set { UserDefaults.standard.set(newValue, forKey: Constants.WindowFontName) }
    }
    static var previewFontName: String {
        get { resolvedFontName(forKey: Constants.PreviewFontName) }
        set { UserDefaults.standard.set(newValue, forKey: Constants.PreviewFontName) }
    }
    static var codeFontName: String {
        get { resolvedFontName(forKey: Constants.CodeFontNameKey) }
        set { UserDefaults.standard.set(newValue, forKey: Constants.CodeFontNameKey) }
    }
    /// The faces the user has chosen, for noticing when a missing one is
    /// installed.
    static var chosenFontNames: [String] {
        let code = codeFollowsText ? [] : [codeFontName]
        return [fontName, previewFontName, windowFontName] + code
    }
    static var codeFollowsText: Bool {
        codeFontName == FontConfiguration.followTextFont
    }
    static var codeFont: Font! {
        get {
            if codeFollowsText { return noteFont }
            if let font = Font(name: codeFontName, size: CGFloat(fontSize)) {
                return font
            }
            return Font.userFixedPitchFont(ofSize: CGFloat(fontSize)) ?? Font.systemFont(ofSize: CGFloat(fontSize))
        }
        set {
            guard let newValue = newValue else { return }
            codeFontName = newValue.fontName
            fontSize = Int(newValue.pointSize)
        }
    }
    static var noteFont: Font! {
        get {
            return FontConfiguration.editorFont(size: CGFloat(fontSize))
        }
        set {
            guard let newValue = newValue else { return }
            fontName = newValue.fontName
            fontSize = Int(newValue.pointSize)
        }
    }
    static var titleFont: Font! {
        return FontConfiguration.interfaceFont(size: CGFloat(titleFontSize))
    }
    static var emptyEditTitleFont: Font! {
        return FontConfiguration.interfaceFont(size: CGFloat(emptyEditTitleFontSize))
    }
    static var nameFont: Font! {
        return FontConfiguration.interfaceFont(size: CGFloat(nameFontSize))
    }
    static var searchFont: Font! {
        return FontConfiguration.interfaceFont(size: CGFloat(searchFontSize))
    }
    static var dateFont: Font! {
        return FontConfiguration.interfaceFont(size: CGFloat(dateFontSize))
    }
    static var fontColor: Color {
        get {
            if let returnFontColor = UserDefaults.standard.data(forKey: Constants.FontColorKey),
                let color = try? NSKeyedUnarchiver.unarchivedObject(ofClass: Color.self, from: returnFontColor)
            {
                return color
            } else {
                return DefaultFontColor
            }
        }
        set {
            if let data = try? NSKeyedArchiver.archivedData(withRootObject: newValue, requiringSecureCoding: false) {
                UserDefaults.standard.set(data, forKey: Constants.FontColorKey)
            }
        }
    }
    static var bgColor: Color {
        get {
            if let returnBgColor = UserDefaults.standard.data(forKey: Constants.BgColorKey),
                let color = try? NSKeyedUnarchiver.unarchivedObject(ofClass: Color.self, from: returnBgColor)
            {
                return color
            } else {
                return DefaultBgColor
            }
        }
        set {
            if let data = try? NSKeyedArchiver.archivedData(withRootObject: newValue, requiringSecureCoding: false) {
                UserDefaults.standard.set(data, forKey: Constants.BgColorKey)
            }
        }
    }

    // Cache to avoid multiple permission dialogs
    private static var _cachedICloudURL: URL?
    private static var _iCloudURLChecked = false

    static var iCloudDocumentsContainer: URL? {
        if _iCloudURLChecked {
            return _cachedICloudURL
        }
        _iCloudURLChecked = true

        if let iCloudDocumentsURL = FileManager.default.url(forUbiquityContainerIdentifier: nil)?.appendingPathComponent("Documents").resolvingSymlinksInPath() {
            if !FileManager.default.fileExists(atPath: iCloudDocumentsURL.path, isDirectory: nil) {
                do {
                    try FileManager.default.createDirectory(at: iCloudDocumentsURL, withIntermediateDirectories: true, attributes: nil)
                    _cachedICloudURL = iCloudDocumentsURL.resolvingSymlinksInPath()
                    return _cachedICloudURL
                } catch {
                    AppDelegate.trackError(error, context: "UserDefaultsManagement.iCloudDocumentsContainer creation failed")
                }
            } else {
                _cachedICloudURL = iCloudDocumentsURL.resolvingSymlinksInPath()
                return _cachedICloudURL
            }
        }
        return nil
    }

    // Cache for local Documents
    private static var _cachedLocalDocumentsURL: URL?
    private static var _localDocumentsChecked = false

    static var localDocumentsContainer: URL? {
        if _localDocumentsChecked {
            return _cachedLocalDocumentsURL
        }
        _localDocumentsChecked = true

        if let path = NSSearchPathForDirectoriesInDomains(.documentDirectory, .userDomainMask, true).first {
            let miaoyanPath: String = path + "/MiaoYan"
            try? FileManager.default.createDirectory(
                atPath: miaoyanPath,
                withIntermediateDirectories: true, attributes: nil)
            _cachedLocalDocumentsURL = URL(fileURLWithPath: miaoyanPath)
            return _cachedLocalDocumentsURL
        }
        return nil
    }
    /// The unit tests run inside the app, which opened whatever library the
    /// test build's settings named and, when that folder was gone, fell back
    /// to the iCloud library: on 2026-11-21 a run loaded the maintainer's
    /// own notes after another session's scratch library was deleted. Tests
    /// get an empty folder of their own instead, whatever the settings say.
    static let testLibrary: URL? = {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("MiaoYanTestLibrary-\(ProcessInfo.processInfo.processIdentifier)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url.resolvingSymlinksInPath()
    }()

    static var storagePath: String? {
        get {
            if let testLibrary { return testLibrary.path }
            if let stored = storedLibraryPath, FileManager.default.isWritableFile(atPath: stored) { return stored }
            return storageUrl?.path
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Constants.StoragePathKey)
        }
    }
    static var storageBookmark: Data? {
        get {
            return UserDefaults.standard.data(forKey: "StorageBookmark")
        }
        set {
            UserDefaults.standard.set(newValue, forKey: "StorageBookmark")
        }
    }

    /// These getters run during menu validation, many times a second, so an
    /// unplugged or deleted notes folder logged the same entry until it had
    /// pushed every real incident out of the 50-entry diagnostics log.
    private static var reportedStorageProblems = Set<String>()

    private static func reportOnce(_ error: Error, context: String, subject: String) {
        guard reportedStorageProblems.insert(context + "|" + subject).inserted else { return }
        AppDelegate.trackError(error, context: context)
    }

    /// Where the library is.
    enum LibraryLocation: Equatable {
        case found(URL)
        /// The folder chosen as the library cannot be opened: its drive is
        /// not connected, or it was deleted.
        case unavailable(path: String)
        case none
    }

    /// The default folder stands in only when none was ever chosen. In place
    /// of a chosen one that is missing, it is another library, and what was
    /// written then went there.
    static func libraryLocation(bookmarked: URL?, storedPath: String?, defaultFolder: () -> URL?) -> LibraryLocation {
        // A bookmark follows its folder into the Trash, where Empty Trash
        // takes every note with it.
        let isTrashed = bookmarked?.pathComponents.contains { $0 == ".Trash" || $0 == ".Trashes" } == true
        if let bookmarked, !isTrashed, !Storage.isGone(bookmarked) { return .found(bookmarked) }
        if let storedPath {
            guard FileManager.default.isWritableFile(atPath: storedPath) else { return .unavailable(path: storedPath) }
            return .found(URL(fileURLWithPath: storedPath).resolvingSymlinksInPath())
        }
        if let bookmarked { return .unavailable(path: bookmarked.path) }
        return defaultFolder().map { .found($0.resolvingSymlinksInPath()) } ?? .none
    }

    private static var storedLibraryPath: String? {
        (UserDefaults.standard.object(forKey: Constants.StoragePathKey) as? String).map { NSString(string: $0).expandingTildeInPath }
    }

    static var libraryLocation: LibraryLocation {
        if let testLibrary { return .found(testLibrary) }
        let location = libraryLocation(bookmarked: bookmarkedLibrary, storedPath: storedLibraryPath) {
            iCloudDocumentsContainer ?? localDocumentsContainer
        }
        if case .unavailable(let path) = location {
            let error = NSError(domain: "StorageError", code: 1, userInfo: [NSLocalizedDescriptionKey: "Notes folder not accessible"])
            reportOnce(error, context: "UserDefaultsManagement.libraryLocation", subject: path)
        }
        return location
    }

    /// Nil while the folder chosen as the library cannot be opened.
    static var storageUrl: URL? {
        guard case .found(let url) = libraryLocation else { return nil }
        return url
    }

    private static var bookmarkedLibrary: URL? {
        guard let bookmarkData = storageBookmark else { return nil }
        var isStale = false
        do {
            let url = try URL(
                resolvingBookmarkData: bookmarkData,
                options: .withSecurityScope,
                relativeTo: nil,
                bookmarkDataIsStale: &isStale)
            if isStale {
                let started = url.startAccessingSecurityScopedResource()
                defer { if started { url.stopAccessingSecurityScopedResource() } }
                do {
                    let newBookmark = try url.bookmarkData(
                        options: .withSecurityScope,
                        includingResourceValuesForKeys: nil,
                        relativeTo: nil)
                    storageBookmark = newBookmark
                } catch {
                    reportOnce(error, context: "UserDefaultsManagement.storageUrl.refreshStaleBookmark", subject: url.path)
                }
            }
            return url
        } catch {
            reportOnce(error, context: "UserDefaultsManagement.storageUrl.resolveBookmark", subject: storedLibraryPath ?? "")
            return nil
        }
    }

    // MARK: - Editor Mode Management
    /// Editor mode enumeration
    enum EditorMode: String, CaseIterable {
        case normal  // Normal editing mode
        case preview  // Preview mode
        case presentation  // Presentation mode
        case ppt  // PPT mode
    }
    /// Editor state manager - internal implementation
    private class EditorStateManager {
        @MainActor static let shared = EditorStateManager()
        private var _currentMode: EditorMode = .normal
        private init() {
            // Read from UserDefaults
            if let storedMode = UserDefaults.standard.string(forKey: Constants.EditorModeKey),
                let mode = EditorMode(rawValue: storedMode)
            {
                _currentMode = mode
            } else {
                _currentMode = .normal
            }
        }
        var currentMode: EditorMode {
            get { return _currentMode }
            set {
                _currentMode = newValue

                // Save to UserDefaults
                UserDefaults.standard.set(newValue.rawValue, forKey: Constants.EditorModeKey)
            }
        }
        var isPreviewMode: Bool { return _currentMode == .preview || _currentMode == .ppt }
        var isPresentationMode: Bool { return _currentMode == .presentation || _currentMode == .ppt }
        var isPPTMode: Bool { return _currentMode == .ppt }
        var isInSpecialMode: Bool { return _currentMode != .normal }
        var canUseMenu: Bool { return _currentMode != .presentation && _currentMode != .ppt }
        func setMode(_ mode: EditorMode) {
            currentMode = mode
        }
    }
    // Public interface - the mode is saved to UserDefaults (`editorMode`) and read back at startup
    static var preview: Bool {
        get {
            return EditorStateManager.shared.isPreviewMode
        }
        set {
            if newValue && !EditorStateManager.shared.isPPTMode {
                EditorStateManager.shared.setMode(.preview)
            } else if !newValue && EditorStateManager.shared.currentMode == .preview {
                EditorStateManager.shared.setMode(.normal)
            }
        }
    }
    static var presentation: Bool {
        get {
            return EditorStateManager.shared.isPresentationMode
        }
        set {
            if newValue && !EditorStateManager.shared.isPPTMode {
                EditorStateManager.shared.setMode(.presentation)
            } else if !newValue && EditorStateManager.shared.currentMode == .presentation {
                EditorStateManager.shared.setMode(.normal)
            }
        }
    }

    static var magicPPT: Bool {
        get {
            return EditorStateManager.shared.isPPTMode
        }
        set {
            EditorStateManager.shared.setMode(newValue ? .ppt : .normal)
        }
    }

    static var splitViewMode: Bool {
        get {
            if let result = UserDefaults.standard.object(forKey: Constants.SplitViewMode) as? Bool {
                return result
            }
            return false
        }
        set {
            let oldValue = splitViewMode
            guard oldValue != newValue else { return }
            UserDefaults.standard.set(newValue, forKey: Constants.SplitViewMode)
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .splitViewModeChanged, object: nil)
            }
        }
    }
    static var editorContentSplitPosition: Double {
        get {
            if let result = UserDefaults.standard.object(forKey: Constants.EditorContentSplitPosition) {
                if let ratio = result as? Double {
                    return ratio
                }
                if let legacyWidth = result as? Int, legacyWidth > 0 {
                    // Old absolute width value - reset to default 50/50
                    UserDefaults.standard.removeObject(forKey: Constants.EditorContentSplitPosition)
                    return 0
                }
            }
            return 0
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Constants.EditorContentSplitPosition)
        }
    }
    // Convenience properties
    static var isInSpecialMode: Bool {
        return EditorStateManager.shared.isInSpecialMode
    }
    static var canUseMenu: Bool {
        return EditorStateManager.shared.canUseMenu
    }
    static var sort: SortBy {
        get {
            guard let raw = UserDefaults.standard.object(forKey: Constants.SortBy) as? String,
                let sortBy = SortBy(rawValue: raw)
            else {
                return .creationDate
            }
            return sortBy
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: Constants.SortBy)
        }
    }
    static var lastSelectedURL: URL? {
        get {
            guard let path = UserDefaults.standard.object(forKey: Constants.LastSelectedPath) as? String else {
                return nil
            }
            if path.hasPrefix("file://") {
                return URL(string: path)
            }
            return URL(fileURLWithPath: path)
        }
        set {
            if let url = newValue {
                UserDefaults.standard.set(url.path, forKey: Constants.LastSelectedPath)
            } else {
                UserDefaults.standard.set(nil, forKey: Constants.LastSelectedPath)
            }
        }
    }
    static var restoreCursorPosition = true
    static var imagesWidth: Float {
        get {
            UserDefaults.standard.object(forKey: Constants.ImagesWidthKey) as? Float ?? 300
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Constants.ImagesWidthKey)
        }
    }

    static var projects: [URL] {
        get {
            guard let defaults = UserDefaults(suiteName: "group.miaoyan-manager") else {
                return []
            }
            if let result = defaults.object(forKey: Constants.ProjectsKey) as? Data, let urls = try? NSKeyedUnarchiver.unarchivedObject(ofClasses: [NSArray.self, NSURL.self], from: result) as? [URL] {
                return urls
            }
            return []
        }
        set {
            guard let defaults = UserDefaults(suiteName: "group.miaoyan-manager") else {
                return
            }
            let data = try? NSKeyedArchiver.archivedData(withRootObject: newValue, requiringSecureCoding: false)
            defaults.set(data, forKey: Constants.ProjectsKey)
        }
    }
    static var markdownPreviewCSS: URL? {
        get {
            if let path = UserDefaults.standard.object(forKey: Constants.MarkdownPreviewCSS) as? String,
                let encodedPath = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)
            {
                if FileManager.default.fileExists(atPath: path) {
                    return URL(string: "file://" + encodedPath)
                }
            }
            return nil
        }
        set {
            if let url = newValue {
                UserDefaults.standard.set(url.path, forKey: Constants.MarkdownPreviewCSS)
            } else {
                UserDefaults.standard.set(nil, forKey: Constants.MarkdownPreviewCSS)
            }
        }
    }
    private static func scrollPositionKey(for projectURL: URL?) -> String {
        projectURL?.path ?? "__all__"
    }

    static func notesTableScrollPosition(for projectURL: URL?) -> CGFloat {
        guard let stored = UserDefaults.standard.dictionary(forKey: Constants.NotesTableScrollPosition) as? [String: Double] else {
            return 0.0
        }
        let key = scrollPositionKey(for: projectURL)
        if let value = stored[key] {
            return CGFloat(value)
        }
        return 0.0
    }

    static func setNotesTableScrollPosition(_ value: CGFloat, for projectURL: URL?) {
        var stored = UserDefaults.standard.dictionary(forKey: Constants.NotesTableScrollPosition) as? [String: Double] ?? [:]
        let key = scrollPositionKey(for: projectURL)
        if value == 0 {
            stored.removeValue(forKey: key)
        } else {
            stored[key] = Double(value)
        }
        UserDefaults.standard.set(stored, forKey: Constants.NotesTableScrollPosition)
    }
}
