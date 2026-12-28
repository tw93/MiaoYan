import Foundation

public class Project: Equatable {
    var url: URL
    /// The link in the library when this folder is one. `url` is then the
    /// folder it points to, often outside the library, so a rename, a delete
    /// and the sidebar's order go by the link (`listedURL`).
    var linkURL: URL?
    /// Which folder (or link) this is, to know it again under another name.
    var fileID: FileIdentity?
    var isTrash: Bool
    var isCloudDrive: Bool = false
    var isRoot: Bool
    var parent: Project?
    var isDefault: Bool

    public var label: String
    public var isExternal: Bool = false

    public var sortBy: SortBy = .none
    public var sortDirection: SortDirection = .asc

    public var sortBySettings: SortBy = .none
    public var sortDirectionSettings: SortDirection = .desc

    public var showInCommon: Bool
    public var showInSidebar: Bool = true

    init(
        url: URL,
        label: String? = nil,
        isTrash: Bool = false,
        isRoot: Bool = false,
        parent: Project? = nil,
        isDefault: Bool = false,
        isExternal: Bool = false
    ) {
        self.url = url.resolvingSymlinksInPath()
        if Storage.isLink(url) {
            // Never spelled as a directory: a trailing slash follows the link.
            linkURL = url.deletingLastPathComponent().resolvingSymlinksInPath()
                .appendingPathComponent(url.lastPathComponent, isDirectory: false)
        }
        self.isTrash = isTrash
        self.isRoot = isRoot
        self.parent = parent
        self.isDefault = isDefault
        self.isExternal = isExternal

        showInCommon = !isTrash

        self.label = label ?? url.lastPathComponent

        var localizedName: AnyObject?
        try? (url as NSURL).getResourceValue(&localizedName, forKey: URLResourceKey.localizedNameKey)
        if let name = localizedName as? String, !name.isEmpty {
            self.label = name
        }

        fileID = FileIdentity(at: listedURL)
        isCloudDrive = isCloudDriveFolder(url: url)
        loadSettings()  // Override defaults from cloud/local settings if available
    }

    /// The folder as it sits in the library: the link for a linked folder.
    var listedURL: URL { linkURL ?? url }

    /// What Move to Trash asks: only the link of a linked folder goes.
    @MainActor
    var deleteQuestion: String {
        let question =
            linkURL == nil
            ? I18n.str("Move the folder \u{201C}%@\u{201D} and everything in it to the Trash?")
            : I18n.str("Move the link \u{201C}%@\u{201D} to the Trash? The folder it opens stays where it is.")
        return String(format: question, label)
    }

    func fileExist(fileName: String, ext: String) -> Bool {
        let fileURL = url.appendingPathComponent(fileName + "." + ext)
        return FileManager.default.fileExists(atPath: fileURL.path)
    }

    public static func == (lhs: Project, rhs: Project) -> Bool {
        lhs.url.path == rhs.url.path
    }

    public func loadLabel(_ label: String? = nil) {
        self.label = label ?? url.lastPathComponent

        var localizedName: AnyObject?
        try? (url as NSURL).getResourceValue(&localizedName, forKey: URLResourceKey.localizedNameKey)
        if let name = localizedName as? String, !name.isEmpty {
            self.label = name
        }
    }

    /// Asked once per run, not for every folder a launch registers. Its own
    /// copy, as `UserDefaultsManagement`'s belongs to the main actor.
    private static let iCloudDocuments = FileManager.default
        .url(forUbiquityContainerIdentifier: nil)?
        .appendingPathComponent("Documents")
        .resolvingSymlinksInPath()

    private func isCloudDriveFolder(url: URL) -> Bool {
        Self.isCloudDrivePath(url.resolvingSymlinksInPath().path)
    }

    /// True when `path` sits inside the app's ubiquity container or macOS's
    /// iCloud Drive trees. Direct-download builds have no iCloud entitlement so
    /// `url(forUbiquityContainerIdentifier: nil)` may return nil or another
    /// container even when the user chose an iCloud Drive folder.
    nonisolated static func isCloudDrivePath(
        _ path: String,
        iCloudDocuments: URL? = Project.iCloudDocuments,
        home: String = NSHomeDirectory()
    ) -> Bool {
        if let iCloudDocuments {
            let root = iCloudDocuments.path
            if path == root || path.hasPrefix(root + "/") {
                return true
            }
        }
        let mobileDocuments = home + "/Library/Mobile Documents"
        if path == mobileDocuments || path.hasPrefix(mobileDocuments + "/") {
            return true
        }
        let cloudStorageICloud = home + "/Library/CloudStorage/iCloud"
        if path.hasPrefix(cloudStorageICloud) {
            return true
        }
        return false
    }

    public func getParent() -> Project {
        if isRoot { return self }
        if let parent = parent { return parent.getParent() }
        return self
    }

    public func isDescendant(of target: Project) -> Bool {
        if self == target { return true }
        if let parent = parent {
            return parent.isDescendant(of: target)
        }
        return false
    }

    public func saveSettings() {
        let data: [String: Any] = [
            "sortBy": sortBySettings.rawValue,
            "sortDirection": sortDirectionSettings.rawValue,
            "showInCommon": showInCommon,
            "showInSidebar": showInSidebar,
        ]

        UserDefaults.standard.set(data, forKey: url.path)
    }

    public func loadSettings() {
        if let settings = UserDefaults.standard.object(forKey: url.path) as? NSObject {
            if let common = settings.value(forKey: "showInCommon") as? Bool {
                showInCommon = common
            }

            if let sidebar = settings.value(forKey: "showInSidebar") as? Bool {
                showInSidebar = sidebar
            }

            if let sortString = settings.value(forKey: "sortBy") as? String,
                let sort = SortBy(rawValue: sortString)
            {
                if sort != .none {
                    sortBy = sort
                    sortBySettings = sort

                    if let directionString = settings.value(forKey: "sortDirection") as? String,
                        let direction = SortDirection(rawValue: directionString)
                    {
                        sortDirection = direction
                        sortDirectionSettings = direction
                    }
                }
            }
            return
        }
    }

    public func getRelativePath() -> String? {
        if let iCloudRoot = FileManager.default
            .url(forUbiquityContainerIdentifier: nil)?
            .appendingPathComponent("Documents")
            .resolvingSymlinksInPath()
        {
            return url.path.replacingOccurrences(of: iCloudRoot.path, with: "")
        }
        return nil
    }

    public func createDirectory() {
        do {
            try FileManager.default.createDirectory(
                at: url.appendingPathComponent("i"),
                withIntermediateDirectories: true,
                attributes: nil
            )
        } catch {
            Task { @MainActor in
                AppDelegate.trackError(error, context: "Project.createDirectory")
            }
        }
    }

    public func remove() {
        do {
            try FileManager.default.removeItem(at: url)
        } catch {
            Task { @MainActor in
                AppDelegate.trackError(error, context: "Project.remove")
            }
        }
    }

    public func create() {
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: nil)
        } catch {
            Task { @MainActor in
                AppDelegate.trackError(error, context: "Project.create")
            }
        }
    }

}

extension Project: @unchecked Sendable {}
