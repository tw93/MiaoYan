import Cocoa
import Foundation
import UniformTypeIdentifiers
import MiaoYanCore

extension AppDelegate {
    enum HandledSchemes: String {
        case miaoyan
        case nv
        case nvALT = "nvalt"
        case file
    }
    enum MiaoYanRoutes: String {
        case find
        case new
        case goto
        case guide
        case attachment
    }
    enum NvALTRoutes: String {
        case find
        case blank = ""
        case make
        case goto
    }

    static let gotoAllowedCharacters = CharacterSet.urlHostAllowed.subtracting(CharacterSet(charactersIn: "+"))

    @MainActor
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first,
            let scheme = url.scheme
        else { return }
        switch scheme {
        case HandledSchemes.file.rawValue:
            if #available(macOS 14, *), let shell = shellWindowController as? ShellWindowController {
                // A closed window comes back for the file, as openNotes does.
                if shell.window?.isVisible != true { shell.showWindow(nil) }
                shell.model.openSingle(urls[0], siblingFiles: Self.siblingNoteFiles(of: urls[0]))
            } else if ViewController.shared() != nil {
                openNotes(urls: urls)
            } else {
                self.urls = urls
            }
        case HandledSchemes.miaoyan.rawValue:
            MiaoYanRouter(Self.routedMiaoYanURL(url))
        case HandledSchemes.nv.rawValue,
            HandledSchemes.nvALT.rawValue:
            let escaped = URL(string: url.absoluteString.escapePlus()) ?? url
            NvALTRouter(escaped)
        default:
            break
        }
    }

    /// A folder opens in single-file mode; files open beside the library,
    /// under Opened when they are outside it, so the library stays put.
    @MainActor
    func openNotes(urls: [URL]) {
        guard let vc = ViewController.shared() else { return }
        let fileURL = urls[0]
        let files = urls.filter { !FileManager.default.directoryExists(atUrl: $0) }
        if files.isEmpty {
            UserDefaultsManagement.beginSingleMode(for: fileURL)
        }

        if let mwc = mainWindowController,
            mwc.window?.isVisible != true
        {
            mwc.makeNew()
        }

        guard files.isEmpty else {
            vc.openFromFinder(files)
            return
        }
        vc.reloadForSingleMode(originalFileURL: fileURL, siblingFiles: Self.siblingNoteFiles(of: fileURL))
    }

    /// Notes beside an opened file, listed while the sandbox extension from
    /// application:open: is active: in the App Store build it grants the
    /// parent directory only during that call.
    static func siblingNoteFiles(of fileURL: URL) -> [URL]? {
        guard !FileManager.default.directoryExists(atUrl: fileURL) else { return nil }
        let extensions = AppEnvironment.current.storage.allowedExtensions
        let contents = try? FileManager.default.contentsOfDirectory(
            at: fileURL.deletingLastPathComponent(),
            includingPropertiesForKeys: [.contentModificationDateKey, .creationDateKey],
            options: .skipsHiddenFiles)
        return contents?.filter { extensions.contains($0.pathExtension.lowercased()) }
    }

    @MainActor
    func importNotes(urls: [URL]) {
        guard let vc = ViewController.shared() else { return }
        var importedNote: Note?
        var sidebarIndex: Int?
        for url in urls {
            if let items = vc.storageOutlineView.sidebarItems, let note = Storage.sharedInstance().getBy(url: url) {
                if let sidebarItem = items.first(where: { ($0 as? SidebarItem)?.project == note.project }) {
                    sidebarIndex = vc.storageOutlineView.row(forItem: sidebarItem)
                    importedNote = note
                }
            } else {
                let project = Storage.sharedInstance().getMainProject()
                let newUrl = vc.copy(project: project, url: url)
                UserDataService.instance.focusOnImport = newUrl
                UserDataService.instance.skipSidebarSelection = true
            }
        }
        if let note = importedNote, let si = sidebarIndex {
            vc.storageOutlineView.selectRowIndexes([si], byExtendingSelection: false)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                vc.notesTableView.setSelected(note: note)
            }
        }
    }
    // MARK: - MiaoYan routes
    @MainActor
    func MiaoYanRouter(_ url: URL) {
        guard let directive = url.host else { return }
        switch directive {
        case MiaoYanRoutes.find.rawValue:
            RouteMiaoYanFind(url)
        case MiaoYanRoutes.new.rawValue:
            RouteMiaoYanNew(url)
        case MiaoYanRoutes.goto.rawValue:
            RouteMiaoYanGoto(url)
        case MiaoYanRoutes.guide.rawValue:
            RouteMiaoYanGuide(url)
        case MiaoYanRoutes.attachment.rawValue:
            RouteMiaoYanAttachment(url)
        default:
            break
        }
    }
    /// Handles URLs with the path /find/searchstring1%20searchstring2
    @MainActor
    func RouteMiaoYanFind(_ url: URL) {
        let lastPath = url.lastPathComponent
        if #available(macOS 14, *), let shell = shellWindowController as? ShellWindowController {
            shell.model.search(for: lastPath)
            return
        }
        guard ViewController.shared() != nil else {
            searchQuery = lastPath
            return
        }
        search(query: lastPath)
    }

    /// Runs the guide's own link in this app. Handed to LaunchServices it
    /// could reach another installed copy of MiaoYan, which would offer to
    /// trash its own library's guide or, not running, do nothing.
    @MainActor
    static func openGuideLinkInProcess(_ url: URL) -> Bool {
        guard GuideSeed.isHideLink(url), let delegate = NSApp.delegate as? AppDelegate else { return false }
        delegate.RouteMiaoYanGuide(url)
        return true
    }

    /// Routes `miaoyan://` links inside this process from preview clicks so
    /// LaunchServices cannot hand them to a second copy of MiaoYan.
    @MainActor
    static func openAppLinkInProcess(_ url: URL) -> Bool {
        guard url.scheme == HandledSchemes.miaoyan.rawValue, let delegate = NSApp.delegate as? AppDelegate else { return false }
        delegate.MiaoYanRouter(url)
        return true
    }

    /// `miaoyan://guide/hide`, the link closing the introduction: the guide
    /// folder goes to the Trash after the usual folder confirmation.
    @MainActor
    func RouteMiaoYanGuide(_ url: URL) {
        guard GuideSeed.isHideLink(url) else { return }
        if #available(macOS 14, *), let shell = shellWindowController as? ShellWindowController {
            if let guide = shell.model.storage.guideProject() { shell.model.confirmDeleteFolder(guide) }
            return
        }
        guard let vc = ViewController.shared(), let guide = vc.storage.guideProject() else { return }
        vc.storageOutlineView.confirmDeleteFolder(guide)
    }

    @MainActor
    func RouteMiaoYanAttachment(_ url: URL) {
        let activeNote: Note?
        if #available(macOS 14, *), let shell = shellWindowController as? ShellWindowController {
            activeNote = shell.model.selectedNote
        } else {
            activeNote = EditTextView.note ?? ViewController.shared()?.notesTableView.getSelectedNote()
        }
        guard let activeNote,
            let file = HtmlManager.noteAttachmentURL(forAttachmentLink: url, noteFolder: activeNote.project.url)
        else { return }
        Self.openAttachment(file)
    }

    /// The one way a note's attachment is opened. A note can come from anyone
    /// (an imported archive, a shared library) and any page or app can send
    /// its address, so only documents and media open; anything else is shown
    /// in Finder rather than started.
    @MainActor
    static func openAttachment(_ file: URL) {
        if attachmentOpensDirectly(file) {
            NSWorkspace.shared.open(file)
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([file])
        }
    }

    /// A title or a query from Alfred or Shortcuts may be form-encoded
    /// (`Hello+World`), so `new` and `find` read `+` as a space; a goto keeps
    /// its `+`, so `[[C++]]` opens C++.
    static func routedMiaoYanURL(_ url: URL) -> URL {
        guard url.host == MiaoYanRoutes.new.rawValue || url.host == MiaoYanRoutes.find.rawValue else { return url }
        return URL(string: url.absoluteString.escapePlus()) ?? url
    }

    /// Types that run, install, mount or point somewhere else. Several of
    /// them are property lists, so they are turned away before `.text` below
    /// lets them in: a Terminal settings file carries a command, an `.inetloc`
    /// or `.fileloc` opens another file.
    private static let attachmentTypesNeverOpened: [UTType] = [
        .application, .executable, .script, .applicationBundle, .unixExecutable, .bundle, .propertyList,
        .internetLocation, .diskImage, .aliasFile, .symbolicLink,
    ]
    private static let attachmentTypesOpened: [UTType] = [
        .image, .audiovisualContent, .pdf, .text, .compositeContent, .spreadsheet, .presentation, .epub,
        .zip, .gzip, .bz2, .folder,
    ]
    /// Documents whose type the system only knows once their app is installed.
    private static let attachmentExtensionsOpened: Set<String> = [
        "doc", "docx", "xls", "xlsx", "ppt", "pptx", "odt", "ods", "odp", "pages", "numbers", "key", "rtf", "csv",
        "psd", "ai", "sketch", "fig", "xmind", "mobi", "azw3", "7z", "rar", "tar", "xz", "eml", "msg", "srt", "tex",
        "drawio", "vsdx", "dwg", "stl", "ipynb",
    ]
    private static let attachmentExtensionsNeverOpened: Set<String> = [
        "terminal", "command", "tool", "inetloc", "fileloc", "webloc", "url", "pkg", "mpkg", "dmg", "mobileconfig",
        "workflow", "action", "shortcut", "jar", "jnlp", "scpt", "scptd", "applescript", "prefpane", "service",
    ]

    static func attachmentOpensDirectly(_ file: URL) -> Bool {
        let ext = file.pathExtension.lowercased()
        guard !attachmentExtensionsNeverOpened.contains(ext),
            let values = try? file.resourceValues(forKeys: [
                .contentTypeKey, .isSymbolicLinkKey,
            ]),
            values.isSymbolicLink != true
        else { return false }
        let type = values.contentType
        if let type, attachmentTypesNeverOpened.contains(where: { type.conforms(to: $0) }) { return false }
        if attachmentExtensionsOpened.contains(ext) { return true }
        guard let type else { return false }
        return attachmentTypesOpened.contains { type.conforms(to: $0) }
    }

    @MainActor
    func RouteMiaoYanGoto(_ url: URL) {
        // An editor wikilink carries its label too (`Title|shown text`), and may
        // include `/` in the title (`S3 / R2`) or a `#Heading` fragment.
        // Read `url.path` rather than `url.lastPathComponent`, which splits on
        // a decoded `%2F` and drops everything before the slash.
        // The fragment joins the path before the label is split off: an
        // editor Cmd-click on `[[Note#Section|shown]]` arrives as the path
        // `Note` and the fragment `Section|shown`.
        var rawPath = url.path.hasPrefix("/") ? String(url.path.dropFirst()) : url.path
        if let urlFrag = url.fragment?.removingPercentEncoding, !urlFrag.isEmpty, !rawPath.contains("#") {
            rawPath += "#\(urlFrag)"
        }
        openGotoTarget(wikilinkParts(rawPath).target, fallbackURL: url)
    }

    @MainActor
    func openGotoTarget(_ rawTarget: String, fallbackURL: URL? = nil) {
        if #available(macOS 14, *), let shell = shellWindowController as? ShellWindowController {
            shell.model.openNote(titled: rawTarget)
            return
        }
        guard let vc = ViewController.shared() else {
            if let fallbackURL {
                pendingGoto = fallbackURL
            } else if let enc = rawTarget.addingPercentEncoding(withAllowedCharacters: Self.gotoAllowedCharacters),
                let goto = URL(string: "miaoyan://goto/\(enc)")
            {
                pendingGoto = goto
            }
            return
        }
        var headingFragment: String?
        let matchTitled: (String) -> [Note] = { AppEnvironment.current.wikilinkIndex.notes(titled: $0, in: vc.storage) }
        var baseTarget = rawTarget
        var notes = matchTitled(rawTarget)
        if notes.isEmpty, let hash = rawTarget.firstIndex(of: "#"), hash != rawTarget.startIndex {
            baseTarget = String(rawTarget[..<hash]).trimmingCharacters(in: .whitespaces)
            headingFragment = String(rawTarget[rawTarget.index(after: hash)...]).trimmingCharacters(in: .whitespaces)
            notes = matchTitled(baseTarget)
        }
        if notes.isEmpty, baseTarget.contains("/") {
            let leaf = (baseTarget as NSString).lastPathComponent.trimmingCharacters(in: .whitespaces)
            if !leaf.isEmpty { notes = matchTitled(leaf) }
        }
        if notes.count > 1 {
            vc.storageOutlineView.isLaunch = false
            vc.updateTable {
                DispatchQueue.main.async {
                    vc.storageOutlineView.selectRowIndexes([0], byExtendingSelection: false)
                    self.search(query: baseTarget)
                    vc.toastMoreTitle()
                }
            }
        } else if notes.count == 1 {
            openLibraryNote(notes[0], in: vc, headingFragment: headingFragment)
        } else {
            vc.toastNoTitle()
        }
    }

    @MainActor
    func search(query: String) {
        guard let controller = ViewController.shared() else { return }
        controller.search.stringValue = query
        controller.updateTable(search: true, searchText: query) {
            if let note = controller.notesTableView.noteList.first {
                DispatchQueue.main.async {
                    controller.search.suggestAutocomplete(note, filter: query)
                }
            }
        }
    }
    /// Handles URLs with the following paths:
    ///   - miaoyan://make/?title=URI-escaped-title&html=URI-escaped-HTML-data
    ///   - miaoyan://make/?title=URI-escaped-title&txt=URI-escaped-plain-text
    ///   - miaoyan://make/?txt=URI-escaped-plain-text
    ///
    /// The three possible parameters (title, txt, html) are all optional.
    ///
    @MainActor
    func RouteMiaoYanNew(_ url: URL) {
        var title = ""
        var body = ""
        if let titleParam = url["title"] {
            title = titleParam
        }
        if let txtParam = url["txt"] {
            body = txtParam
        } else if let htmlParam = url["html"] {
            body = htmlParam
        }
        guard ViewController.shared() != nil || shellWindowController != nil else {
            newName = title
            newContent = body
            return
        }
        create(name: title, content: body)
    }

    @MainActor
    func create(name: String, content: String) {
        if #available(macOS 14, *), let shell = shellWindowController as? ShellWindowController {
            shell.model.createNote(name: name, content: content)
            return
        }
        guard let controller = ViewController.shared() else {
            newName = name
            newContent = content
            return
        }
        if controller.sessionMagicPPTMode {
            controller.disableMiaoYanPPT()
        }
        if let type = controller.getSidebarType(), type == .Trash || type == .Opened {
            controller.storageOutlineView.deselectAll(nil)
        }
        controller.createNote(name: name, content: content)
    }
    // MARK: - nvALT routes, for compatibility
    @MainActor
    func NvALTRouter(_ url: URL) {
        guard let directive = url.host else { return }
        switch directive {
        case NvALTRoutes.find.rawValue:
            RouteNvAltFind(url)
        case NvALTRoutes.make.rawValue:
            RouteNvAltMake(url)
        case NvALTRoutes.goto.rawValue:
            RouteNvAltGoto(url)
        default:
            RouteNvAltBlank(url)
        }
    }
    /// Handle URLs in the format nv://find/searchstring1%20searchstring2
    ///
    /// Note: this route is identical to the corresponding MiaoYan route.
    ///
    @MainActor
    func RouteNvAltFind(_ url: URL) {
        RouteMiaoYanFind(url)
    }

    @MainActor
    func RouteNvAltGoto(_ url: URL) {
        RouteMiaoYanGoto(url)
    }
    /// Handle URLs in the format nv://note%20title
    ///
    /// Note: this route is an alias to the /find route above.
    ///
    @MainActor
    func RouteNvAltBlank(_ url: URL) {
        let pathWithFind = url.absoluteString.replacingOccurrences(of: "://", with: "://find/")
        guard let newURL = URL(string: pathWithFind) else { return }
        RouteMiaoYanFind(newURL)
    }
    /// Handle URLs in the format:
    ///
    ///   - nv://make/?title=URI-escaped-title&html=URI-escaped-HTML-data&tags=URI-escaped-tag-string
    ///   - nv://make/?title=URI-escaped-title&txt=URI-escaped-plain-text
    ///   - nv://make/?txt=URI-escaped-plain-text
    ///
    /// The four possible parameters (title, txt, html and tags) are all optional.
    ///
    @MainActor
    func RouteNvAltMake(_ url: URL) {
        var title = ""
        var body = ""
        if let titleParam = url["title"] {
            title = titleParam
        }
        if let txtParam = url["txt"] {
            body = txtParam
        } else if let htmlParam = url["html"] {
            body = htmlParam
        }
        if let tagsParam = url["tags"] {
            body = body.appending("\n\nnvALT tags: \(tagsParam)")
        }
        guard ViewController.shared() != nil || shellWindowController != nil else {
            newName = title
            newContent = body
            return
        }
        create(name: title, content: body)
    }

    // MARK: - Apple Handoff

    @MainActor
    func application(_ application: NSApplication, willContinueUserActivityWithType userActivityType: String) -> Bool {
        guard userActivityType == HandoffPayload.activityType else { return false }
        if mainWindowController == nil, shellWindowController == nil {
            isAwaitingHandoff = true
        }
        return true
    }

    @MainActor
    func application(
        _ application: NSApplication,
        didFailToContinueUserActivityWithType userActivityType: String,
        error: any Error
    ) {
        guard userActivityType == HandoffPayload.activityType, isAwaitingHandoff else { return }
        finishAwaitingHandoffWithoutPayload()
    }

    @MainActor
    func application(
        _ application: NSApplication,
        continue userActivity: NSUserActivity,
        restorationHandler: @escaping ([any NSUserActivityRestoring]) -> Void
    ) -> Bool {
        guard userActivity.activityType == HandoffPayload.activityType else {
            return false
        }
        cancelHandoffLaunchWait()
        let rawInfo: [AnyHashable: Any]? = {
            if let info = userActivity.userInfo, !info.isEmpty { return info }
            if let title = userActivity.title, !title.isEmpty { return [HandoffPayload.titleKey: title] }
            return nil
        }()
        guard let payload = HandoffPayload(userInfo: rawInfo) else {
            finishAwaitingHandoffWithoutPayload()
            return false
        }
        routeHandoff(payload)
        return true
    }

    @MainActor
    func routeHandoff(_ payload: HandoffPayload) {
        if #available(macOS 14, *), ShellWindowController.isRequested {
            if shellWindowController == nil {
                pendingHandoff = payload
                return
            }
        } else if ViewController.shared() == nil {
            pendingHandoff = payload
            return
        }

        let storage = AppEnvironment.current.storage
        let candidateRoots: [URL] =
            ([storage.getDefault()?.url]
            + storage.getRootProjects().map { Optional($0.url) }
            + [UserDefaultsManagement.storageUrl, UserDefaultsManagement.iCloudDocumentsContainer]).compactMap { $0 }
        let resolvedURL = candidateRoots.lazy.compactMap {
            HandoffPayload.resolveNoteURL(relativePath: payload.relativePath, under: $0)
        }.first
        if let resolvedURL, !FileManager.default.fileExists(atPath: resolvedURL.path) {
            let placeholder = resolvedURL.deletingLastPathComponent()
                .appendingPathComponent(".\(resolvedURL.lastPathComponent).icloud")
            if FileManager.default.fileExists(atPath: placeholder.path) {
                try? FileManager.default.startDownloadingUbiquitousItem(at: placeholder)
                if #available(macOS 14, *), let shell = shellWindowController as? ShellWindowController {
                    if shell.window?.isVisible != true { shell.showWindow(nil) }
                } else {
                    if let vc = ViewController.shared(), vc.storageOutlineView.isLaunch {
                        vc.configureNotesList()
                    }
                    mainWindowController?.makeNew()
                }
                NSApp.activate(ignoringOtherApps: true)
                _ = Note.showFailure(I18n.str("This note could not be read, so it was left as it is"))
                return
            }
        }
        var matchedNote = Self.handoffNote(title: payload.title, at: resolvedURL, in: storage.noteList) {
            storage.getBy(url: $0) ?? storage.addLibraryNote(at: $0)
        }
        if matchedNote == nil, resolvedURL == nil, !payload.title.isEmpty {
            let indexed = AppEnvironment.current.wikilinkIndex.notes(titled: payload.title, in: storage)
            if indexed.count == 1 {
                matchedNote = indexed.first
            }
        }

        if #available(macOS 14, *), let shell = shellWindowController as? ShellWindowController {
            if let matchedNote {
                shell.model.openHandoffNote(matchedNote, bodyLine: payload.bodyLine, isEditing: payload.isEditing)
            } else if !payload.title.isEmpty {
                shell.model.openNote(titled: payload.title)
            }
            if shell.window?.isVisible != true { shell.showWindow(nil) }
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        guard let vc = ViewController.shared() else {
            pendingHandoff = payload
            return
        }
        guard let matchedNote else {
            if vc.storageOutlineView.isLaunch {
                vc.configureNotesList()
            }
            mainWindowController?.makeNew()
            NSApp.activate(ignoringOtherApps: true)
            if !payload.title.isEmpty {
                openGotoTarget(payload.title)
            }
            return
        }
        openLibraryNote(matchedNote, in: vc, bodyLine: payload.bodyLine, wantsEditing: payload.isEditing)
    }

    /// Selects and expands `matchedNote`'s folder in the sidebar, updates the
    /// note list in a single pass, opens `matchedNote` without preview fade,
    /// and brings the window forward once ready.
    @MainActor
    func openLibraryNote(
        _ matchedNote: Note,
        in vc: ViewController,
        bodyLine: Int = 0,
        wantsEditing: Bool = false,
        headingFragment: String? = nil
    ) {
        matchedNote.ensureContentLoaded()
        if vc.storageOutlineView.sidebarItems == nil {
            vc.storageOutlineView.reloadSidebar()
        }
        let sidebarRow = Self.resolveSidebarRow(for: matchedNote, in: vc.storageOutlineView)
        let targetItem = sidebarRow.flatMap { vc.storageOutlineView.item(atRow: $0) as? SidebarItem }
        let targetProjects: [Project]? = targetItem?.project.map { [$0] }

        vc.storageOutlineView.isLaunch = false
        vc.search.stringValue = ""
        UserDefaultsManagement.lastSelectedURL = matchedNote.url

        if let row = sidebarRow, let item = targetItem {
            UserDataService.instance.lastType = item.type.rawValue
            UserDataService.instance.lastProject = item.project?.url
            UserDataService.instance.lastName = item.name
            if item.type != .Opened {
                UserDefaultsManagement.lastProject = vc.storageOutlineView.rowIgnoringOpened(row)
                UserDefaultsManagement.lastProjectPath = item.type == .Category ? item.project?.url.path : nil
            }
            if vc.storageOutlineView.selectedRow != row {
                UserDataService.instance.skipSidebarSelection = true
                vc.storageOutlineView.selectRowIndexes([row], byExtendingSelection: false)
                UserDataService.instance.skipSidebarSelection = false
            }
            vc.storageOutlineView.scrollRowToVisible(row)
        }

        vc.updateTable(sidebarItem: targetItem, projects: targetProjects, suppressAutoSelection: true) { [weak self] in
            let wasWindowHidden = self?.mainWindowController?.window?.isVisible != true
            if wasWindowHidden {
                vc.didOpenLaunchTarget = true
            }
            vc.view.layoutSubtreeIfNeeded()
            vc.prepareEditorLayoutForNavigation(wantsEditing: wantsEditing)
            if let index = vc.notesTableView.getIndex(matchedNote) {
                vc.notesTableView.suppressTableFill = true
                vc.notesTableView.selectRowIndexes([index], byExtendingSelection: false)
                vc.notesTableView.suppressTableFill = false
                vc.notesTableView.scrollRowToVisible(row: index, animated: false)
            }
            vc.editArea.fill(note: matchedNote, options: .handoff)
            vc.revealEditor()
            self?.mainWindowController?.makeNew()
            if wantsEditing, !vc.isFocusedTitle {
                vc.focusEditArea(restoreCursor: bodyLine <= 0)
            }
            NSApp.activate(ignoringOtherApps: true)
            Self.scrollOpenedNote(matchedNote, in: vc, bodyLine: bodyLine, headingFragment: headingFragment)
        }
    }

    @MainActor
    static func resolveSidebarRow(for note: Note, in outlineView: SidebarProjectView) -> Int? {
        if !note.project.isRoot, !note.project.isTrash, !note.project.isExternal {
            let folderPath = note.project.url.path
            if let row = outlineView.revealRow(forProjectPath: folderPath) {
                return row
            }
            outlineView.reloadSidebar()
            if let row = outlineView.revealRow(forProjectPath: folderPath) {
                return row
            }
        }
        let fallbackType: SidebarItemType = note.project.isExternal ? .Opened : (note.isTrash() ? .Trash : .All)
        return outlineView.rowForSidebarSelection(type: fallbackType, projectURL: nil, name: nil)
    }

    @MainActor
    private static func scrollOpenedNote(
        _ note: Note,
        in vc: ViewController,
        bodyLine: Int,
        headingFragment: String?
    ) {
        if let headingFragment, !headingFragment.isEmpty {
            if vc.editArea.isPreviewModeActive {
                let markdown = note.content.string
                if let line =
                    NoteMetadataIndex.headingMatchBodyLine(for: headingFragment, in: markdown)
                    ?? NoteMetadataIndex.firstMatchBodyLine(for: headingFragment, in: markdown),
                    line > 0
                {
                    vc.editArea.markdownView?.runWhenShowing(note) { [weak pv = vc.editArea.markdownView] in
                        pv?.scrollToLine(CGFloat(line))
                    }
                }
            } else {
                vc.editArea.whenHolding(note) {
                    vc.editArea.scrollToMarkdownHeading(headingFragment, in: note)
                }
            }
            return
        }
        guard bodyLine > 0 else { return }
        if vc.editArea.isPreviewModeActive {
            vc.editArea.markdownView?.runWhenShowing(note) { [weak pv = vc.editArea.markdownView] in
                pv?.scrollToLine(CGFloat(bodyLine))
            }
        } else {
            vc.editArea.whenHolding(note) {
                vc.editArea.scrollToSourceLine(bodyLine, in: note)
            }
        }
    }
}

extension AppDelegate {
    /// The note a Handoff names: the file itself, added from a folder the
    /// sidebar has not opened if need be (`note(at:)`), else the one listed
    /// note of that title. A title several notes share names none of them,
    /// since the first of them could be a different note.
    static func handoffNote(title: String, at url: URL?, in notes: [Note], note: (URL) -> Note?) -> Note? {
        if let url {
            let path = url.resolvingSymlinksInPath().standardizedFileURL.path
            if let found = notes.first(where: { $0.url.resolvingSymlinksInPath().standardizedFileURL.path == path }) ?? note(url) {
                return found
            }
            let placeholder = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).icloud")
            if FileManager.default.fileExists(atPath: placeholder.path) {
                return nil
            }
        }
        let candidates = notes.filter { !$0.isTrash() && !$0.project.isExternal }
        let exact = candidates.filter { $0.title == title }
        let matches = exact.isEmpty ? candidates.filter { $0.title.caseInsensitiveCompare(title) == .orderedSame } : exact
        return matches.count == 1 ? matches.first : nil
    }

    /// Selects `note` once the folder just chosen has listed it, then runs
    /// `opened` once the editor holds it. Both wait on the state itself, for
    /// at most a second: fixed delays of 40 to 120 ms missed on a slow Mac
    /// or a large folder and left the note unselected or unscrolled.
    static func selectWhenListed(
        _ note: Note, in vc: ViewController, attempt: Int = 0, opened: @escaping @MainActor () -> Void
    ) {
        let step = 0.05
        let limit = 20
        guard let index = vc.notesTableView.noteList.firstIndex(where: { $0 === note }) else {
            guard attempt < limit else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + step) {
                selectWhenListed(note, in: vc, attempt: attempt + 1, opened: opened)
            }
            return
        }
        vc.notesTableView.selectRowIndexes([index], byExtendingSelection: false)
        vc.notesTableView.scrollRowToVisible(row: index, animated: false)
        vc.editArea.whenHolding(note, opened)
    }
}

private final class HandoffPayloadBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: HandoffPayload?

    func set(_ payload: HandoffPayload?) {
        lock.lock()
        value = payload
        lock.unlock()
    }

    func get() -> HandoffPayload? {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

@MainActor
final class MacHandoffCoordinator: NSObject, NSUserActivityDelegate {
    static let shared = MacHandoffCoordinator()
    private(set) var currentActivity: NSUserActivity?
    private var currentNoteURL: URL?
    private nonisolated let payloadBox = HandoffPayloadBox()

    /// The payload for `note`, nil when the other device could not find it:
    /// in the Trash, opened from outside, or outside the default library,
    /// where the bare file name made the other device open whichever note of
    /// that name sat at its library's root.
    private func payload(for note: Note, storageRoot: URL?, bodyLine: Int, isEditing: Bool) -> HandoffPayload? {
        guard !note.isTrash(), !note.project.isExternal,
            let relative = HandoffPayload.relativePath(of: note.url, under: storageRoot)
        else { return nil }
        return HandoffPayload(relativePath: relative, title: note.title, bodyLine: bodyLine, isEditing: isEditing)
    }

    func makeActivity(for note: Note, storageRoot: URL?, bodyLine: Int = 0, isEditing: Bool = false) -> NSUserActivity? {
        guard let payload = payload(for: note, storageRoot: storageRoot, bodyLine: bodyLine, isEditing: isEditing) else { return nil }
        payloadBox.set(payload)
        let activity = NSUserActivity(activityType: HandoffPayload.activityType)
        activity.delegate = self
        activity.title = note.title
        activity.isEligibleForHandoff = true
        activity.isEligibleForSearch = false
        activity.userInfo = payload.userInfo
        return activity
    }

    func advertise(note: Note?, bodyLine: Int = 0, isEditing: Bool = false) {
        let root = AppEnvironment.current.storage.getDefault()?.url ?? UserDefaultsManagement.storageUrl
        guard let note, let payload = payload(for: note, storageRoot: root, bodyLine: bodyLine, isEditing: isEditing) else {
            clearActiveWindows()
            currentActivity?.invalidate()
            currentActivity = nil
            currentNoteURL = nil
            payloadBox.set(nil)
            return
        }
        let standardized = note.url.standardizedFileURL
        let activity: NSUserActivity
        if let existing = currentActivity, currentNoteURL == standardized {
            // Every preview line change and caret save lands here; the same
            // place needs no new save or becomeCurrent, only the window it
            // may not have had yet (the first fill runs before the window).
            guard payloadBox.get() != payload else {
                attachToActiveWindow(existing)
                return
            }
            // needsSave has the system ask userActivityWillSave, which writes
            // the payload from the box.
            payloadBox.set(payload)
            activity = existing
            activity.title = note.title
            activity.addUserInfoEntries(from: payload.userInfo)
            activity.needsSave = true
        } else {
            currentActivity?.invalidate()
            guard let fresh = makeActivity(for: note, storageRoot: root, bodyLine: bodyLine, isEditing: isEditing) else {
                currentActivity = nil
                currentNoteURL = nil
                return
            }
            currentActivity = fresh
            currentNoteURL = standardized
            activity = fresh
        }
        attachToActiveWindow(activity)
        activity.becomeCurrent()
    }

    nonisolated func userActivityWillSave(_ userActivity: NSUserActivity) {
        if let payload = payloadBox.get() {
            userActivity.addUserInfoEntries(from: payload.userInfo)
        }
    }

    private func attachToActiveWindow(_ activity: NSUserActivity) {
        if let vcWindow = (NSApp.delegate as? AppDelegate)?.appContext.viewController?.view.window {
            vcWindow.userActivity = activity
        }
        if #available(macOS 14, *),
            let shellWindow = (NSApp.delegate as? AppDelegate)?.shellWindowController?.window
        {
            shellWindow.userActivity = activity
        }
    }

    private func clearActiveWindows() {
        if let vcWindow = (NSApp.delegate as? AppDelegate)?.appContext.viewController?.view.window,
            vcWindow.userActivity === currentActivity
        {
            vcWindow.userActivity = nil
        }
        if #available(macOS 14, *),
            let shellWindow = (NSApp.delegate as? AppDelegate)?.shellWindowController?.window,
            shellWindow.userActivity === currentActivity
        {
            shellWindow.userActivity = nil
        }
    }
}
