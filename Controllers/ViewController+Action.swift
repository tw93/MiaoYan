import Carbon
import Cocoa
import UniformTypeIdentifiers

// MARK: - User Actions and Operations
extension ViewController {

    // MARK: - IBAction Methods
    @IBAction func activeWindow(_ sender: Any) {
        activeShortcut()
    }

    @IBAction func showInfo(_ sender: Any) {
        let selectedCell = notesTableView.view(atColumn: 0, row: notesTableView.selectedRow, makeIfNecessary: false)

        guard let positioningView = selectedCell else {
            return
        }
        let positioningRect = NSRect.zero

        let preferredEdge = NSRectEdge(rectEdge: .maxXEdge)

        popover.show(relativeTo: positioningRect, of: positioningView, preferredEdge: preferredEdge)

        let popoverWindowX = popover.contentViewController?.view.window?.frame.origin.x ?? 0
        let popoverWindowY = popover.contentViewController?.view.window?.frame.origin.y ?? 0

        popover.contentViewController?.view.window?.setFrameOrigin(
            NSPoint(x: popoverWindowX + 18, y: popoverWindowY)
        )

        popover.contentViewController?.view.window?.makeKey()
    }

    @IBAction func searchAndCreate(_ sender: Any) {
        guard let vc = ViewController.shared() else {
            return
        }

        let size = vc.splitView.subviews[0].frame.width

        if size == 0 {
            toggleNoteList(self)
        }

        vc.search.window?.makeFirstResponder(vc.search)
    }

    @IBAction func sortDirectionBy(_ sender: NSMenuItem) {
        let name = sender.identifier!.rawValue
        if name == "Ascending", UserDefaultsManagement.sortDirection {
            UserDefaultsManagement.sortDirection = false
            reSortByDirection()
        }
        if name == "Descending", !UserDefaultsManagement.sortDirection {
            UserDefaultsManagement.sortDirection = true
            reSortByDirection()
        }
    }

    @IBAction func sortBy(_ sender: NSMenuItem) {
        if let id = sender.identifier {
            let key = String(id.rawValue.dropFirst(3))
            guard let sortBy = SortBy(rawValue: key) else { return }
            UserDefaultsManagement.sort = sortBy
            syncSortFieldMenuState()
            reSortByDirection()
        }
    }

    @IBAction func makeNote(_ sender: SearchTextField) {
        guard let vc = ViewController.shared() else { return }
        // A new note goes to the library, so the Trash and the opened files
        // (which list only outside files) let go of the list first.
        if let type = vc.getSidebarType(), type == .Trash || type == .Opened {
            vc.storageOutlineView.deselectAll(nil)
        }

        let value = sender.stringValue

        // Avoid editArea.clear() here: it hides titleBarView and would cause a
        // hide-then-show flicker. prepareForNoteCreation (inside createNote)
        // already clears the title field and editor body in the same frame.
        if !value.isEmpty {
            search.stringValue = String()
            createNote(name: value, content: "")
        } else {
            createNote(content: "")
        }
    }

    @IBAction func fileMenuNewNote(_ sender: Any) {
        guard let vc = ViewController.shared() else { return }
        if vc.sessionMagicPPTMode {
            return
        }
        // A new note goes to the library, so the Trash and the opened files
        // (which list only outside files) let go of the list first.
        if let type = vc.getSidebarType(), type == .Trash || type == .Opened {
            vc.storageOutlineView.deselectAll(nil)
        }
        vc.createNote(name: "", content: "")
    }

    @IBAction func singleOpen(_ sender: NSMenuItem) {
        // The menu item targets the stand-in controller in the storyboard's
        // Application scene, whose outlets are nil (#572); the window's own
        // controller does the reload.
        guard let vc = ViewController.shared() else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.canCreateDirectories = false
        panel.allowedContentTypes = AppEnvironment.current.storage.allowedExtensions.compactMap {
            UTType(filenameExtension: $0)
        }
        panel.prompt = I18n.str("Open")
        panel.message = I18n.str("Choose a Markdown file or folder to open")
        let finish: (NSApplication.ModalResponse) -> Void = { result in
            if result == .OK, let url = panel.urls.first {
                vc.openSingleLocation(url)
            }
        }
        if let window = vc.view.window {
            panel.beginSheetModal(for: window, completionHandler: finish)
        } else {
            panel.begin(completionHandler: finish)
        }
    }

    @IBAction func closeSingleMode(_ sender: Any?) {
        guard let vc = ViewController.shared() else { return }
        vc.exitSingleMode()
    }

    @IBAction func openRecentLocation(_ sender: NSMenuItem) {
        guard let vc = ViewController.shared(),
            let entry = sender.representedObject as? UserDefaultsManagement.RecentSingleLocation
        else { return }
        guard let url = UserDefaultsManagement.resolveRecentSingleLocation(entry) else {
            vc.toast(message: I18n.str("Folder or file no longer exists"), style: .failure)
            return
        }
        vc.openSingleLocation(url)
    }

    @IBAction func clearRecentLocations(_ sender: Any?) {
        UserDefaultsManagement.clearRecentSingleLocations()
    }

    @IBAction func importFiles(_ sender: NSMenuItem) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.canCreateDirectories = false
        panel.message = I18n.str("Select Markdown files, folders, or Notion/Roam .zip exports to import")
        panel.begin { result in
            guard result == NSApplication.ModalResponse.OK else { return }
            let storage = AppEnvironment.current.storage
            let extensions = storage.allowedExtensions
            let mainFolderURL = storage.getMainProject().url
            let pickedUrls = panel.urls
            // Scanning folders and extracting ZIP archives can be heavy;
            // keep both off the main thread.
            DispatchQueue.global(qos: .userInitiated).async {
                let (archives, others) = ArchiveNoteImporter.partitionImportSelection(pickedUrls)
                var archiveResults: [ArchiveImportResult] = []
                var archiveErrors: [Error] = []
                for zipURL in archives {
                    do {
                        let imported = try ArchiveNoteImporter.importArchive(at: zipURL, into: mainFolderURL)
                        archiveResults.append(imported)
                    } catch {
                        archiveErrors.append(error)
                    }
                }
                let files = ViewController.collectImportableFiles(from: others, allowedExtensions: extensions)
                DispatchQueue.main.async {
                    for error in archiveErrors {
                        AppDelegate.trackError(error, context: "ArchiveNoteImporter.importArchive")
                    }
                    guard !archiveResults.isEmpty || !files.isEmpty else {
                        let msg =
                            archiveErrors.isEmpty
                            ? I18n.str("No Markdown files to import")
                            : I18n.str("Could not import this ZIP archive")
                        ViewController.shared()?.toast(message: msg, style: .failure)
                        return
                    }
                    if !archiveResults.isEmpty {
                        let env = AppEnvironment.current
                        var lastProject: Project?
                        for imported in archiveResults {
                            lastProject = env.storage.registerImportedFolder(
                                at: imported.destinationFolder,
                                noteURLs: imported.importedNoteURLs)
                        }
                        env.wikilinkIndex.rebuildFromAllNotes(in: env.storage)
                        if let vc = ViewController.shared() {
                            vc.storageOutlineView.reloadSidebar()
                            if let project = lastProject, let items = vc.storageOutlineView.sidebarItems,
                                let item = items.first(where: { ($0 as? SidebarItem)?.project == project })
                            {
                                let row = vc.storageOutlineView.row(forItem: item)
                                if row >= 0 {
                                    vc.storageOutlineView.selectRowIndexes([row], byExtendingSelection: false)
                                }
                            }
                            let summary = ArchiveNoteImporter.summaryToast(for: archiveResults, failedCount: archiveErrors.count)
                            vc.toast(message: summary.message, style: summary.style)
                        }
                    } else if !archiveErrors.isEmpty {
                        ViewController.shared()?.toast(message: I18n.str("Could not import this ZIP archive"), style: .failure)
                    }
                    if !files.isEmpty, let appDelegate = NSApplication.shared.delegate as? AppDelegate {
                        appDelegate.importNotes(urls: files)
                    }
                }
            }
        }
    }

    /// Expands the open-panel selection into importable note files. Folders are
    /// scanned recursively; attachment folders (`i/`, `files/`), the in-storage
    /// `.Trash`, and hidden entries are skipped. Symlinked directories are not
    /// followed, which keeps the scan loop-free.
    nonisolated static func collectImportableFiles(from urls: [URL], allowedExtensions: [String]) -> [URL] {
        let skippedDirectories: Set<String> = [".Trash", "i", "files"]
        var collected: [URL] = []
        // Dedupe on the symlink-resolved path: a folder pick plus a file pick
        // inside it can yield /var vs /private/var forms of the same file.
        var seenPaths = Set<String>()

        func collect(_ url: URL) {
            let canonical = url.resolvingSymlinksInPath().path
            if seenPaths.insert(canonical).inserted {
                collected.append(url)
            }
        }

        for url in urls {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { continue }

            if !isDirectory.boolValue {
                if allowedExtensions.contains(url.pathExtension.lowercased()) {
                    collect(url)
                }
                continue
            }

            guard
                let enumerator = FileManager.default.enumerator(
                    at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])
            else { continue }

            while let item = enumerator.nextObject() as? URL {
                let values = try? item.resourceValues(forKeys: [.isDirectoryKey])
                if values?.isDirectory == true {
                    if skippedDirectories.contains(item.lastPathComponent) {
                        enumerator.skipDescendants()
                    }
                    continue
                }
                if allowedExtensions.contains(item.pathExtension.lowercased()) {
                    collect(item)
                }
            }
        }
        return collected.sorted { $0.path < $1.path }
    }

    @IBAction func moveMenu(_ sender: Any) {
        guard let vc = ViewController.shared() else { return }
        if vc.notesTableView.selectedRow >= 0 {
            vc.loadMoveMenu()

            let moveTitle = I18n.str("Move")
            let moveMenu = vc.noteMenu.item(withTitle: moveTitle)
            let view = vc.notesTableView.rect(ofRow: vc.notesTableView.selectedRow)
            let x = vc.splitView.subviews[0].frame.width + 5
            let general = moveMenu?.submenu?.item(at: 0)

            moveMenu?.submenu?.popUp(positioning: general, at: NSPoint(x: x, y: view.origin.y + 8), in: vc.notesTableView)
        }
    }

    @IBAction func exportMenu(_ sender: Any) {
        guard let vc = ViewController.shared() else { return }
        if vc.notesTableView.selectedRow >= 0 {
            // Found by identifier: the menu's title is translated in Main.strings
            // and did not match the Localizable "Export" in Japanese and
            // Traditional Chinese, so a title lookup came back empty.
            let exportMenu = vc.noteMenu.items.first { $0.identifier?.rawValue == "noteMenu.export" }
            let view = vc.notesTableView.rect(ofRow: vc.notesTableView.selectedRow)
            let x = vc.splitView.subviews[0].frame.width + 5
            let general = exportMenu?.submenu?.item(at: 0)

            exportMenu?.submenu?.popUp(positioning: general, at: NSPoint(x: x, y: view.origin.y + 8), in: vc.notesTableView)
        }
    }

    @IBAction func fileName(_ sender: NSTextField) {
        let pendingNote = UserDataService.instance.pendingTitleChange?.note
        let focusedNote = titleLabel.hasFocus() ? EditTextView.note : nil
        guard let note = pendingNote ?? focusedNote ?? notesTableView.getNoteFromSelectedRow() else {
            return
        }

        let value = sender.stringValue.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines)
        let url = note.url

        guard !value.isEmpty else {
            sender.stringValue = note.getTitleWithoutLabel()
            return
        }

        let escapedName =
            value
            .replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: "/", with: ":")

        guard !escapedName.isEmpty else {
            sender.stringValue = note.getTitleWithoutLabel()
            return
        }

        guard Note.fileNameFits(escapedName, ext: note.url.pathExtension) else {
            rejectLongTitle(for: note)
            sender.stringValue = note.getTitleWithoutLabel()
            return
        }

        let newName = escapedName + "." + note.url.pathExtension
        let isSoftRename = note.url.lastPathComponent.lowercased() == newName.lowercased()

        if note.project.fileExist(fileName: escapedName, ext: note.url.pathExtension), !isSoftRename {
            MiaoYanAlert.show(
                message: I18n.str("Duplicate note name"),
                informativeText: String(format: I18n.str("Note \"%@\" already exists"), MiaoYanAlert.shortTitle(value)),
                for: view.window
            )

            note.parseURL()
            sender.stringValue = note.getTitleWithoutLabel()
            return
        }

        sender.isEditable = false

        let newUrl = note.getNewURL(name: value)
        UserDataService.instance.focusOnImport = newUrl

        if note.url.path == newUrl.path {
            updateTitleAndFinishImport(note: note, title: value)
            return
        }

        // Suppress our own FSEvent during the rename so the editor isn't
        // reloaded mid-flight. Even on failure the 0.2s window self-resets.
        blockFSUpdates()

        // Order matters for crash safety:
        //   1. Move the file on disk first.
        //   2. Only after success do we update note.url, otherwise a failed
        //      moveItem leaves note.url pointing at a path that doesn't exist
        //      and the next debounced save writes to the wrong place,
        //      splitting content across two files.
        let oldTitle = note.title
        do {
            try FileManager.default.moveItem(at: url, to: newUrl)
            note.overwrite(url: newUrl)
            if UserDataService.instance.pendingTitleChange?.note === note {
                UserDataService.instance.pendingTitleChange = nil
            }
            let settledTitle = note.getTitleWithoutLabel().isEmpty ? value : note.getTitleWithoutLabel()
            updateTitleAndFinishImport(note: note, title: settledTitle)
            if !note.project.isTrash, !note.project.isExternal {
                let rewrote = storage.rewriteIncomingWikilinks(from: oldTitle, to: settledTitle, excluding: newUrl)
                if rewrote {
                    AppEnvironment.current.wikilinkIndex.renameNote(from: oldTitle, to: settledTitle, url: newUrl)
                } else if note.isContentLoaded {
                    AppEnvironment.current.wikilinkIndex.updateNote(title: settledTitle, content: note.content.string, url: newUrl)
                }
            }
        } catch {
            AppDelegate.trackError(error, context: "Note.rename.moveItem")
            note.parseURL()
            let originalTitle = note.getTitleWithoutLabel()
            updateTitleAndFinishImport(note: note, title: originalTitle)
            MiaoYanAlert.show(
                message: I18n.str("Save Failed"),
                informativeText: I18n.str(error.localizedDescription),
                for: view.window
            )
        }
    }

    private func updateTitleAndFinishImport(note: Note, title: String) {
        note.title = title
        titleLabel.setStringValueSafely(title)
        titleLabel.updateNotesTableView()
        UserDataService.instance.focusOnImport = nil
    }

    @IBAction func finderMenu(_ sender: NSMenuItem) {
        // File > Reveal in Finder and the folder menu's Show in Finder share
        // Option-Command-R, and the File menu always wins the key; with the
        // sidebar focused the shortcut means the folder, as the sidebar's own
        // key handling intends.
        if view.window?.firstResponder === storageOutlineView {
            storageOutlineView.revealInFinder(sender)
            return
        }
        if let notes = notesTableView.getSelectedNotes() {
            var urls = [URL]()
            for note in notes {
                urls.append(note.url)
            }
            NSWorkspace.shared.activateFileViewerSelecting(urls)
        }
    }

    @IBAction func pinMenu(_ sender: Any) {
        guard let vc = ViewController.shared() else { return }
        vc.pin(vc.notesTableView.selectedRowIndexes)
    }

    @IBAction func renameMenu(_ sender: Any) {
        guard let vc = ViewController.shared() else { return }
        vc.titleLabel.restoreResponder = vc.view.window?.firstResponder
        switchTitleToEditMode()
    }

    // MARK: - Reload Note from Disk
    @IBAction func reloadCurrentNote(_ sender: Any) {
        guard let vc = ViewController.shared() else { return }
        guard let note = vc.notesTableView.getSelectedNote() else { return }

        // Ensure content is loaded before comparison
        note.ensureContentLoaded()

        // Edits not yet on disk. Comparing the editor with note.content could
        // never differ: textDidChange copies one into the other on every key.
        if note.needsSave {
            vc.showReloadConfirmation(note: note)
            return
        }

        vc.reloadNoteFromDisk(note)
    }

    private func showReloadConfirmation(note: Note) {
        MiaoYanAlert.confirm(
            message: I18n.str("Reload Note"),
            informativeText: I18n.str("You have unsaved changes. Reload will discard them."),
            confirmTitle: I18n.str("Reload"),
            for: view.window
        ) { [weak self] confirmed in
            if confirmed {
                self?.reloadNoteFromDisk(note)
            }
        }
    }

    private func reloadNoteFromDisk(_ note: Note) {
        let oldContent = editArea.string

        // Force reload from disk, dropping the save still waiting to run
        note.discardPendingSave()
        note.forceReload()
        note.loadModifiedLocalAt()

        let newContent = note.content.string

        // Find cursor position at end of changed content
        let cursorPosition = findChangeEndPosition(oldContent: oldContent, newContent: newContent)

        // Update editor (suppressSave: true to prevent overwriting disk content with old editor content)
        refillEditArea(cursor: cursorPosition, force: true, suppressSave: true)

        // Update table row
        notesTableView.reloadRow(note: note)

        // Toast feedback
        toast(message: I18n.str("Note reloaded"), style: .success)
    }

    private func findChangeEndPosition(oldContent: String, newContent: String) -> Int {
        // UTF-16 offset (`NSString`), since `NSTextView.setSelectedRange`
        // indexes UTF-16 code units rather than Swift `Character` clusters.
        let oldUTF16 = Array(oldContent.utf16)
        let newUTF16 = Array(newContent.utf16)
        let minLen = min(oldUTF16.count, newUTF16.count)

        var prefixEnd = 0
        while prefixEnd < minLen && oldUTF16[prefixEnd] == newUTF16[prefixEnd] {
            prefixEnd += 1
        }

        var suffixLen = 0
        while suffixLen < minLen - prefixEnd
            && oldUTF16[oldUTF16.count - 1 - suffixLen] == newUTF16[newUTF16.count - 1 - suffixLen]
        {
            suffixLen += 1
        }

        let rawOffset = newUTF16.count - suffixLen
        let ns = newContent as NSString
        guard rawOffset > 0, rawOffset < ns.length else { return rawOffset }
        return ns.rangeOfComposedCharacterSequence(at: rawOffset).location
    }

    /// Whether `sender` was clicked in the note list's own menu or one of
    /// its submenus. Command-Delete typed in another window (Settings) must
    /// not trash the selected note, but a right-click in the list works
    /// without making the main window key.
    static func isClickInListMenu(_ sender: Any, listMenu: NSMenu?, event: NSEvent.EventType?) -> Bool {
        guard let listMenu, event != .keyDown, var menu = (sender as? NSMenuItem)?.menu else { return false }
        while menu !== listMenu {
            guard let parent = menu.supermenu else { return false }
            menu = parent
        }
        return true
    }

    @IBAction func deleteNote(_ sender: Any) {
        guard let vc = ViewController.shared(),
            vc.view.window?.isKeyWindow == true
                || Self.isClickInListMenu(sender, listMenu: vc.noteMenu, event: NSApp.currentEvent?.type)
        else {
            return
        }

        let isPreviewSearchVisible = vc.editArea.markdownView?.isSearchBarVisible ?? false
        if vc.titleLabel.hasFocus() || vc.editArea.hasFocus() || vc.search.hasFocus() || vc.sessionMagicPPTMode || vc.sessionPresentationMode || vc.editArea.isSearchBarVisible || isPreviewSearchVisible {
            return
        }

        guard let notes = vc.notesTableView.getSelectedNotes() else {
            return
        }

        if let si = vc.getSidebarItem(), si.isTrash() {
            removeForever()
            return
        }

        let selectedRow = vc.notesTableView.selectedRowIndexes.min() ?? -1

        UserDataService.instance.searchTrigger = true

        // A note left behind gets its own failure toast; an Undo toast after
        // it would replace that explanation, so then only Command-Z undoes.
        var someFailed = false
        let onPartialFailure: (Int) -> Void = { failedCount in
            someFailed = true
            DispatchQueue.main.async { [weak vc] in
                guard let vc = vc else { return }
                vc.toast(
                    message: I18n.count("Couldn't move %d note(s) to Trash", failedCount),
                    style: .failure
                )
            }
        }
        vc.storage.removeNotes(
            notes: notes,
            partialFailure: onPartialFailure,
            didRemove: { removedNotes in
                vc.notesTableView.removeAndReselect(
                    notes: removedNotes,
                    originalRow: selectedRow)
            }
        ) { urls in
            if let appd = NSApplication.shared.delegate as? AppDelegate,
                let md = appd.mainWindowController
            {
                let undoManager = md.notesListUndoManager

                // Command-Z is invisible to someone who has never used it, so
                // the delete says where the notes went and offers the same
                // undo, as the iPhone app does.
                if let ntv = vc.notesTableView, let urls, !urls.isEmpty {
                    let way = TrashReturn(urls)
                    TrashUndo.register(on: undoManager, toastIn: someFailed ? nil : vc) {
                        let failed = ntv.unDelete(way)
                        if failed > 0 {
                            vc.toast(message: I18n.count("Couldn't restore %d note(s) from the Trash", failed), style: .failure)
                        }
                    }
                }

                UserDataService.instance.searchTrigger = false
            }

            // Only clear the editor when the list became empty. With a next
            // note auto-selected above, handleSelectionChange has already
            // filled the editor with the new content, so calling clear() now
            // would just blank the editor for one frame before the new fill.
            if vc.notesTableView.noteList.isEmpty {
                vc.editArea.clear()
            }

            // Closing the last opened file takes the Opened row away.
            // Closing the last opened file takes the Opened row away; its row
            // number would now be the Trash's, so All Notes is chosen.
            if vc.storage.openedNotes.isEmpty, vc.getSidebarItem()?.type == .Opened {
                vc.storageOutlineView.reloadSidebar()
                if let row = vc.storageOutlineView.rowForSidebarSelection(type: .All, projectURL: nil, name: nil) {
                    vc.storageOutlineView.selectRowIndexes([row], byExtendingSelection: false)
                }
            }
        }

        NSApp.mainWindow?.makeFirstResponder(vc.notesTableView)
    }

    @IBAction func cleanUnusedAttachments(_ sender: NSMenuItem) {
        guard let vc = ViewController.shared() else {
            return
        }

        storage.findOrphanAttachments { [weak self, weak vc] orphanAttachments in
            guard let self = self, let vc = vc else { return }

            guard let orphanAttachments else {
                vc.toast(message: I18n.str("Some notes could not be read, so no attachments were cleaned"), style: .failure)
                return
            }
            if orphanAttachments.isEmpty {
                vc.toast(message: I18n.str("No unused attachments"))
                return
            }

            MiaoYanAlert.confirm(
                message: I18n.count("Move %d unused attachment(s) to Trash?", orphanAttachments.count),
                confirmTitle: I18n.str("Move to Trash"),
                for: vc.view.window
            ) { confirmed in
                guard confirmed else { return }

                let result = self.storage.removeAttachments(urls: orphanAttachments)

                if !result.removed.isEmpty {
                    NSSound(named: "Pop")?.play()
                    vc.toast(message: I18n.count("Moved %d unused attachment(s) to Trash", result.removed.count), style: .success)
                }

                if !result.failed.isEmpty {
                    MiaoYanAlert.show(
                        message: I18n.str("Some attachments could not be removed"),
                        informativeText: I18n.str("Please try again"),
                        style: .warning,
                        for: vc.view.window
                    )
                }
            }
        }
    }

    @IBAction func duplicate(_ sender: Any) {
        if let notes = notesTableView.getSelectedNotes() {
            for note in notes {
                guard let name = note.getDupeName() else {
                    continue
                }

                // Make sure note.content actually reflects what is on disk
                // before we copy it. Two failure modes the next two lines
                // defend against:
                //   1. The note was never opened in this session, so
                //      isContentLoaded is false and note.content is an
                //      empty NSMutableAttributedString.
                //   2. The active note has unsaved edits sitting in the
                //      1.5s debounce queue; without flushing, the duplicate
                //      contains the previous on-disk version.
                if note === EditTextView.note, shouldUseEditorTextContent {
                    editArea.saveTextStorageContent(to: note)
                }
                note.flushPendingSave()
                if !note.isContentLoaded {
                    note.ensureContentLoaded()
                }
                // An unreadable note would be copied as an empty file; a
                // damaged one is copied with U+FFFD marks, its file untouched.
                if note.readFailed { continue }

                let noteDupe = Note(name: name, project: note.project, type: note.type)
                noteDupe.content = NSMutableAttributedString(attributedString: note.content)

                // Clone images
                if note.type == .markdown, note.container == .none {
                    noteDupe.relocateAttachments(note.getAllImages(), to: note.project)
                }

                noteDupe.save()

                storage.add(noteDupe)
                notesTableView.insertNew(note: noteDupe)
            }
        }
    }

    @IBAction func noteCopy(_ sender: Any) {
        guard let responder = view.window?.firstResponder else { return }

        if self.responder(responder, belongsTo: editArea) {
            editArea.copy(sender)
            return
        }

        if let preview = editArea.markdownView,
            self.responder(responder, belongsTo: preview)
        {
            preview.copySelectionToPasteboard()
            return
        }

        if self.responder(responder, belongsTo: notesTableView) {
            saveTextAtClipboard()
        }
    }

    @IBAction func copyURL(_ sender: Any) {
        if let note = notesTableView.getSelectedNote(),
            let title = note.title.addingPercentEncoding(withAllowedCharacters: AppDelegate.gotoAllowedCharacters)
        {
            let name = "miaoyan://goto/\(title)"
            let pasteboard = NSPasteboard.general
            pasteboard.declareTypes([NSPasteboard.PasteboardType.string], owner: nil)
            pasteboard.setString(name, forType: NSPasteboard.PasteboardType.string)
            toast(message: I18n.str("Note link copied"), style: .success)
        }
    }

    @IBAction func openInTerminal(_ sender: Any) {
        // When invoked from the main menu, `self` may be the App Scene proxy with nil outlets.
        // Always delegate to the real ViewController instance, matching the pattern used by other IBActions.
        guard let vc = ViewController.shared() else { return }
        let path: String
        if let si = vc.getSidebarItem(), !si.isTrash(), let p = si.project {
            path = p.url.path
        } else if let rootURL = storage.getDefault()?.url ?? UserDefaultsManagement.storageUrl {
            path = rootURL.path
        } else {
            return
        }
        let bundleID = Self.preferredTerminalBundleID()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = ["-b", bundleID, path]
        try? process.run()
    }

    static func preferredTerminalBundleID() -> String {
        let candidates = [
            "fun.tw93.kaku",  // Kaku
            "dev.warp.Warp-Stable",  // Warp
            "com.googlecode.iterm2",  // iTerm2
            "net.kovidgoyal.kitty",  // Kitty
            "com.apple.Terminal",  // Terminal (always present)
        ]
        for id in candidates where NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) != nil {
            return id
        }
        return "com.apple.Terminal"
    }

    @IBAction func copyPath(_ sender: Any) {
        guard let notes = notesTableView.getSelectedNotes() else { return }
        let paths = notes.map { $0.url.path }.joined(separator: "\n")
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(paths, forType: .string)
        toast(message: I18n.str("File path copied"), style: .success)
    }

    private func responder(_ responder: NSResponder, belongsTo view: NSView?) -> Bool {
        guard let view else { return false }

        if let responderView = responder as? NSView {
            return responderView === view || responderView.isDescendant(of: view)
        }

        return responder === view
    }

    @IBAction func exportImage(_ sender: Any) {
        exportFile(type: "Image")
    }

    @IBAction func exportHtml(_ sender: Any) {
        exportFile(type: "Html")
    }

    @IBAction func exportPdf(_ sender: Any) {
        exportFile(type: "PDF")
    }

    @IBAction func exportWord(_ sender: Any) {
        exportFile(type: "Word")
    }

    @IBAction func exportMiaoYanPPT(_ sender: Any) {
        guard isMiaoYanPPT(), !sessionIsExportingPPT, !MPreviewView.isExporting else { return }

        // Only enable PPT mode if not already enabled
        let needsDisableAfterExport = !sessionMagicPPTMode
        if needsDisableAfterExport {
            enableMiaoYanPPT()
        }
        shouldDisablePPTAfterExport = needsDisableAfterExport

        // Mark export state
        sessionIsExportingPPT = true

        // The export waits for the deck itself (MPreviewView.deckReadyScript):
        // the page entering PPT reloads, reveal and every diagram. A fixed
        // 1.2s printed Mermaid slides before they were drawn.
        DispatchQueue.main.async {
            self.editArea.markdownView?.exportPPTOptimized(awaitingPrintPage: needsDisableAfterExport)
        }
    }

    @IBAction func textFinder(_ sender: NSMenuItem) {
        guard let vc = ViewController.shared() else { return }

        if !vc.shouldUseEditorTextContent {
            if let webView = vc.editArea.markdownView {
                if vc.editArea.isSearchBarVisible {
                    vc.editArea.hideSearchBar()
                }
                if sender.tag == NSFindPanelAction.next.rawValue {
                    webView.findNext()
                    return
                }
                if sender.tag == NSFindPanelAction.previous.rawValue {
                    webView.findPrevious()
                    return
                }

                if let textFinderAction = NSTextFinder.Action(rawValue: sender.tag) {
                    if textFinderAction == .showReplaceInterface {
                        webView.showSearchBar(mode: .replace)
                        return
                    }
                }

                webView.showSearchBar(mode: .find)
                return
            }
            return
        }

        if let action = NSFindPanelAction(rawValue: UInt(sender.tag)) {
            switch action {
            case .next:
                if !vc.editArea.isSearchBarVisible {
                    vc.editArea.showSearchBar(prefilledText: vc.editArea.currentSearchQuery)
                }
                vc.editArea.findNext()
                return
            case .previous:
                if !vc.editArea.isSearchBarVisible {
                    vc.editArea.showSearchBar(prefilledText: vc.editArea.currentSearchQuery)
                }
                vc.editArea.findPrevious()
                return
            case .setFindString:
                vc.editArea.useSelectionForFind()
                return
            default:
                break
            }
        }

        if let textFinderAction = NSTextFinder.Action(rawValue: sender.tag) {
            switch textFinderAction {
            case .showFindInterface:
                vc.editArea.showSearchBar(prefilledText: nil, mode: .find)
                return
            case .showReplaceInterface:
                vc.editArea.showSearchBar(prefilledText: nil, mode: .replace)
                return
            case .hideFindInterface:
                vc.editArea.hideSearchBar()
                return
            default:
                break
            }
        }

        DispatchQueue.main.async {
            vc.editArea.performTextFinderAction(sender)
        }
    }

    // MARK: - Note Operations
    @objc func moveNote(_ sender: NSMenuItem) {
        let project = sender.representedObject as! Project

        guard let notes = notesTableView.getSelectedNotes() else {
            return
        }

        move(notes: notes, project: project)
    }

    public func move(notes: [Note], project: Project) {
        let selectedRow = notesTableView.selectedRowIndexes.min()
        var movedAny = false
        for note in notes {
            // A file opened from Finder stays in its own folder; moving it
            // would take it out of there without the user meaning to.
            if note.project == project || note.project.isExternal {
                continue
            }

            // Note.move refuses a read-only note or one a file is still being
            // copied into (with its own toast) and can fail on disk; such a
            // note stays where it is, in the list and in the editor.
            let previousURL = note.url
            note.move(toProject: project)
            guard note.url != previousURL else { continue }
            movedAny = true

            if !isFit(note: note, shouldLoadMain: true) {
                notesTableView.removeByNotes(notes: [note])

                if let i = selectedRow, i > -1 {
                    if notesTableView.noteList.count > i {
                        notesTableView.selectRow(i)
                    } else {
                        notesTableView.selectRow(notesTableView.noteList.count - 1)
                    }
                }
            }

            note.invalidateCache()
        }

        if movedAny {
            editArea.clear()
        }
    }

    func createNote(name: String = "", content: String = "", type: NoteType? = nil, project: Project? = nil, load: Bool = false) {
        if exitReadOnlyModeIfNeededBeforeCreatingNote(name: name, content: content, type: type, project: project, load: load) {
            return
        }

        performCreateNote(name: name, content: content, type: type, project: project, load: load)
    }

    private func exitReadOnlyModeIfNeededBeforeCreatingNote(
        name: String,
        content: String,
        type: NoteType?,
        project: Project?,
        load: Bool
    ) -> Bool {
        let retryDelay: TimeInterval

        if sessionMagicPPTMode {
            disableMiaoYanPPT()
            retryDelay = 0.35
        } else if sessionPresentationMode {
            disablePresentation()
            retryDelay = 0.35
        } else if sessionPreviewMode {
            disablePreview()
            retryDelay = 0.2
        } else {
            return false
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + retryDelay) { [weak self] in
            self?.performCreateNote(name: name, content: content, type: type, project: project, load: load)
        }

        return true
    }

    private func performCreateNote(name: String, content: String, type: NoteType?, project: Project?, load: Bool) {
        let vc = self
        let selectedProjects = vc.storageOutlineView.getSidebarProjects()
        var sidebarProject = project ?? selectedProjects?.first
        let text = content

        if sidebarProject == nil {
            let projects = storage.getProjects()
            sidebarProject = projects.first
        }

        guard let project = sidebarProject else {
            return
        }

        let note = Note(name: name, project: project, type: type)
        note.content = NSMutableAttributedString(string: text)
        note.save()

        if let selectedProjects = selectedProjects, !selectedProjects.contains(project) {
            return
        }

        editArea.markdownView?.removeFromSuperview()
        previewScrollView?.documentView = nil
        editArea.markdownView = nil

        guard let editor = editArea else {
            return
        }
        editor.subviews.removeAll(where: { $0.isKind(of: MPreviewView.self) })

        // Set flag to prevent edit area updates during note creation
        UserDataService.instance.isCreatingNote = true

        // Prepare for new note creation - ensure clean state
        prepareForNoteCreation()

        // Set new note content through publishStorage so the buffer owner
        // moves together with EditTextView.note. A keystroke can land before
        // the async fill() republishes ownership; with a stale owner the
        // textDidChange guard would refuse the save and the fill overwrite
        // would silently drop the typed input.
        editArea.publishStorage(NSAttributedString(string: text), owner: note)
        EditTextView.note = note
        emptyEditAreaView.isHidden = true

        if !name.isEmpty {
            UserDataService.instance.isUpdatingTitle = true
            titleLabel.setStringValueSafely(note.getTitleWithoutLabel())
            UserDataService.instance.isUpdatingTitle = false
        }

        if !text.isEmpty {
            let fillOptions = FillOptions(
                highlight: false,
                saveTyping: false,
                force: true,
                needScrollToCursor: false,
                previewOnly: false,
                animatePreview: false
            )
            editArea.fill(note: note, options: fillOptions)
            if sessionSplitMode {
                editArea.markdownView?.setSplitChrome(true)
            }
        } else if sessionSplitMode {
            let previewOptions = FillOptions(
                highlight: false,
                saveTyping: true,
                force: true,
                needScrollToCursor: false,
                previewOnly: true,
                animatePreview: false
            )
            editArea.fill(note: note, options: previewOptions)
            editArea.markdownView?.setSplitChrome(true)
        }

        if name.isEmpty {
            // Move focus into the title field in the same frame, so the cursor is
            // already blinking by the time the table reload finishes.
            titleLabel.editModeOn()
        } else {
            view.window?.makeFirstResponder(editArea)
        }

        // Update table and handle completion
        updateTable {
            DispatchQueue.main.async {
                // Clear the flag before final setup
                UserDataService.instance.isCreatingNote = false
                self.completeNoteCreation(for: note)
            }
        }
    }

    // Prepare UI state for new note creation
    private func prepareForNoteCreation() {
        notesTableView.deselectNotes()
        search.stringValue.removeAll()

        // Drop any half-edited title from the previous note so it cannot bleed
        // into the new note via pendingTitleChange or controlTextDidEndEditing.
        UserDataService.instance.pendingTitleChange = nil

        // Keep the title bar visible (we may be coming back from preview / PPT
        // where it was hidden) and clear the previous title in the same frame
        // as the editor body, so users never see the old title on a new note.
        titleBarView.isHidden = false
        titleBarView.alphaValue = 1
        titleLabel.isHidden = false
        titleLabel.alphaValue = 1
        titleLabel.isEditable = true

        // Force the height constraint back to the layout-driven value (40
        // or 64 depending on notelist width). PPT entry sets this to 0 and
        // a non-clean exit can leave it stuck, which makes the title bar
        // collapse to invisible even with isHidden=false. Restart fixes it
        // because storyboard re-applies the initial 52, but a Cmd+N path
        // should self-heal too.
        checkTitlebarTopConstraint()

        UserDataService.instance.isUpdatingTitle = true
        titleLabel.setStringValueSafely("")
        UserDataService.instance.isUpdatingTitle = false
    }

    // Complete final setup for newly created note
    private func completeNoteCreation(for note: Note) {
        guard let index = notesTableView.getIndex(note) else {
            return
        }

        notesTableView.selectRow(index, suppressSideEffects: true)
        DispatchQueue.main.async { [weak self] in
            self?.notesTableView.scrollRowToVisible(index)
        }
    }

    private func removeForever() {
        guard let vc = ViewController.shared() else { return }
        guard let notes = vc.notesTableView.getSelectedNotes() else { return }
        guard let window = MainWindowController.shared() else { return }

        MiaoYanAlert.confirm(
            message: I18n.count("Move %d note(s) to the system Trash?", notes.count),
            confirmTitle: I18n.str("Move to Trash"),
            for: window
        ) { confirmed in
            if confirmed {
                let selectedRow = vc.notesTableView.selectedRowIndexes.min() ?? -1
                let onPartialFailure: (Int) -> Void = { failedCount in
                    DispatchQueue.main.async {
                        vc.toast(
                            message: I18n.count("Couldn't move %d note(s) to Trash", failedCount),
                            style: .failure
                        )
                    }
                }
                vc.storage.removeNotes(
                    notes: notes,
                    partialFailure: onPartialFailure,
                    didRemove: { removedNotes in
                        vc.notesTableView.removeAndReselect(
                            notes: removedNotes,
                            originalRow: selectedRow)
                    }
                ) { _ in
                    DispatchQueue.main.async {
                        vc.storageOutlineView.reloadSidebar()
                        if vc.getSidebarItem() == nil {
                            vc.storageOutlineView.selectRowIndexes([0], byExtendingSelection: false)
                            vc.notesTableView.selectRow(0)
                        }
                        if vc.notesTableView.noteList.isEmpty {
                            vc.editArea.clear()
                        }
                    }
                }
            }
        }
    }

    func pin(_ selectedRows: IndexSet) {
        guard !selectedRows.isEmpty, filteredNoteList != nil else {
            return
        }
        // Row moves are computed against what the table shows. filteredNoteList
        // keeps storage order when the filter is empty, so its indexes are not
        // table rows and unpinning animated the wrong row. It also still holds
        // notes a delete has just taken out of the table, so the new order is
        // sorted from the table's own list: a resorted list one note longer
        // than `state` sent a row past its end and trapped.
        var state = notesTableView.noteList
        let notes = state

        var updatedNotes = [(Int, Note)]()
        for row in selectedRows {
            guard let rowView = notesTableView.rowView(atRow: row, makeIfNecessary: false) as? NoteRowView,
                let cell = rowView.view(atColumn: 0) as? NoteCellView,
                let note = cell.objectValue as? Note
            else {
                continue
            }

            updatedNotes.append((row, note))
            note.togglePin()
            cell.renderPin()
        }

        let resorted = storage.sortNotes(noteList: notes, filter: search.stringValue)
        let indexes = updatedNotes.compactMap { _, note in
            resorted.firstIndex(where: { $0 === note })
        }
        let newIndexes = IndexSet(indexes)

        notesTableView.beginUpdates()
        let nowPinned = updatedNotes.filter { _, note in
            note.isPinned
        }
        for (row, note) in nowPinned {
            guard let newRow = resorted.firstIndex(where: { $0 === note }) else {
                continue
            }
            notesTableView.moveRow(at: row, to: newRow)
            let toMove = state.remove(at: row)
            state.insert(toMove, at: newRow)
        }

        let nowUnpinned =
            updatedNotes
            .filter { _, note -> Bool in
                !note.isPinned
            }
            .compactMap { _, note -> (Int, Note)? in
                guard let curRow = state.firstIndex(where: { $0 === note }) else {
                    return nil
                }
                return (curRow, note)
            }
        for (row, note) in nowUnpinned.reversed() {
            guard let newRow = resorted.firstIndex(where: { $0 === note }) else {
                continue
            }
            notesTableView.moveRow(at: row, to: newRow)
            let toMove = state.remove(at: row)
            state.insert(toMove, at: newRow)
        }

        notesTableView.noteList = resorted
        notesTableView.endUpdates()
        // Every row redrawn from the new order, so a click always opens the
        // note the row shows.
        notesTableView.reloadData()
        notesTableView.selectRowIndexes(newIndexes, byExtendingSelection: false)
        filteredNoteList = resorted
    }

    @objc func switchTitleToEditMode() {
        guard let vc = ViewController.shared() else {
            return
        }

        vc.titleLabel.editModeOn()
    }

    // MARK: - File Operations
    @discardableResult
    public func copy(project: Project, url: URL) -> URL? {
        Self.importCopy(of: url, into: project)
    }

    /// Copies an imported file into `project`, naming it "Copy", "Copy 2"
    /// and so on when the name is taken. Nil, and reported, when the copy
    /// failed for any other reason: the URL it used to return anyway named
    /// no file, and the import focused or listed a note that was not there.
    static func importCopy(of url: URL, into project: Project) -> URL? {
        let manager = FileManager.default
        let baseName = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        var destination = project.url.appendingPathComponent(url.lastPathComponent)
        var copyNumber = 1

        while true {
            // Read before the copy: a copy that fails partway can leave a
            // partial file, which is not a name someone else took.
            let existed = manager.fileExists(atPath: destination.path)
            do {
                try manager.copyItem(at: url, to: destination)
                return destination
            } catch {
                // A taken name does not always fail as "file exists": a
                // locked file there fails as a permission error. Each try is
                // a new name, so the search ends at the first name that is
                // free yet cannot be written.
                let taken = (error as? CocoaError)?.code == .fileWriteFileExists || existed
                guard taken else {
                    // The name was free, so what is there now is this copy's
                    // part: a folder (a text bundle) copied up to the file it
                    // could not read, which the library listed as a note. It
                    // goes to the Trash rather than away: `existed` was read
                    // before the copy, so nothing here is deleted for good.
                    if (try? destination.checkResourceIsReachable()) == true {
                        do {
                            try manager.trashItem(at: destination, resultingItemURL: nil)
                        } catch let removal {
                            AppDelegate.trackError(removal, context: "ViewController.importCopy partial")
                        }
                    }
                    AppDelegate.trackError(error, context: "ViewController.importCopy")
                    return nil
                }
                let copyName = copyNumber == 1 ? baseName + " Copy" : baseName + " Copy \(copyNumber)"
                destination = project.url.appendingPathComponent(copyName).appendingPathExtension(ext)
                copyNumber += 1
            }
        }
    }

    // MARK: - Menu Management
    func loadMoveMenu() {
        guard let vc = ViewController.shared(), let note = vc.notesTableView.getSelectedNote() else { return }

        let moveTitle = I18n.str("Move")
        if let prevMenu = noteMenu.item(withTitle: moveTitle) {
            noteMenu.removeItem(prevMenu)
        }

        let historyTitle = I18n.str("Version History")
        if let prevHistory = noteMenu.item(withTitle: historyTitle) {
            noteMenu.removeItem(prevHistory)
        }

        let openFolderTitle = I18n.str("Open Containing Folder")
        if let prevOpenFolder = noteMenu.item(withTitle: openFolderTitle) {
            noteMenu.removeItem(prevOpenFolder)
        }

        let moveMenuItem = NSMenuItem()
        moveMenuItem.title = I18n.str("Move")
        moveMenuItem.setIdentifier("noteMenu.move")

        if #available(macOS 11.0, *),
            let symbolName = MenuIconRegistry.symbol(for: moveMenuItem),
            let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: moveMenuItem.title)
        {
            image.isTemplate = true
            moveMenuItem.image = image
        }

        if !note.isTrash() {
            let historyItem = NSMenuItem()
            historyItem.title = historyTitle
            historyItem.action = #selector(vc.showVersionHistory(_:))
            historyItem.keyEquivalent = "H"
            historyItem.keyEquivalentModifierMask = [.command]
            if #available(macOS 11, *) {
                historyItem.image = NSImage(systemSymbolName: "clock.arrow.circlepath", accessibilityDescription: nil)
            }
            noteMenu.addItem(historyItem)
        }

        // A file opened from outside the library stays in its own folder;
        // offer a direct jump into that folder instead of Move (#597).
        if note.project.isExternal {
            if vc.notesTableView.selectedRowIndexes.count <= 1 {
                noteMenu.addItem(Self.makeOpenExternalFolderMenuItem(target: vc))
            }
            return
        }
        noteMenu.addItem(moveMenuItem)
        let moveMenu = NSMenu()

        if !note.isTrash() {
            let trashMenu = NSMenuItem()
            trashMenu.title = I18n.str("Trash")
            trashMenu.action = #selector(vc.deleteNote(_:))
            trashMenu.tag = 555
            if #available(macOS 11.0, *) {
                trashMenu.image = NSImage(systemSymbolName: "trash", accessibilityDescription: "Trash")
            }
            moveMenu.addItem(trashMenu)
            moveMenu.addItem(NSMenuItem.separator())
        }

        // The folders are filled in when the submenu opens: listing every
        // folder reads the disk, and this runs on every sidebar reload.
        moveMenu.autoenablesItems = false
        moveMenu.delegate = MoveMenuFiller.shared

        let personalSelection = [
            "noteMove.rename"
        ]

        for menu in noteMenu.items {
            if let identifier = menu.identifier?.rawValue,
                personalSelection.contains(identifier)
            {
                menu.isHidden = (vc.notesTableView.selectedRowIndexes.count > 1)
            }
        }

        if #available(macOS 11.0, *) {
            moveMenu.applyMenuIcons()
            noteMenu.applyMenuIcons()
        }

        noteMenu.setSubmenu(moveMenu, for: moveMenuItem)
    }

    @IBAction func showVersionHistory(_ sender: Any) {
        guard let note = notesTableView.getSelectedNote() else { return }
        NoteVersionManager.shared.saveVersionIfNeeded(for: note, force: false) { [weak self] in
            guard let self else { return }
            let controller = VersionHistoryViewController(note: note)
            self.presentAsSheet(controller)
        }
    }

    static func makeOpenExternalFolderMenuItem(target: AnyObject?) -> NSMenuItem {
        let title = I18n.str("Open Containing Folder")
        let item = NSMenuItem()
        item.title = title
        item.setIdentifier("noteMenu.openFolder")
        item.target = target
        item.action = #selector(ViewController.openExternalNoteFolder(_:))
        if #available(macOS 11, *) {
            let image = NSImage(systemSymbolName: "folder", accessibilityDescription: title)
            image?.isTemplate = true
            item.image = image
        }
        return item
    }

    @IBAction func openExternalNoteFolder(_ sender: Any) {
        guard let note = notesTableView.getSelectedNote(), note.project.isExternal else { return }
        let folder = note.project.url
        guard FileManager.default.directoryExists(atUrl: folder) else {
            toast(message: I18n.str("Folder or file no longer exists"), style: .failure)
            return
        }
        if (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) != nil {
            openSingleLocation(note.url)
            return
        }
        guard let window = view.window else { return }
        let panel = NSOpenPanel()
        panel.directoryURL = folder
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.message = I18n.str("Allow MiaoYan to open this folder")
        panel.prompt = I18n.str("Allow")
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK, let grantedURL = panel.url else { return }
            self.storage.rememberOpenedFolder(grantedURL)
            let resolvedGranted = grantedURL.resolvingSymlinksInPath().standardizedFileURL.path
            let resolvedFolder = folder.resolvingSymlinksInPath().standardizedFileURL.path
            self.openSingleLocation(resolvedGranted == resolvedFolder ? note.url : grantedURL)
        }
    }

    // MARK: - Clipboard Operations
    public func saveTextAtClipboard() {
        if let note = notesTableView.getSelectedNote() {
            let pasteboard = NSPasteboard.general
            pasteboard.declareTypes([NSPasteboard.PasteboardType.string], owner: nil)
            pasteboard.setString(note.content.string, forType: NSPasteboard.PasteboardType.string)
        }
    }

    // MARK: - Utility Methods
    func activeShortcut() {
        guard let mainWindow = MainWindowController.shared() else {
            return
        }

        if NSApplication.shared.isActive,
            !NSApplication.shared.isHidden,
            !mainWindow.isMiniaturized
        {
            NSApplication.shared.hide(nil)
            return
        }

        NSApp.activate(ignoringOtherApps: true)
        mainWindow.makeKeyAndOrderFront(self)
    }

    public func replace(validateString: String, regex: String, content: String) -> String {
        Self.replace(validateString: validateString, regex: regex, content: content)
    }

    static func replace(validateString: String, regex: String, content: String) -> String {
        do {
            let RE = try NSRegularExpression(pattern: regex, options: .caseInsensitive)
            let modified = RE.stringByReplacingMatches(in: validateString, options: .reportProgress, range: NSRange(location: 0, length: validateString.count), withTemplate: content)
            return modified
        } catch {
            return validateString
        }
    }

    // MARK: - Keyboard Event Handling
    func handleTitleReturn() -> Bool {
        guard titleLabel.hasFocus() else { return true }
        // The local key monitor runs before the input method. Let Return
        // confirm marked text (including English typed through a CJK IME)
        // without changing the field editor's focus.
        if let fieldEditor = titleLabel.currentEditor() as? NSTextView, fieldEditor.hasMarkedText() {
            return true
        }
        // Preserve the existing Return behavior for Japanese locales.
        if UserDefaultsManagement.defaultLanguage != 0x02 {
            focusEditArea()
        }
        return false
    }

    // swiftlint:disable:next cyclomatic_complexity
    public func handleKeyDown(with event: NSEvent) -> Bool {
        guard let mw = MainWindowController.shared() else {
            return false
        }

        guard alert == nil else {
            if event.keyCode == kVK_Escape, let unwrapped = alert {
                mw.endSheet(unwrapped.window)
                alert = nil
            }

            return true
        }

        if event.modifierFlags.contains(.command),
            event.modifierFlags.contains(.shift),
            !event.modifierFlags.contains(.control),
            event.keyCode == kVK_ANSI_H
        {
            showVersionHistory(self)
            return false
        }

        if event.modifierFlags.contains(.shift), event.modifierFlags.contains(.control), event.keyCode == kVK_ANSI_H {
            exportHtml(self)
            return false
        }

        if event.modifierFlags.contains(.shift), event.modifierFlags.contains(.control), !event.modifierFlags.contains(.option), event.keyCode == kVK_ANSI_W {
            exportWord(self)
            return false
        }

        if event.keyCode == kVK_Escape {
            if sessionMagicPPTMode {
                disableMiaoYanPPT()
                return false
            } else if sessionPresentationMode {
                disablePresentation()
                return false
            }
        }

        let hasMarkedComposition = (view.window?.firstResponder as? NSTextView)?.hasMarkedText() == true

        if event.keyCode == kVK_Delete, event.modifierFlags.contains(.command), search.hasFocus(), !hasMarkedComposition {
            search.stringValue.removeAll()
            configureNotesList()
            return false
        }

        if event.keyCode == kVK_Escape, search.hasFocus(), !hasMarkedComposition {
            search.stringValue.removeAll()
            configureNotesList()
            return false
        }

        if event.keyCode == kVK_Escape, titleLabel.hasFocus(), !hasMarkedComposition {
            focusEditArea()
            return false
        }

        if event.keyCode == kVK_Delete, event.modifierFlags.contains(.command), editArea.hasFocus(), shouldUseEditorTextContent, !hasMarkedComposition {
            editArea.deleteToBeginningOfLine(nil)
            return false
        }

        if event.keyCode == kVK_Delete, event.modifierFlags.contains(.command), titleLabel.hasFocus(), shouldUseEditorTextContent, !hasMarkedComposition {
            updateTitle(newTitle: "")
            return false
        }

        if event.keyCode == kVK_ANSI_D, event.modifierFlags.contains(.command), editArea.hasFocus() {
            return false
        }

        if event.keyCode == kVK_ANSI_Z, event.modifierFlags.contains(.command), titleLabel.hasFocus() {
            let currentNote = notesTableView.getSelectedNote()
            updateTitle(newTitle: currentNote?.getTitleWithoutLabel() ?? I18n.str("Untitled Note"))
            return false
        }

        if event.keyCode == kVK_ANSI_Z, event.modifierFlags.contains(.command), editArea.hasFocus(), formatContent != "" {
            if let note = notesTableView.getSelectedNote(), note.content.string == formatContent {
                let cursor = editArea.selectedRanges[0].rangeValue.location
                DispatchQueue.main.async {
                    self.editArea.setSelectedRange(NSRange(location: cursor, length: 0))
                }
                formatContent = ""
            }
        }

        if event.modifierFlags.contains(.command), event.modifierFlags.contains(.option), event.keyCode == kVK_ANSI_I, !sessionPresentationMode {
            toggleInfo()
            return false
        }

        if event.modifierFlags.contains(.command), event.modifierFlags.contains(.option), event.keyCode == kVK_ANSI_U {
            copyURL(self)
            return false
        }

        // The note list's context menu shows Option-Command-C for Copy Path,
        // and a context menu's key equivalents never fire on their own.
        if event.modifierFlags.contains(.command), event.modifierFlags.contains(.option), event.keyCode == kVK_ANSI_C {
            copyPath(self)
            return false
        }

        // ⌘= zoom-in alias (no Shift). The View-menu item carries "+" so ⌘+
        // (⌘⇧=) routes through the menu; this branch adds the bare ⌘= without
        // double-firing, since no menu item binds the "=" key.
        if event.modifierFlags.contains(.command),
            !event.modifierFlags.contains(.shift),
            !event.modifierFlags.contains(.option),
            !event.modifierFlags.contains(.control),
            event.keyCode == kVK_ANSI_Equal
        {
            zoomInFontSize(self)
            return false
        }

        if event.keyCode == kVK_ANSI_W, event.modifierFlags.contains(.command), event.modifierFlags.contains(.shift) {
            if UserDefaultsManagement.isSingleMode, UserDefaultsManagement.canUseMenu {
                exitSingleMode()
            }
            return false
        }

        // Up/Down arrow navigation in notes list. With Shift the table's own
        // key handling extends the selection, which selecting one row undid.
        if event.keyCode == kVK_UpArrow || event.keyCode == kVK_DownArrow, !event.modifierFlags.contains(.shift) {
            if let fr = mw.firstResponder, fr.isKind(of: NotesTableView.self), !event.modifierFlags.contains(.command) {
                if event.keyCode == kVK_UpArrow {
                    notesTableView.selectPrev()
                } else {
                    notesTableView.selectNext()
                }
                return false
            }
        }

        // Return / Cmd + Return navigation
        if event.keyCode == kVK_Return {
            if let fr = NSApp.mainWindow?.firstResponder, alert == nil {
                // Ensure selection handling works correctly in PPT mode
                if sessionMagicPPTMode {
                    DispatchQueue.main.async {
                        self.editArea.markdownView!.evaluateJavaScript("Reveal.toggleOverview();", completionHandler: nil)
                    }
                    return false
                }

                if event.modifierFlags.contains(.command) {
                    if fr.isKind(of: NotesTableView.self) {
                        NSApp.mainWindow?.makeFirstResponder(storageOutlineView)
                        return false
                    }
                } else {
                    if fr.isKind(of: SidebarProjectView.self) {
                        notesTableView.selectNext()
                        NSApp.mainWindow?.makeFirstResponder(notesTableView)
                        return false
                    }

                    if fr.isKind(of: NotesTableView.self), shouldUseEditorTextContent {
                        NSApp.mainWindow?.makeFirstResponder(editArea)
                        return false
                    }

                    return handleTitleReturn()
                }
            }

            return true
        }

        // Tab / Control + Tab
        if event.keyCode == kVK_Tab {
            if event.modifierFlags.contains(.control) {
                notesTableView.window?.makeFirstResponder(notesTableView)
                return true
            }

            if let fr = NSApp.mainWindow?.firstResponder, fr.isKind(of: NotesTableView.self) {
                NSApp.mainWindow?.makeFirstResponder(notesTableView)
                return false
            }

            // Handle TAB in title field - save and switch to editor
            if let fieldEditor = NSApp.mainWindow?.firstResponder as? NSTextView,
                titleLabel.hasFocus()
            {
                if fieldEditor.hasMarkedText() {
                    return true
                }
                saveTitleSafely()
                focusEditArea()
                return false
            }
        }

        // Focus search bar on ESC
        if event.characters == ".",
            event.modifierFlags.contains(.command),

            NSApplication.shared.mainWindow == NSApplication.shared.keyWindow
        {
            UserDataService.instance.resetLastSidebar()

            if let view = NSApplication.shared.mainWindow?.firstResponder as? NSTextView, let textField = view.superview?.superview, textField.isKind(of: NameTextField.self) {
                NSApp.mainWindow?.makeFirstResponder(notesTableView)
                return false
            }

            if editArea.isSearchBarVisible || (editArea.markdownView?.isSearchBarVisible ?? false) {
                cancelTextSearch()
                return false
            }

            // Renaming is in progress
            if titleLabel.isEditable {
                titleLabel.window?.makeFirstResponder(notesTableView)
                return false
            }

            UserDefaultsManagement.lastProject = 0
            UserDefaultsManagement.lastSelectedURL = nil

            notesTableView.scroll(.zero)

            let hasSelectedNotes = notesTableView.selectedRow > -1
            let hasSelectedBarItem = storageOutlineView.selectedRow > -1

            if hasSelectedBarItem, hasSelectedNotes {
                UserDefaultsManagement.lastProject = 0
                UserDataService.instance.isNotesTableEscape = true
                notesTableView.deselectAll(nil)
                NSApp.mainWindow?.makeFirstResponder(search)
                return false
            }

            storageOutlineView.deselectAll(nil)
            cleanSearchAndEditArea()

            return true
        }

        if event.keyCode == kVK_ANSI_F, event.modifierFlags.contains(.command), !event.modifierFlags.contains(.shift), !event.modifierFlags.contains(.control) {
            if notesTableView.getSelectedNote() != nil {
                // If in preview mode, use WebView search instead of exiting preview
                if !shouldUseEditorTextContent {
                    if let webView = editArea.markdownView {
                        webView.showSearchBar()
                        return true
                    }
                }
                // Otherwise use editor search
                editArea.showSearchBar(prefilledText: nil)
                return true
            }
        }

        if event.keyCode == kVK_ANSI_Slash, event.modifierFlags.contains(.command), !event.modifierFlags.contains(.shift), !event.modifierFlags.contains(.control) {
            if notesTableView.getSelectedNote() != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    if self.titleLabel.isEditable {
                        self.fileName(self.titleLabel)
                    }
                }
                NSApp.mainWindow?.makeFirstResponder(search)
                return true
            }
        }

        if event.modifierFlags.contains(.command), event.keyCode == kVK_ANSI_S {
            if titleLabel.isEditable {
                fileName(titleLabel)
            }
            // Force flush of the 1.5s debounce queue so the user can rely
            // on Cmd+S as a hard-save point instead of a rename shortcut.
            // Toast only when something was actually flushed; otherwise a
            // user spamming Cmd+S sees a constant stream of "Saved" toasts
            // even when there is nothing pending.
            // In preview the hidden buffer is older than a ticked task.
            if let activeNote = EditTextView.note, shouldUseEditorTextContent {
                editArea.saveTextStorageContent(to: activeNote)
            }
            let hadUnsavedChanges = storage.noteList.contains { $0.needsSave }
            let allSaved = storage.flushPendingSaves()
            if hadUnsavedChanges, allSaved {
                toast(message: I18n.str("Saved"), style: .success)
            } else if !allSaved {
                // The save sheet shows once per failing note; a deliberate
                // Command-S still has to say it did not save.
                toast(message: I18n.str("Save Failed"), style: .failure)
            }
            return false
        }

        if let fr = mw.firstResponder, !fr.isKind(of: EditTextView.self), !fr.isKind(of: NSTextView.self), !event.modifierFlags.contains(.command),
            !event.modifierFlags.contains(.control)
        {
            if let char = event.characters {
                let newSet = CharacterSet(charactersIn: char)
                if newSet.isSubset(of: CharacterSet.alphanumerics) {
                    _ = search.becomeFirstResponder()
                }
            }
        }

        return true
    }

    // MARK: - Info Panel Management
    func toggleInfo() {
        if popoverVisible {
            popover.performClose(nil)
        } else {
            showInfo("")
        }
    }

    private var popoverVisible: Bool {
        popover.isShown
    }

    func toastInSingleMode() {
        toast(message: I18n.str("Press ⌘⇧W to leave single-file mode"))
    }
}

/// Fills the note menu's Move submenu each time it opens, with the library
/// and then every folder in the sidebar's order, each subfolder indented
/// under its parent (#579). A folder every selected note is already in is
/// shown but cannot be picked, so the tree keeps its shape.
@MainActor
final class MoveMenuFiller: NSObject, NSMenuDelegate {
    static let shared = MoveMenuFiller()
    /// Marks the items this filler adds, so the next fill replaces them and
    /// leaves the Trash item above them.
    static let itemTag = 556

    func menuNeedsUpdate(_ menu: NSMenu) {
        for item in menu.items where item.tag == Self.itemTag {
            menu.removeItem(item)
        }
        guard let vc = ViewController.shared(), let notes = vc.notesTableView.getSelectedNotes(), !notes.isEmpty else { return }
        for item in Self.items(for: notes, destinations: Sidebar().moveDestinations(), target: vc) {
            menu.addItem(item)
        }
    }

    static func items(
        for notes: [Note], destinations: (libraries: [Project], folders: [Storage.FolderTreeEntry]), target: AnyObject?,
        action: Selector = #selector(ViewController.moveNote(_:))
    ) -> [NSMenuItem] {
        let current = Set(notes.map { ObjectIdentifier($0.project) })
        func item(_ project: Project, depth: Int) -> NSMenuItem {
            let item = NSMenuItem(title: project.label, action: action, keyEquivalent: "")
            item.target = target
            item.tag = itemTag
            item.representedObject = project
            item.indentationLevel = min(depth, 15)
            item.isEnabled = !current.contains(ObjectIdentifier(project)) || current.count > 1
            item.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
            return item
        }
        var items = destinations.libraries.map { item($0, depth: 0) }
        if !items.isEmpty, !destinations.folders.isEmpty {
            let separator = NSMenuItem.separator()
            separator.tag = itemTag
            items.append(separator)
        }
        items += destinations.folders.map { item($0.project, depth: $0.depth) }
        return items
    }
}

/// Fills File > Open Recent each time it opens with recently opened external
/// folders and Markdown files so switching between directories takes one click.
@MainActor
final class RecentLocationsMenuFiller: NSObject, NSMenuDelegate {
    static let shared = RecentLocationsMenuFiller()

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let entries = UserDefaultsManagement.recentSingleLocations
        let target: AnyObject? = ViewController.shared()
        for item in Self.items(for: entries, target: target) {
            menu.addItem(item)
        }
    }

    static func items(
        for entries: [UserDefaultsManagement.RecentSingleLocation],
        target: AnyObject?
    ) -> [NSMenuItem] {
        guard !entries.isEmpty else {
            let empty = NSMenuItem(title: I18n.str("No Recent Locations"), action: nil, keyEquivalent: "")
            empty.isEnabled = false
            return [empty]
        }

        let names = entries.map { URL(fileURLWithPath: $0.path).lastPathComponent }
        var nameCounts: [String: Int] = [:]
        for name in names { nameCounts[name, default: 0] += 1 }

        let activeSinglePath =
            UserDefaultsManagement.isSingleMode
            ? UserDefaultsManagement.singleModeURL?.resolvingSymlinksInPath().path
            : nil

        var result: [NSMenuItem] = []
        for entry in entries {
            let url = URL(fileURLWithPath: entry.path)
            let name = url.lastPathComponent
            let title: String
            if (nameCounts[name] ?? 0) > 1 {
                let parent = url.deletingLastPathComponent().lastPathComponent
                title = parent.isEmpty ? name : "\(name) (\(parent))"
            } else {
                title = name
            }
            let item = NSMenuItem(
                title: title,
                action: #selector(ViewController.openRecentLocation(_:)),
                keyEquivalent: ""
            )
            item.target = target
            item.representedObject = entry
            item.toolTip = (entry.path as NSString).abbreviatingWithTildeInPath
            if let activeSinglePath, activeSinglePath == entry.path {
                item.state = .on
            }
            let isDir = FileManager.default.directoryExists(atUrl: url)
            if let icon = NSImage(systemSymbolName: isDir ? "folder" : "doc.text", accessibilityDescription: nil) {
                icon.isTemplate = true
                item.image = icon
            }
            result.append(item)
        }

        result.append(.separator())
        let clearItem = NSMenuItem(
            title: I18n.str("Clear Menu"),
            action: #selector(ViewController.clearRecentLocations(_:)),
            keyEquivalent: ""
        )
        clearItem.target = target
        result.append(clearItem)
        return result
    }
}
