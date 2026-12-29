import Cocoa
import MiaoYanCore

// MARK: - Search Parameters
private struct SearchParameters: Sendable {
    let filter: String
    let originalFilter: String
    let projects: [Project]?
    let type: SidebarItemType?
    let sidebarName: String?
    let suppressAutoSelection: Bool
}

private struct NoteSearchResult {
    let note: Note
    let priority: Int
    let modifiedAt: Date
}

private struct UpdateContext {
    let isSearch: Bool
    let searchParams: SearchParameters
    let operation: Operation
    let completion: () -> Void
}

extension Note {
    fileprivate var searchTitle: String {
        (title.isEmpty ? url.deletingPathExtension().lastPathComponent : title).lowercased()
    }
}

/// Lets the background matcher poll the search operation's cancellation.
/// `Operation.isCancelled` is documented as thread-safe.
private struct SearchCancellation: @unchecked Sendable {
    private let operation: Operation
    init(_ operation: Operation) { self.operation = operation }
    var isCancelled: Bool { operation.isCancelled }
}

private final class AsyncSearchOperation: Operation, @unchecked Sendable {
    var task: ((@escaping () -> Void) -> Void)?

    private let stateLock = NSLock()
    private var _isExecuting = false
    private var _isFinished = false

    override var isAsynchronous: Bool { true }

    override var isExecuting: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _isExecuting
    }

    override var isFinished: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _isFinished
    }

    override func start() {
        if isCancelled {
            finish()
            return
        }

        setExecuting(true)
        guard let task = task else {
            finish()
            return
        }
        task { [weak self] in
            self?.finish()
        }
    }

    private func setExecuting(_ executing: Bool) {
        willChangeValue(forKey: "isExecuting")
        stateLock.lock()
        _isExecuting = executing
        stateLock.unlock()
        didChangeValue(forKey: "isExecuting")
    }

    private func setFinished(_ finished: Bool) {
        willChangeValue(forKey: "isFinished")
        stateLock.lock()
        _isFinished = finished
        stateLock.unlock()
        didChangeValue(forKey: "isFinished")
    }

    private func finish() {
        if isFinished {
            return
        }
        setExecuting(false)
        setFinished(true)
    }
}

// MARK: - Data Management
extension ViewController {

    // MARK: - Search and Filtering
    func updateTable(
        search: Bool = false,
        searchText: String? = nil,
        sidebarItem: SidebarItem? = nil,
        projects: [Project]? = nil,
        suppressAutoSelection: Bool = false,
        completion: @escaping @MainActor @Sendable () -> Void = {}
    ) {
        let searchParams = prepareSearchParameters(
            searchText: searchText,
            sidebarItem: sidebarItem,
            projects: projects,
            suppressAutoSelection: suppressAutoSelection
        )

        // Ensure notes are loaded for the selected project(s)
        if let projects = searchParams.projects {
            for project in projects {
                if project.isTrash {
                    storage.retireMissingNotes(in: project)
                }
                storage.loadMissingNotes(for: project)
            }
        }

        let timestamp = Date().toMillis()

        self.search.timestamp = timestamp
        searchQueue.cancelAllOperations()

        let operation = createSearchOperation(
            searchParams: searchParams,
            isSearch: search,
            completion: completion
        )

        searchQueue.addOperation(operation)
    }

    private func prepareSearchParameters(
        searchText: String?,
        sidebarItem: SidebarItem?,
        projects: [Project]?,
        suppressAutoSelection: Bool
    ) -> SearchParameters {
        var finalSidebarItem = sidebarItem
        var finalProjects = projects
        var sidebarName: String?

        let singleModeUrl =
            UserDefaultsManagement.singleModeURL
            ?? URL(fileURLWithPath: UserDefaultsManagement.singleModePath).resolvingSymlinksInPath()
        let isSingleModeDirectory =
            UserDefaultsManagement.isSingleMode && FileManager.default.directoryExists(atUrl: singleModeUrl)

        if searchText == nil,
            UserDefaultsManagement.isSingleMode,
            finalProjects == nil
        {
            if !FileManager.default.directoryExists(atUrl: singleModeUrl),
                let project = storage.getProjectBy(url: singleModeUrl)
            {
                finalProjects = [project]
            }
        }

        if searchText == nil {
            if finalProjects == nil {
                finalProjects = storageOutlineView.getSidebarProjects()
            }
            if finalSidebarItem == nil {
                finalSidebarItem = getSidebarItem()
            }
            sidebarName = finalSidebarItem?.getName()
        }

        if searchText == nil,
            isSingleModeDirectory,
            finalSidebarItem?.type == .All,
            let rootProject = storage.getRootProject(),
            rootProject.url == singleModeUrl
        {
            finalProjects = [rootProject] + storage.getChildProjects(project: rootProject)
        }

        let filter = searchText ?? self.search.stringValue
        let originalFilter = filter
        let lowercaseFilter = originalFilter.lowercased()

        var type = finalSidebarItem?.type

        // Global search if sidebar not checked
        if type == nil, finalProjects == nil || (finalProjects!.count < 2 && finalProjects!.first!.isRoot) {
            type = .All
        }

        // The tags offered are the library's, so a tag finds the same notes
        // typed as it does chosen, and again when the list is refreshed. One
        // typed in the Trash is about what is in it.
        if Self.isTagSearch(filter) {
            type = type == .Trash || finalProjects?.first?.isTrash == true ? .Trash : .All
        }

        return SearchParameters(
            filter: lowercaseFilter,
            originalFilter: originalFilter,
            projects: finalProjects,
            type: type,
            sidebarName: sidebarName,
            suppressAutoSelection: suppressAutoSelection
        )
    }

    private func createSearchOperation(searchParams: SearchParameters, isSearch: Bool, completion: @escaping @MainActor @Sendable () -> Void) -> Operation {
        let operation = AsyncSearchOperation()
        operation.task = { [weak self, weak operation] finish in
            guard let self = self else {
                Task { @MainActor in
                    completion()
                    finish()
                }
                return
            }

            Task { @MainActor [weak self, weak operation] in
                guard let self else {
                    completion()
                    finish()
                    return
                }

                guard let operation, !operation.isCancelled else {
                    completion()
                    finish()
                    return
                }

                self.executeSearchOperation(
                    searchParams: searchParams,
                    isSearch: isSearch,
                    operation: operation,
                    completion: {
                        completion()
                        finish()
                    }
                )
            }
        }
        return operation
    }

    private func executeSearchOperation(searchParams: SearchParameters, isSearch: Bool, operation: Operation, completion: @escaping () -> Void) {
        // The folder check is cheap and rules out most of the library, so it
        // runs before any text is compared.
        let scoped = storage.noteList.filter {
            isInScope(note: $0, projects: searchParams.projects, type: searchParams.type)
        }
        let terms = NoteSearchQuery.tokenize(searchParams.originalFilter)

        guard !terms.isEmpty else {
            let results = scoped.map { NoteSearchResult(note: $0, priority: 0, modifiedAt: $0.modifiedLocalAt) }
            finishSearch(results: results, searchParams: searchParams, isSearch: isSearch, operation: operation, completion: completion)
            return
        }

        // Only a note whose title leaves the query open needs its body, and
        // only a loaded one hands over its in-memory text; the rest are read
        // from disk by the background matcher.
        let parsedQuery = NoteSearchQuery.parse(terms: terms)
        let hasStructured = parsedQuery.hasStructuredFilters
        let lowerTerms = parsedQuery.textTerms
        let rootPath = storage.getMainProject().url.resolvingSymlinksInPath().path
        let candidates = scoped.enumerated().map { index, note in
            let title = note.searchTitle
            let needsBody = hasStructured || !lowerTerms.allSatisfy { title.contains($0) }
            let resolvedFolder = note.project.url.resolvingSymlinksInPath().path
            let relFolder: String
            if resolvedFolder.hasPrefix(rootPath + "/") {
                relFolder = String(resolvedFolder.dropFirst(rootPath.count + 1))
            } else {
                relFolder = note.project.label
            }
            return NoteSearchCandidate(
                index: index,
                title: title,
                url: note.url,
                loadedText: needsBody && note.isContentLoaded ? note.content.string : nil,
                folderPath: relFolder
            )
        }
        let cancellation = SearchCancellation(operation)
        let rawQuery = searchParams.originalFilter
        let usePersistentIndex = scoped.count >= 120 && ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil

        Task { @MainActor [weak self] in
            let matches = await Task.detached(priority: .userInitiated) {
                if usePersistentIndex, let indexed = Self.searchWithSQLiteIndex(candidates: candidates, query: rawQuery, isCancelled: { cancellation.isCancelled }) {
                    return indexed
                }
                return NoteContentMatcher.match(candidates, terms: terms, limit: .max, isCancelled: { cancellation.isCancelled })
            }.value

            guard let self, !operation.isCancelled else {
                completion()
                return
            }
            let results = matches.map {
                NoteSearchResult(note: scoped[$0.index], priority: $0.priority, modifiedAt: scoped[$0.index].modifiedLocalAt)
            }
            self.finishSearch(results: results, searchParams: searchParams, isSearch: isSearch, operation: operation, completion: completion)
        }
    }

    nonisolated private static let sharedSearchIndex: NoteSearchIndex = {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        let dbURL = caches?.appendingPathComponent("com.tw93.miaoyan/search-index.sqlite")
        return NoteSearchIndex(databaseURL: dbURL)
    }()

    nonisolated private static func searchWithSQLiteIndex(
        candidates: [NoteSearchCandidate],
        query: String,
        isCancelled: () -> Bool
    ) -> [(index: Int, priority: Int)]? {
        let index = sharedSearchIndex
        guard index.isAvailable else { return nil }
        var pathToCandidate: [String: NoteSearchCandidate] = [:]
        pathToCandidate.reserveCapacity(candidates.count)
        var stamps: [NoteSearchIndex.FileStamp] = []
        stamps.reserveCapacity(candidates.count)

        for c in candidates {
            if isCancelled() { return [] }
            let path = c.url.resolvingSymlinksInPath().path
            pathToCandidate[path] = c
            if let loaded = c.loadedText {
                // Keep loaded (possibly edited in memory) notes fresh immediately.
                index.upsert(
                    NoteSearchIndex.Document(
                        path: path,
                        folder: c.folderPath,
                        title: c.title,
                        body: loaded,
                        mtime: Date().timeIntervalSince1970,
                        size: Int64(loaded.utf8.count)))
                continue
            }
            if NoteText.isOnlineOnly(c.url) {
                stamps.append(NoteSearchIndex.FileStamp(path: path, mtime: 0, size: 0))
            } else if let vals = try? c.url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]) {
                stamps.append(
                    NoteSearchIndex.FileStamp(
                        path: path,
                        mtime: vals.contentModificationDate?.timeIntervalSince1970 ?? 0,
                        size: Int64(vals.fileSize ?? 0)))
            }
        }
        if isCancelled() { return [] }

        index.sync(stamps: stamps) { path in
            guard let c = pathToCandidate[path] else { return nil }
            let body = NoteText.readDownloaded(c.url) ?? ""
            let vals = try? c.url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            return NoteSearchIndex.Document(
                path: path,
                folder: c.folderPath,
                title: c.title,
                body: body,
                mtime: vals?.contentModificationDate?.timeIntervalSince1970 ?? 0,
                size: Int64(vals?.fileSize ?? body.utf8.count))
        }
        if isCancelled() { return [] }

        let allowed = Set(pathToCandidate.keys)
        let hits = index.search(query: query, allowedPaths: allowed, limit: .max)
        return hits.compactMap { hit in
            pathToCandidate[hit.path].map { (index: $0.index, priority: hit.priority) }
        }
    }

    private func finishSearch(results notesWithPriority: [NoteSearchResult], searchParams: SearchParameters, isSearch: Bool, operation: Operation, completion: @escaping () -> Void) {
        guard !operation.isCancelled else {
            completion()
            return
        }

        // Sort by priority first, then by modification date
        let sortedNotes: [NoteSearchResult]
        if !searchParams.filter.isEmpty {
            sortedNotes = notesWithPriority.sorted { first, second in
                // Higher priority first
                if first.priority != second.priority {
                    return first.priority > second.priority
                }
                // Within same priority, sort by modification date
                return first.modifiedAt > second.modifiedAt
            }
        } else {
            sortedNotes = notesWithPriority
        }

        let notes = sortedNotes.map { $0.note }
        let orderedNotesList =
            searchParams.filter.isEmpty
            ? storage.sortNotes(
                noteList: notes,
                filter: searchParams.filter,
                project: searchParams.projects?.first,
                operation: operation
            )
            : notes

        updateTableViewWithResults(
            notes: notes,
            orderedNotesList: orderedNotesList,
            context: UpdateContext(
                isSearch: isSearch,
                searchParams: searchParams,
                operation: operation,
                completion: completion
            )
        )
    }

    private func updateTableViewWithResults(notes: [Note], orderedNotesList: [Note], context: UpdateContext) {
        // Check if results have changed
        if filteredNoteList == notes, orderedNotesList == notesTableView.noteList {
            if editArea.isPreviewModeActive {
                editArea.markdownView?.syncActiveListSearch()
            }
            context.completion()
            return
        }

        let previouslySelectedNote = notesTableView.getSelectedNote()
        let previousSelectedRow = notesTableView.selectedRow
        let previousScrollOrigin = notesTableView.currentScrollOrigin()

        filteredNoteList = notes
        notesTableView.noteList = orderedNotesList

        guard !context.operation.isCancelled else {
            context.completion()
            return
        }

        if notesTableView.noteList.isEmpty {
            handleEmptyResults(completion: context.completion)
        } else {
            handleNonEmptyResults(
                isSearch: context.isSearch,
                searchParams: context.searchParams,
                previousSelection: previouslySelectedNote,
                previousSelectedRow: previousSelectedRow,
                previousScrollOrigin: previousScrollOrigin,
                completion: context.completion
            )
        }
    }

    private func handleEmptyResults(completion: @escaping () -> Void) {
        DispatchQueue.main.async {
            self.editArea.clear()
            self.notesTableView.reloadData()
            completion()
        }
    }

    // swiftlint:disable:next function_parameter_count
    private func handleNonEmptyResults(
        isSearch: Bool,
        searchParams: SearchParameters,
        previousSelection: Note?,
        previousSelectedRow: Int,
        previousScrollOrigin: NSPoint?,
        completion: @escaping () -> Void
    ) {
        DispatchQueue.main.async {
            self.notesTableView.reloadData()

            if isSearch {
                self.handleSearchResults(searchParams: searchParams)
            } else if self.editArea.isPreviewModeActive {
                self.editArea.markdownView?.syncActiveListSearch()
            }

            let didRestoreScroll: Bool
            if let origin = previousScrollOrigin {
                self.notesTableView.restoreScrollOrigin(origin)
                didRestoreScroll = true
            } else {
                didRestoreScroll = self.notesTableView.restoreScrollPosition(ensureSelectionVisible: false)
            }

            // Callers that explicitly select a target note in `completion`
            // (such as `openLibraryNote` and `openFromFinder`) suppress the
            // fallback restoration here: `selectRow` dispatches asynchronously
            // on the main queue, so queuing `fallbackRow` / row-0 selections
            // before `completion()` overwrites the caller's target selection on
            // the next run-loop turn (#593).
            if !searchParams.suppressAutoSelection {
                let selectionRestored = self.restoreSelectionIfNeeded(
                    previouslySelectedNote: previousSelection,
                    fallbackRow: previousSelectedRow,
                    preserveScrollPosition: didRestoreScroll
                )
                if !isSearch {
                    // If we already have a valid selection (e.g., restored during preview mode startup),
                    // don't override it. Only call ensureNoteSelection if no note is selected.
                    let hasValidSelection = self.notesTableView.selectedRow >= 0
                    if !hasValidSelection {
                        let shouldPreferLastSelection = !UserDefaultsManagement.isSingleMode && (self.storageOutlineView?.isLaunch ?? false)
                        let shouldPreserveScroll = didRestoreScroll && !selectionRestored
                        self.ensureNoteSelection(
                            preferLastSelected: shouldPreferLastSelection,
                            preserveScrollPosition: shouldPreserveScroll
                        )
                    }
                }
            }

            // Fix: Deep Safeguard against missed selection updates
            // We delay the check slightly to allow for view layout and notification propagation.
            // This handles cases where the view is hidden on launch and suppresses selection notifications.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                if self.notesTableView.loadingQueue.operationCount == 0, EditTextView.note == nil {
                    // Case 1: Standard Selection Success
                    if let selectedNote = self.notesTableView.getSelectedNote() {
                        self.editArea.fill(note: selectedNote, options: .silent)
                        self.revealEditor()
                    }
                    // Case 2: Selection missed/racing but data exists
                    else if !self.notesTableView.noteList.isEmpty {
                        let firstNote = self.notesTableView.noteList[0]

                        self.notesTableView.selectForExplicitFill(0)
                        self.notesTableView.scrollRowToVisible(0)

                        self.editArea.fill(note: firstNote, options: .silent)
                        self.revealEditor()
                    } else {
                        // Reveal anyway if we have no notes (empty state)
                        self.revealEditor()
                    }
                } else {
                    // Ensure visible if already filled (e.g. by normal flow)
                    self.revealEditor()
                }
            }

            completion()
        }
    }

    private func handleSearchResults(searchParams: SearchParameters) {
        let hasSelectedNote = notesTableView.getSelectedNote() != nil

        if !notesTableView.noteList.isEmpty {
            if !searchParams.filter.isEmpty {
                selectNullTableRow(timer: true)
            } else if !UserDefaultsManagement.isSingleMode, !hasSelectedNote {
                editArea.clear()
            }
        } else if !UserDefaultsManagement.isSingleMode, !hasSelectedNote {
            editArea.clear()
        }
    }

    @discardableResult
    private func restoreSelectionIfNeeded(previouslySelectedNote: Note?, fallbackRow: Int, preserveScrollPosition: Bool) -> Bool {
        if let note = previouslySelectedNote,
            notesTableView.noteList.contains(where: { $0 === note })
        {
            notesTableView.setSelected(
                note: note,
                ensureVisible: !preserveScrollPosition,
                suppressSideEffects: true
            )
            return true
        }

        if fallbackRow != -1,
            notesTableView.noteList.indices.contains(fallbackRow)
        {
            notesTableView.selectRow(
                fallbackRow,
                suppressSideEffects: preserveScrollPosition
            )
            return true
        }

        return false
    }

    /// Whether a search text opens with a tag (`#work`, `#work plan`).
    nonisolated static func isTagSearch(_ text: String) -> Bool {
        guard let first = NoteSearchQuery.tokenize(text).first else { return false }
        return !NoteSearchQuery.parse(terms: [first]).tags.isEmpty
    }

    private func isInScope(note: Note, projects: [Project]?, type: SidebarItemType?) -> Bool {
        guard !note.name.isEmpty else { return false }
        guard type == .Trash ? note.isTrash() : !note.isTrash() else { return false }
        if type == .Trash { return true }
        if type == .Opened { return note.project.isExternal }
        if projects?.contains(where: { note.project.isDescendant(of: $0) }) ?? false { return true }
        return type == .All && note.project.showInCommon
    }

    public func isFit(note: Note, filter: String = "", terms: [Substring]? = nil, shouldLoadMain: Bool = false, projects: [Project]? = nil, type: SidebarItemType? = nil, sidebarName: String? = nil) -> Bool {
        var filter = filter
        var terms = terms
        var projects = projects
        var type = type

        if shouldLoadMain {
            projects = storageOutlineView.getSidebarProjects()

            filter = search.stringValue
            terms = search.stringValue.split(separator: " ")
            if Self.isTagSearch(filter), projects?.first?.isTrash != true { type = .All }
        }

        guard isInScope(note: note, projects: projects, type: type) else { return false }
        guard !filter.isEmpty, let terms, !terms.isEmpty else { return true }

        return NoteContentMatcher.priority(
            title: note.searchTitle,
            body: {
                // Matched by title alone while iCloud keeps it online.
                guard note.isContentLoaded || !NoteText.isOnlineOnly(note.url) else { return "" }
                note.ensureContentLoaded()
                return note.content.string
            },
            terms: terms.map { $0.lowercased() }
        ) != nil
    }

    func cleanSearchAndRestoreSelection() {
        LinkHighlighter.clearMatches(in: editArea)
        UserDataService.instance.searchTrigger = false

        updateTable(search: false) {
            DispatchQueue.main.async {
                if let currentNote = EditTextView.note,
                    let index = self.notesTableView.noteList.firstIndex(of: currentNote)
                {
                    self.notesTableView.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
                    self.notesTableView.scrollRowToVisible(index)
                    // Ensure title bar is visible when we have a selected note (unless in PPT mode)
                    if !self.sessionMagicPPTMode {
                        self.titleBarView.isHidden = false
                    }
                }
            }
        }
    }

    // MARK: - Data Sorting and Arrangement
    func reSortByDirection() {
        guard let vc = ViewController.shared() else { return }
        ascendingCheckItem?.state = UserDefaultsManagement.sortDirection ? .off : .on
        descendingCheckItem?.state = UserDefaultsManagement.sortDirection ? .on : .off

        // Sort all notes
        storage.noteList = storage.sortNotes(noteList: storage.noteList, filter: vc.search.stringValue)

        // Sort notes in the current project
        if let filtered = vc.filteredNoteList {
            vc.notesTableView.noteList = storage.sortNotes(noteList: filtered, filter: vc.search.stringValue)
        } else {
            vc.notesTableView.noteList = storage.noteList
        }

        // Remember current selection to avoid unwanted auto-selection after sort
        let currentSelectedRow = vc.notesTableView.selectedRow

        vc.updateTable()
        // Fix post-sort selection: only auto-select first row if nothing was previously selected
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
            let selectedRow = vc.notesTableView.selectedRowIndexes.min()
            if selectedRow == nil && currentSelectedRow == -1 {
                vc.notesTableView.selectRowIndexes([0], byExtendingSelection: false)
            }
        }
    }

    // MARK: - Selection Management
    @objc func selectNullTableRow(timer: Bool = false) {
        if timer {
            selectRowTimer.invalidate()
            selectRowTimer = Timer.scheduledTimer(timeInterval: TimeInterval(0.2), target: self, selector: #selector(selectRowInstant), userInfo: nil, repeats: false)
            return
        }

        selectRowInstant()
    }

    @objc private func selectRowInstant() {
        // Only auto-select first row when no row is currently selected
        guard notesTableView.selectedRow == -1, !notesTableView.noteList.isEmpty else {
            return
        }

        notesTableView.selectForExplicitFill(0)
        notesTableView.scrollRowToVisible(0)

        if !notesTableView.noteList.isEmpty {
            let note = notesTableView.noteList[0]
            // Avoid filling during note creation to prevent content flashing
            if !UserDataService.instance.shouldBlockEditAreaUpdate() {
                editArea.fill(note: note, options: .searchHit)
            }
        }
    }

    // MARK: - Data State Management

    public func blockFSUpdates() {
        timer.invalidate()
        timer = Timer.scheduledTimer(timeInterval: 0.2, target: self, selector: #selector(enableFSUpdates), userInfo: nil, repeats: false)

        UserDataService.instance.fsUpdatesDisabled = true
    }

    @objc func enableFSUpdates() {
        UserDataService.instance.fsUpdatesDisabled = false
        if let note = EditTextView.note {
            fsManager?.recheckNote(note)
        }
    }

    // MARK: - CloudKit Data Sync

    // MARK: - Utility Methods
    public func contains(tag name: String, in tags: [String]) -> Bool {
        var found = false
        for tag in tags {
            if name == tag || name.starts(with: tag + "/") {
                found = true
                break
            }
        }
        return found
    }

    // MARK: - Sidebar Accessors
    func getSidebarProject() -> Project? {
        if storageOutlineView.selectedRow < 0 {
            return nil
        }

        let sidebarItem = storageOutlineView.item(atRow: storageOutlineView.selectedRow) as? SidebarItem

        if let project = sidebarItem?.project {
            return project
        }

        return nil
    }

    func getSidebarType() -> SidebarItemType? {
        let sidebarItem = storageOutlineView.item(atRow: storageOutlineView.selectedRow) as? SidebarItem

        if let type = sidebarItem?.type {
            return type
        }
        return nil
    }

    func getSidebarItem() -> SidebarItem? {
        if let sidebarItem = storageOutlineView.item(atRow: storageOutlineView.selectedRow) as? SidebarItem {
            return sidebarItem
        }

        return nil
    }

    // MARK: - Search and Input Management

    func cleanSearchAndEditArea() {
        search.stringValue = ""
        _ = search.becomeFirstResponder()

        // Keep the current selection when single mode is enabled
        if !UserDefaultsManagement.isSingleMode {
            notesTableView.selectRowIndexes(IndexSet(), byExtendingSelection: false)
            editArea.clear()
        }
    }
}

// MARK: - FileSystemEventHost

/// The window's side of disk change handling, the same calls the
/// event manager made on this controller before the protocol existed.
extension ViewController: FileSystemEventHost {
    func fsReloadList(selecting note: Note?, completion: (@MainActor @Sendable () -> Void)?) {
        updateTable {
            if let note {
                self.notesTableView.setSelected(note: note)
            }
            completion?()
        }
    }

    func fsInsert(_ notes: [Note]) {
        // Only those the list is showing: the open folder's, or a search's by title.
        let shown = prepareSearchParameters(searchText: nil, sidebarItem: nil, projects: nil, suppressAutoSelection: false)
        let terms = shown.filter.split(separator: " ")
        notesTableView.insertNew(
            notes: notes.filter { note in
                isInScope(note: note, projects: shown.projects, type: shown.type) && terms.allSatisfy { note.searchTitle.contains($0) }
            })
    }

    func fsReloadSidebar() {
        reloadSideBar()
    }

    func fsSelectFirstNote() {
        notesTableView.selectRow(0)
    }

    func fsRemove(_ notes: [Note]) {
        // Open but not in the list (a search, another folder), it has no row
        // whose removal would close it, and typing into it would be lost.
        let isOpenUnlisted = notes.contains { note in
            note === EditTextView.note && !notesTableView.noteList.contains { $0 === note }
        }
        if notesTableView.numberOfRows > 0 { notesTableView.removeByNotes(notes: notes) }
        if isOpenUnlisted { editArea.clear() }
    }

    func fsReload(_ note: Note) {
        notesTableView.refreshRowAfterExternalChange(note: note, storage: storage, filter: search.stringValue)
        // Renamed outside MiaoYan: the old name left in the title field would
        // rename the file back once the field is clicked and left.
        if note === EditTextView.note, titleLabel.currentEditor() == nil, titleLabel.stringValue != note.getTitleWithoutLabel() {
            updateTitle(newTitle: note.getTitleWithoutLabel())
        }
    }

    func fsRefillEditor() {
        refillEditArea(suppressSave: true, keepPlace: true)
    }

    var fsEditorBuffer: (owner: Note?, text: String)? {
        guard let editArea else { return nil }
        return (editArea.storageNote, editArea.string)
    }

    func fsToast(_ message: String, style: ToastStyle) {
        toast(message: message, style: style)
    }
}
