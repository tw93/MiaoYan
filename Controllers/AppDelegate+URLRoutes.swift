import Cocoa
import Foundation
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
    }
    enum NvALTRoutes: String {
        case find
        case blank = ""
        case make
        case goto
    }

    @MainActor
    func application(_ application: NSApplication, open urls: [URL]) {
        guard var url = urls.first,
            let scheme = url.scheme
        else { return }
        let path = url.absoluteString.escapePlus()
        if let escaped = URL(string: path) {
            url = escaped
        }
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
            MiaoYanRouter(url)
        case HandledSchemes.nv.rawValue,
            HandledSchemes.nvALT.rawValue:
            NvALTRouter(url)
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
    func RouteMiaoYanGoto(_ url: URL) {
        // An editor wikilink carries its label too (`Title|shown text`).
        let query = wikilinkParts(url.lastPathComponent.removingPercentEncoding ?? url.lastPathComponent).target
        if #available(macOS 14, *), let shell = shellWindowController as? ShellWindowController {
            shell.model.openNote(titled: query)
            return
        }
        guard let vc = ViewController.shared() else {
            pendingGoto = url
            return
        }
        let notes = vc.storage.noteList.filter { $0.title == query && !$0.project.isExternal }
        if notes.count > 1 {
            vc.updateTable {
                DispatchQueue.main.async {
                    vc.storageOutlineView.selectRowIndexes([0], byExtendingSelection: false)
                    self.RouteMiaoYanFind(url)
                    vc.toastMoreTitle()
                }
            }
        } else if notes.count == 1 {
            if let items = vc.storageOutlineView.sidebarItems {
                // Handle the scenario where the note sits in the root project
                var sidebarIndex = 0
                if let sidebarItem = items.first(where: { ($0 as? SidebarItem)?.project == notes[0].project }) {
                    sidebarIndex = vc.storageOutlineView.row(forItem: sidebarItem)
                }
                vc.updateTable {
                    DispatchQueue.main.async {
                        vc.storageOutlineView.selectRowIndexes([sidebarIndex], byExtendingSelection: false)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
                            if let index = vc.notesTableView.noteList.firstIndex(where: { $0 === notes[0] }) {
                                vc.notesTableView.selectRowIndexes([index], byExtendingSelection: false)
                                vc.notesTableView.scrollRowToVisible(row: index, animated: false)
                            }
                        }
                    }
                }
            }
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
        guard let controller = ViewController.shared() else { return }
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
    func application(
        _ application: NSApplication,
        continue userActivity: NSUserActivity,
        restorationHandler: @escaping ([any NSUserActivityRestoring]) -> Void
    ) -> Bool {
        guard userActivity.activityType == HandoffPayload.activityType,
            let payload = HandoffPayload(userInfo: userActivity.userInfo)
        else {
            return false
        }
        routeHandoff(payload)
        return true
    }

    @MainActor
    func routeHandoff(_ payload: HandoffPayload) {
        let storage = AppEnvironment.current.storage
        let rootURL = storage.getDefault()?.url ?? UserDefaultsManagement.storageUrl
        let resolvedURL = rootURL.flatMap { HandoffPayload.resolveNoteURL(relativePath: payload.relativePath, under: $0) }
        let matchedNote: Note? =
            resolvedURL.flatMap { url in
                storage.getBy(url: url)
                    ?? storage.noteList.first(where: {
                        $0.url.resolvingSymlinksInPath().standardizedFileURL.path
                            == url.resolvingSymlinksInPath().standardizedFileURL.path
                    })
            }
            ?? storage.noteList.first(where: { !$0.isTrash() && $0.title == payload.title })

        if #available(macOS 14, *), let shell = shellWindowController as? ShellWindowController {
            if shell.window?.isVisible != true { shell.showWindow(nil) }
            NSApp.activate(ignoringOtherApps: true)
            if let matchedNote {
                shell.model.openHandoffNote(matchedNote, bodyLine: payload.bodyLine)
            } else if !payload.title.isEmpty {
                shell.model.openNote(titled: payload.title)
            }
            return
        }

        guard let vc = ViewController.shared() else {
            pendingHandoff = payload
            return
        }
        mainWindowController?.makeNew()
        NSApp.activate(ignoringOtherApps: true)
        guard let matchedNote else {
            if !payload.title.isEmpty,
                let encoded = payload.title.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
                let goto = URL(string: "miaoyan://goto/\(encoded)")
            {
                RouteMiaoYanGoto(goto)
            }
            return
        }
        if let items = vc.storageOutlineView.sidebarItems {
            var sidebarIndex = 0
            if let sidebarItem = items.first(where: { ($0 as? SidebarItem)?.project == matchedNote.project }) {
                sidebarIndex = vc.storageOutlineView.row(forItem: sidebarItem)
            }
            let targetLine = payload.bodyLine
            vc.updateTable {
                DispatchQueue.main.async {
                    vc.storageOutlineView.selectRowIndexes([sidebarIndex], byExtendingSelection: false)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                        if let index = vc.notesTableView.noteList.firstIndex(where: { $0 === matchedNote }) {
                            vc.notesTableView.selectRowIndexes([index], byExtendingSelection: false)
                            vc.notesTableView.scrollRowToVisible(row: index, animated: false)
                        }
                        if targetLine > 0 {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                                vc.editArea.scrollToSourceLine(targetLine, in: matchedNote)
                            }
                        }
                    }
                }
            }
        }
    }
}

@MainActor
final class MacHandoffCoordinator {
    static let shared = MacHandoffCoordinator()
    private(set) var currentActivity: NSUserActivity?

    func makeActivity(for note: Note, storageRoot: URL?, bodyLine: Int = 0, isEditing: Bool = false) -> NSUserActivity? {
        guard !note.isTrash() else { return nil }
        let relative = HandoffPayload.relativePath(of: note.url, under: storageRoot) ?? note.name
        let payload = HandoffPayload(
            relativePath: relative,
            title: note.title,
            bodyLine: bodyLine,
            isEditing: isEditing
        )
        let activity = NSUserActivity(activityType: HandoffPayload.activityType)
        activity.title = note.title
        activity.isEligibleForHandoff = true
        activity.isEligibleForSearch = false
        activity.userInfo = payload.userInfo
        return activity
    }

    func advertise(note: Note?, bodyLine: Int = 0, isEditing: Bool = false) {
        guard let note else {
            currentActivity?.invalidate()
            currentActivity = nil
            return
        }
        let root = AppEnvironment.current.storage.getDefault()?.url ?? UserDefaultsManagement.storageUrl
        guard let activity = makeActivity(for: note, storageRoot: root, bodyLine: bodyLine, isEditing: isEditing) else {
            currentActivity?.invalidate()
            currentActivity = nil
            return
        }
        currentActivity?.invalidate()
        currentActivity = activity
        activity.becomeCurrent()
    }
}

// MARK: - Reference Note Window & Quick Note Capture

@MainActor
final class ReferenceNoteWindowController: NSWindowController, NSWindowDelegate {
    private static var openControllers: [URL: ReferenceNoteWindowController] = [:]

    let noteURL: URL
    private let textView = NSTextView()

    static func open(note: Note) {
        let key = note.url.resolvingSymlinksInPath().standardizedFileURL
        if let existing = openControllers[key] {
            existing.reload(from: note)
            existing.showWindow(nil)
            existing.window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let controller = ReferenceNoteWindowController(note: note, key: key)
        openControllers[key] = controller
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    static var openCount: Int { openControllers.count }

    static func closeAllForTesting() {
        for controller in Array(openControllers.values) {
            controller.close()
        }
        openControllers.removeAll()
    }

    private init(note: Note, key: URL) {
        self.noteURL = key
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 700),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.minSize = NSSize(width: 420, height: 340)
        window.title = note.title
        window.backgroundColor = Theme.paper
        window.isReleasedWhenClosed = false
        if #available(macOS 11.0, *) {
            window.toolbarStyle = .unified
        }
        window.center()
        super.init(window: window)
        window.delegate = self

        let scrollView = NSScrollView(frame: window.contentView?.bounds ?? .zero)
        scrollView.autoresizingMask = [.width, .height]
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = true
        scrollView.backgroundColor = Theme.paper

        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = true
        textView.backgroundColor = Theme.paper
        textView.textContainerInset = NSSize(width: 32, height: 28)
        textView.autoresizingMask = [.width]
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.textContainer?.widthTracksTextView = true
        scrollView.documentView = textView
        window.contentView = scrollView

        reload(from: note)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func reload(from note: Note) {
        window?.title = note.title
        let raw =
            note.isContentLoaded
            ? note.content.string
            : ((try? String(contentsOf: note.url, encoding: .utf8)) ?? note.content.string)
        let body = String(Frontmatter.body(of: raw))
        let font = UserDefaultsManagement.noteFont
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 6
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: Theme.Ink.primary,
            .paragraphStyle: paragraph,
        ]
        textView.textStorage?.setAttributedString(NSAttributedString(string: body, attributes: attrs))
    }

    func windowWillClose(_ notification: Notification) {
        Self.openControllers.removeValue(forKey: noteURL)
    }
}

@MainActor
final class QuickNoteWindowController: NSWindowController {
    static let shared = QuickNoteWindowController()

    private let titleField = NSTextField()
    private let bodyTextView = NSTextView()

    private init() {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 340),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.minSize = NSSize(width: 380, height: 240)
        panel.title = I18n.str("Quick Note")
        panel.level = .floating
        panel.backgroundColor = Theme.paper
        panel.isReleasedWhenClosed = false
        panel.center()
        super.init(window: panel)
        setupContent(in: panel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    static func resolvedTitle(explicitTitle: String, markdownBody: String, now: Date = Date()) -> String {
        let cleanTitle = explicitTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanTitle.isEmpty { return cleanTitle }
        for rawLine in markdownBody.components(separatedBy: .newlines) {
            let trimmed =
                rawLine
                .replacingOccurrences(of: #"^#{1,6}\s+"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                let cleaned =
                    trimmed
                    .replacingOccurrences(of: "/", with: "-")
                    .replacingOccurrences(of: ":", with: "-")
                return String(cleaned.prefix(48))
            }
        }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH-mm"
        return "\(I18n.str("Quick Note")) \(formatter.string(from: now))"
    }

    func showCapture() {
        window?.title = I18n.str("Quick Note")
        titleField.placeholderString = I18n.str("Title")
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeFirstResponder(bodyTextView)
    }

    private func setupContent(in panel: NSWindow) {
        let root = NSView(frame: panel.contentView?.bounds ?? .zero)
        root.translatesAutoresizingMaskIntoConstraints = false
        panel.contentView = root

        titleField.isBordered = false
        titleField.drawsBackground = false
        titleField.focusRingType = .none
        titleField.font = NSFont.systemFont(ofSize: 16, weight: .semibold)
        titleField.textColor = Theme.Ink.primary
        titleField.placeholderString = I18n.str("Title")
        titleField.translatesAutoresizingMaskIntoConstraints = false

        let divider = NSBox()
        divider.boxType = .custom
        divider.borderWidth = 0
        divider.fillColor = Theme.Ink.tertiary.withAlphaComponent(0.16)
        divider.translatesAutoresizingMaskIntoConstraints = false

        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        bodyTextView.drawsBackground = false
        bodyTextView.isRichText = false
        bodyTextView.isAutomaticQuoteSubstitutionEnabled = false
        bodyTextView.isAutomaticDashSubstitutionEnabled = false
        bodyTextView.font = UserDefaultsManagement.noteFont
        bodyTextView.textColor = Theme.Ink.primary
        bodyTextView.insertionPointColor = Theme.brand
        bodyTextView.textContainerInset = NSSize(width: 16, height: 12)
        bodyTextView.autoresizingMask = [.width]
        bodyTextView.isVerticallyResizable = true
        bodyTextView.textContainer?.widthTracksTextView = true
        scrollView.documentView = bodyTextView

        let cancelButton = PrefsPillButton(title: I18n.str("Cancel"), target: self, action: #selector(cancelCapture(_:)))
        let saveButton = PrefsPillButton(title: I18n.str("Save"), target: self, action: #selector(commitCapture(_:)))
        saveButton.keyEquivalent = "\r"
        saveButton.keyEquivalentModifierMask = [.command]

        let footer = NSStackView(views: [cancelButton, saveButton])
        footer.orientation = .horizontal
        footer.spacing = 8
        footer.translatesAutoresizingMaskIntoConstraints = false

        root.addSubview(titleField)
        root.addSubview(divider)
        root.addSubview(scrollView)
        root.addSubview(footer)

        NSLayoutConstraint.activate([
            titleField.topAnchor.constraint(equalTo: root.topAnchor, constant: 38),
            titleField.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            titleField.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),

            divider.topAnchor.constraint(equalTo: titleField.bottomAnchor, constant: 10),
            divider.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            divider.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            divider.heightAnchor.constraint(equalToConstant: 1),

            scrollView.topAnchor.constraint(equalTo: divider.bottomAnchor, constant: 4),
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -8),

            footer.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            footer.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -14),
        ])
    }

    @objc private func cancelCapture(_ sender: Any?) {
        close()
    }

    @objc private func commitCapture(_ sender: Any?) {
        let body = bodyTextView.string
        let title = titleField.stringValue
        guard
            !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            close()
            return
        }
        let resolved = Self.resolvedTitle(explicitTitle: title, markdownBody: body)
        titleField.stringValue = ""
        bodyTextView.string = ""
        close()
        (NSApp.delegate as? AppDelegate)?.create(name: resolved, content: body)
    }
}
