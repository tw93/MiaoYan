import Cocoa

extension ViewController {
    /// File > Quick Open. The menu's target is the storyboard's stand-in
    /// controller, so the window's own does the work.
    @IBAction func quickOpen(_ sender: Any) {
        guard let controller = AppContext.shared.viewController else { return }
        if let panel = controller.quickOpenPanel, panel.isVisible { return panel.dismiss() }
        guard let window = controller.view.window else { return }
        if !window.isVisible { (NSApp.delegate as? AppDelegate)?.mainWindowController?.makeNew() }
        let panel = QuickOpenPanel(items: Self.quickOpenItems(in: AppEnvironment.current.storage, except: EditTextView.note?.url)) { url in
            controller.openFromQuickOpen(url)
        }
        controller.quickOpenPanel = panel
        // The search field keeps its place under the panel, and its tags with it.
        controller.search.hideTags()
        panel.present(over: window)
    }

    private func openFromQuickOpen(_ url: URL) {
        let storage = AppEnvironment.current.storage
        guard let note = storage.getBy(url: url) ?? storage.addLibraryNote(at: url) else {
            toast(message: I18n.str("No note has this title"))
            return
        }
        // Return goes on to the note: to its text, or its page in preview,
        // not back to the search field or the list the panel was opened from.
        let isReading = sessionPreviewMode
        (NSApp.delegate as? AppDelegate)?.openLibraryNote(note, in: self, wantsEditing: !isReading)
        if isReading { view.window?.makeFirstResponder(editArea.markdownView) }
    }

    /// Every note of the library but the Trash's and the one on screen, the
    /// last edited first. Notes in a folder the list has not opened yet are
    /// known only to the link index.
    static func quickOpenItems(in storage: Storage, except current: URL?) -> [QuickOpenPanel.Item] {
        let root = storage.getDefault()?.url
        let trash = storage.getProjects().filter(\.isTrash).map { $0.url.path + "/" }
        var dated: [(item: QuickOpenPanel.Item, date: Date)] = []
        var listed = Set<String>()
        func add(_ title: String, _ url: URL, _ date: Date) {
            guard !title.isEmpty, url != current else { return }
            let folder = url.deletingLastPathComponent()
            // Its path in the library, so two folders of one name are told apart.
            let name = folder.path == root?.path ? "" : root.map { folder.path.replacingOccurrences(of: $0.path + "/", with: "", options: .anchored) } ?? ""
            dated.append((QuickOpenPanel.Item(title: title, folder: name, url: url), date))
        }
        for note in storage.noteList {
            listed.insert(note.url.path)
            guard !note.isTrash(), !note.project.isExternal else { continue }
            add(note.title, note.url, note.modifiedLocalAt)
        }
        for (title, url) in AppEnvironment.current.wikilinkIndex.indexedFiles where !listed.contains(url.path) {
            guard let root, url.path.hasPrefix(root.path + "/"), !trash.contains(where: url.path.hasPrefix) else { continue }
            guard let date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else { continue }
            add(title, url, date)
        }
        return dated.sorted { $0.date > $1.date }.map(\.item)
    }
}
