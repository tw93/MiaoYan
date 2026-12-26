import AppKit
import MiaoYanCore

@MainActor
private final class VersionHistoryBackgroundView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        commonInit()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateColor()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColor()
    }

    private func commonInit() {
        wantsLayer = true
        updateColor()
    }

    private func updateColor() {
        let appearance = window?.effectiveAppearance ?? effectiveAppearance
        layer?.backgroundColor = Theme.panelBackgroundColor.resolvedColor(for: appearance).cgColor
    }
}

@MainActor
private final class VersionHistorySecondaryBackgroundView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        commonInit()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateColor()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColor()
    }

    private func commonInit() {
        wantsLayer = true
        updateColor()
    }

    private func updateColor() {
        let appearance = window?.effectiveAppearance ?? effectiveAppearance
        layer?.backgroundColor = Theme.panelSecondaryBackgroundColor.resolvedColor(for: appearance).cgColor
    }
}

@MainActor
private final class VersionHistoryHairlineView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        commonInit()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateColor()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColor()
    }

    private func commonInit() {
        wantsLayer = true
        updateColor()
    }

    private func updateColor() {
        let appearance = window?.effectiveAppearance ?? effectiveAppearance
        layer?.backgroundColor = Theme.panelHairlineColor.resolvedColor(for: appearance).cgColor
    }
}

@MainActor
final class VersionHistoryViewController: NSViewController {
    private enum VersionEntry {
        case current
        case saved(date: Date, url: URL)
    }

    private let note: Note
    private var entries: [VersionEntry] = []

    private let tableView = NSTableView()
    private let previewTextView = VersionPreviewTextView(usingTextLayoutManager: false)
    /// Each entry's text, newest first, once read off the main thread; nil
    /// for a version that could not be read.
    private var texts: [String?]?
    /// What each entry changed against the one below it, the version saved
    /// before it. The oldest has none.
    private var changes: [Int: VersionChanges] = [:]
    /// Intra-line CJK/word changed UTF-16 ranges per version entry.
    private var inlineChanges: [Int: [NSRange]] = [:]
    private let restoreButton = NSButton()

    // In the app's language with the system's 12 or 24-hour clock, as the note
    // list's dates are.
    private static let displayLocale = I18n.currentLocale
    private let relativeFormatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.locale = VersionHistoryViewController.displayLocale
        f.unitsStyle = .full
        return f
    }()
    private let todayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = VersionHistoryViewController.displayLocale
        f.timeStyle = .short
        f.dateStyle = .none
        return f
    }()
    private let fullFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = VersionHistoryViewController.displayLocale
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    init(note: Note) {
        self.note = note
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override func loadView() {
        view = VersionHistoryBackgroundView(frame: NSRect(x: 0, y: 0, width: 700, height: 440))
        preferredContentSize = NSSize(width: 700, height: 440)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let saved = NoteVersionManager.shared.versions(for: note)
        entries = [.current] + saved.map { .saved(date: $0.date, url: $0.url) }
        buildLayout()
        tableView.reloadData()
        tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        updateRestoreButtonState()
        loadChanges()
    }

    /// Reads every version once and compares each with the one saved before
    /// it, then fills in the list's line counts and the preview's marks.
    private func loadChanges() {
        guard entries.count > 1 else { return }
        let current = note.content.string
        let urls = entries.compactMap { entry -> URL? in
            if case .saved(_, let url) = entry { return url }
            return nil
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let texts: [String?] = [current] + urls.map { try? String(contentsOf: $0, encoding: .utf8) }
            var counted: [Int: VersionChanges] = [:]
            var inlineCounted: [Int: [NSRange]] = [:]
            for index in 0..<(texts.count - 1) {
                guard let newer = texts[index], let older = texts[index + 1] else { continue }
                counted[index] = VersionChanges.between(older: older, newer: newer)
                inlineCounted[index] = VersionChanges.inlineChangedRanges(older: older, newer: newer)
            }
            let changes = counted
            let inlineChanges = inlineCounted
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.texts = texts
                self.changes = changes
                self.inlineChanges = inlineChanges
                let selected = self.tableView.selectedRowIndexes
                self.tableView.reloadData()
                self.tableView.selectRowIndexes(selected, byExtendingSelection: false)
                self.loadPreview(for: self.tableView.selectedRow)
            }
        }
    }

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if event.keyCode == 53, modifiers.isEmpty {
            cancelAction()
        } else {
            super.keyDown(with: event)
        }
    }

    /// Escape in the version's text, which offers to complete a word instead.
    override func cancelOperation(_ sender: Any?) { cancelAction() }

    // MARK: - Layout

    private func buildLayout() {
        let header = buildHeader()
        let topSep = makeSeparator()

        if entries.count <= 1 {
            let emptyView = buildEmptyState()
            let botSep = makeSeparator()
            let footer = buildFooter(showRestore: false)

            let stack = NSStackView(views: [header, topSep, emptyView, botSep, footer])
            stack.translatesAutoresizingMaskIntoConstraints = false
            stack.orientation = .vertical
            stack.spacing = 0
            view.addSubview(stack)

            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                stack.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                stack.topAnchor.constraint(equalTo: view.topAnchor),
                stack.bottomAnchor.constraint(equalTo: view.bottomAnchor),
                header.heightAnchor.constraint(equalToConstant: 54),
                topSep.heightAnchor.constraint(equalToConstant: 1),
                emptyView.heightAnchor.constraint(equalToConstant: 335),
                botSep.heightAnchor.constraint(equalToConstant: 1),
                footer.heightAnchor.constraint(equalToConstant: 50),
            ])
        } else {
            let content = buildContent()
            let botSep = makeSeparator()
            let footer = buildFooter(showRestore: true)

            let stack = NSStackView(views: [header, topSep, content, botSep, footer])
            stack.translatesAutoresizingMaskIntoConstraints = false
            stack.orientation = .vertical
            stack.spacing = 0
            view.addSubview(stack)

            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                stack.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                stack.topAnchor.constraint(equalTo: view.topAnchor),
                stack.bottomAnchor.constraint(equalTo: view.bottomAnchor),
                header.heightAnchor.constraint(equalToConstant: 54),
                topSep.heightAnchor.constraint(equalToConstant: 1),
                content.heightAnchor.constraint(equalToConstant: 334),
                botSep.heightAnchor.constraint(equalToConstant: 1),
                footer.heightAnchor.constraint(equalToConstant: 50),
            ])
        }
    }

    private func buildEmptyState() -> NSView {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false

        let icon = NSImageView()
        icon.translatesAutoresizingMaskIntoConstraints = false
        if let img = NSImage(systemSymbolName: "clock.arrow.circlepath", accessibilityDescription: nil) {
            let cfg = NSImage.SymbolConfiguration(pointSize: 32, weight: .light)
            icon.image = img.withSymbolConfiguration(cfg)
            icon.contentTintColor = Theme.secondaryTextColor
        }
        icon.imageScaling = .scaleProportionallyUpOrDown

        let label = NSTextField(labelWithString: I18n.str("No Version History"))
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = .systemFont(ofSize: 12)
        label.textColor = Theme.secondaryTextColor
        label.alignment = .center

        let stack = NSStackView(views: [icon, label])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 10

        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 40),
            icon.heightAnchor.constraint(equalToConstant: 40),
        ])
        return container
    }

    private func buildHeader() -> NSView {
        let v = NSView()
        v.translatesAutoresizingMaskIntoConstraints = false

        let title = NSTextField(labelWithString: note.getTitleWithoutLabel())
        title.translatesAutoresizingMaskIntoConstraints = false
        title.font = .boldSystemFont(ofSize: 13)
        title.textColor = Theme.textColor
        title.lineBreakMode = .byTruncatingTail

        let sub = NSTextField(labelWithString: I18n.str("Version History"))
        sub.translatesAutoresizingMaskIntoConstraints = false
        sub.font = .systemFont(ofSize: 12)
        sub.textColor = Theme.secondaryTextColor

        let textStack = NSStackView(views: [title, sub])
        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 3

        let closeTitle = I18n.str("Close")
        let closeBtn = NSButton(title: "", target: self, action: #selector(cancelAction))
        closeBtn.translatesAutoresizingMaskIntoConstraints = false
        closeBtn.isBordered = false
        closeBtn.toolTip = closeTitle
        closeBtn.setAccessibilityLabel(closeTitle)
        if let img = NSImage(systemSymbolName: "xmark", accessibilityDescription: closeTitle) {
            let cfg = NSImage.SymbolConfiguration(pointSize: 9, weight: .bold)
            closeBtn.image = img.withSymbolConfiguration(cfg)
            closeBtn.imageScaling = .scaleProportionallyDown
            closeBtn.contentTintColor = Theme.secondaryTextColor
        } else {
            closeBtn.title = "✕"
            closeBtn.font = .systemFont(ofSize: 11)
        }

        v.addSubview(textStack)
        v.addSubview(closeBtn)
        NSLayoutConstraint.activate([
            textStack.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 18),
            textStack.centerYAnchor.constraint(equalTo: v.centerYAnchor),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: closeBtn.leadingAnchor, constant: -8),
            closeBtn.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -14),
            closeBtn.centerYAnchor.constraint(equalTo: v.centerYAnchor),
            closeBtn.widthAnchor.constraint(equalToConstant: 20),
            closeBtn.heightAnchor.constraint(equalToConstant: 20),
        ])
        return v
    }

    private func buildContent() -> NSView {
        // ── left sidebar background
        let sidebarBg = VersionHistorySecondaryBackgroundView()
        sidebarBg.translatesAutoresizingMaskIntoConstraints = false

        let tableColumn = NSTableColumn(identifier: .init("v"))
        tableColumn.title = ""
        tableView.addTableColumn(tableColumn)
        tableView.headerView = nil
        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = 52
        tableView.intercellSpacing = NSSize(width: 0, height: 0)
        tableView.backgroundColor = .clear
        tableView.allowsEmptySelection = false

        let listScroll = NSScrollView()
        listScroll.translatesAutoresizingMaskIntoConstraints = false
        listScroll.documentView = tableView
        listScroll.hasVerticalScroller = true
        listScroll.borderType = .noBorder
        listScroll.drawsBackground = false

        sidebarBg.addSubview(listScroll)
        NSLayoutConstraint.activate([
            listScroll.leadingAnchor.constraint(equalTo: sidebarBg.leadingAnchor),
            listScroll.trailingAnchor.constraint(equalTo: sidebarBg.trailingAnchor),
            listScroll.topAnchor.constraint(equalTo: sidebarBg.topAnchor),
            listScroll.bottomAnchor.constraint(equalTo: sidebarBg.bottomAnchor),
        ])

        // ── vertical divider
        let vDiv = makeSeparator()

        // ── preview
        previewTextView.isEditable = false
        previewTextView.isRichText = false
        previewTextView.font = .systemFont(ofSize: 13)
        previewTextView.textContainerInset = NSSize(width: 20, height: 16)
        previewTextView.drawsBackground = false
        previewTextView.textColor = Theme.textColor
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineSpacing = 4
        previewTextView.defaultParagraphStyle = paragraphStyle

        let previewScroll = NSScrollView()
        previewScroll.translatesAutoresizingMaskIntoConstraints = false
        previewScroll.documentView = previewTextView
        previewScroll.hasVerticalScroller = true
        previewScroll.borderType = .noBorder
        previewScroll.drawsBackground = false

        // ── assemble
        let content = NSView()
        content.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(sidebarBg)
        content.addSubview(vDiv)
        content.addSubview(previewScroll)

        NSLayoutConstraint.activate([
            sidebarBg.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            sidebarBg.topAnchor.constraint(equalTo: content.topAnchor),
            sidebarBg.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            sidebarBg.widthAnchor.constraint(equalToConstant: 208),

            vDiv.leadingAnchor.constraint(equalTo: sidebarBg.trailingAnchor),
            vDiv.topAnchor.constraint(equalTo: content.topAnchor),
            vDiv.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            vDiv.widthAnchor.constraint(equalToConstant: 1),

            previewScroll.leadingAnchor.constraint(equalTo: vDiv.trailingAnchor),
            previewScroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            previewScroll.topAnchor.constraint(equalTo: content.topAnchor),
            previewScroll.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        return content
    }

    private func buildFooter(showRestore: Bool) -> NSView {
        let v = NSView()
        v.translatesAutoresizingMaskIntoConstraints = false

        let cancel = NSButton(title: I18n.str("Cancel"), target: self, action: #selector(cancelAction))
        cancel.translatesAutoresizingMaskIntoConstraints = false
        cancel.bezelStyle = .rounded

        v.addSubview(cancel)

        if showRestore {
            restoreButton.translatesAutoresizingMaskIntoConstraints = false
            restoreButton.title = I18n.str("Restore to This Version")
            restoreButton.bezelStyle = .rounded
            restoreButton.target = self
            restoreButton.action = #selector(restoreAction)
            restoreButton.keyEquivalent = "\r"

            v.addSubview(restoreButton)
            NSLayoutConstraint.activate([
                restoreButton.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -16),
                restoreButton.centerYAnchor.constraint(equalTo: v.centerYAnchor),
                cancel.trailingAnchor.constraint(equalTo: restoreButton.leadingAnchor, constant: -8),
                cancel.centerYAnchor.constraint(equalTo: v.centerYAnchor),
            ])
        } else {
            NSLayoutConstraint.activate([
                cancel.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -16),
                cancel.centerYAnchor.constraint(equalTo: v.centerYAnchor),
            ])
        }
        return v
    }

    private func makeSeparator() -> NSView {
        let line = VersionHistoryHairlineView()
        line.translatesAutoresizingMaskIntoConstraints = false
        return line
    }

    // MARK: - Data helpers

    private func primaryLabel(for entry: VersionEntry) -> String {
        switch entry {
        case .current: return I18n.str("Current Version")
        case .saved(let date, _):
            return Calendar.current.isDateInToday(date)
                ? todayFormatter.string(from: date)
                : fullFormatter.string(from: date)
        }
    }

    /// Lines this entry added and removed against the version before it,
    /// or nil for the oldest, an unchanged pair, or before they are counted.
    private func countsLabel(at index: Int) -> String? {
        guard let change = changes[index], change.added + change.removed > 0 else { return nil }
        return "+\(change.added) \u{2212}\(change.removed)"
    }

    private func secondaryLabel(for entry: VersionEntry) -> String? {
        switch entry {
        case .current:
            return relativeFormatter.localizedString(for: note.modifiedLocalAt, relativeTo: Date())
        case .saved(let date, _):
            return relativeFormatter.localizedString(for: date, relativeTo: Date())
        }
    }

    // MARK: - Preview & restore

    private func loadPreview(for index: Int) {
        guard index >= 0, index < entries.count else {
            previewTextView.show("", marks: [])
            return
        }
        if let texts, index < texts.count, let text = texts[index] {
            previewTextView.show(text, marks: changes[index]?.marks ?? [], inlineRanges: inlineChanges[index] ?? [])
            return
        }
        switch entries[index] {
        case .current:
            previewTextView.show(note.content.string, marks: [])
        case .saved(_, let url):
            previewTextView.show("", marks: [])
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
                DispatchQueue.main.async { [weak self] in
                    // The counted texts may have arrived meanwhile and drawn
                    // the marks; this plain copy must not wipe them.
                    guard let self, self.texts == nil, self.tableView.selectedRow == index else { return }
                    self.previewTextView.show(text, marks: [])
                }
            }
        }
    }

    private func updateRestoreButtonState() {
        let row = tableView.selectedRow
        // A read-only note refuses the save, so a restore would announce a
        // version that never reached the file.
        restoreButton.toolTip = note.readOnlyNotice
        guard row >= 0, row < entries.count, !note.loadFailed else { restoreButton.isEnabled = false; return }
        if case .current = entries[row] { restoreButton.isEnabled = false } else { restoreButton.isEnabled = true }
    }

    @objc private func cancelAction() {
        dismiss(self)
        reselect()
    }

    @objc private func restoreAction() {
        let row = tableView.selectedRow
        // The text read when the panel opened: another note's save may have
        // dropped this file since, under the history's size ceiling.
        guard row >= 0, row < entries.count, !note.loadFailed,
            case .saved(let date, let url) = entries[row],
            let text = (texts.flatMap { row < $0.count ? $0[row] : nil }) ?? (try? String(contentsOf: url, encoding: .utf8))
        else { return }

        // Exact: a current text that differs from the newest version only in
        // indentation or blank lines is still kept before it is replaced.
        NoteVersionManager.shared.saveVersionIfNeeded(for: note, force: true, exact: true)
        let timeStr = primaryLabel(for: .saved(date: date, url: url))
        let message = String(format: I18n.str("Restored to version from %@"), timeStr)
        guard let vc = ViewController.shared() else { return }

        note.save(content: NSMutableAttributedString(string: text))
        _ = note.flushPendingSave(globalStorage: false)
        note.undoManager.removeAllActions()
        vc.editArea.fill(note: note, options: .forced)
        // Not presented in a test that runs the restore on the panel alone.
        if presentingViewController != nil { dismiss(self) }
        reselect()

        vc.toast(message: message, style: .success)
    }

    private func reselect() {
        DispatchQueue.main.async { [weak self] in
            guard let self, let vc = ViewController.shared(),
                let index = vc.notesTableView.getIndex(self.note)
            else { return }
            vc.notesTableView.selectRowIndexes([index], byExtendingSelection: false)
        }
    }
}

// MARK: - Table DataSource & Delegate

extension VersionHistoryViewController: NSTableViewDataSource {
    func numberOfRows(in tableView: NSTableView) -> Int { entries.count }
}

extension VersionHistoryViewController: NSTableViewDelegate {
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        VersionHistoryRowView()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let entry = entries[row]
        let cell = VersionHistoryCellView()
        cell.configure(
            primary: primaryLabel(for: entry),
            secondary: secondaryLabel(for: entry),
            counts: countsLabel(at: row),
            isCurrent: {
                if case .current = entry { return true }; return false
            }()
        )
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        loadPreview(for: tableView.selectedRow)
        updateRestoreButtonState()
    }
}

// MARK: - Row view (rounded selection)

@MainActor
private final class VersionHistoryRowView: NSTableRowView {
    override var isEmphasized: Bool {
        get { false }
        set {}
    }

    override var isSelected: Bool {
        didSet {
            subviews.compactMap { $0 as? VersionHistoryCellView }.first?.setSelected(isSelected)
        }
    }

    override func drawSelection(in dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 6, dy: 3)
        let path = NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7)
        Theme.sidebarSelectionBackgroundColor.resolvedColor(for: effectiveAppearance).setFill()
        path.fill()

        if ThemedTableRowView.increasesContrast() {
            let edge = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 6.5, yRadius: 6.5)
            Theme.editorTextColor.resolvedColor(for: effectiveAppearance).setStroke()
            edge.stroke()
            return
        }

        guard Theme.usesModernSystemChrome else { return }

        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        let strokeWidth = 1 / scale
        let strokeRect = rect.insetBy(dx: strokeWidth / 2, dy: strokeWidth / 2)
        let strokePath = NSBezierPath(roundedRect: strokeRect, xRadius: 7, yRadius: 7)
        strokePath.lineWidth = strokeWidth
        Theme.sidebarSelectionStrokeColor.resolvedColor(for: effectiveAppearance).setStroke()
        strokePath.stroke()
    }
}

// MARK: - Cell view (two-line)

@MainActor
private final class VersionHistoryCellView: NSView {
    private let primaryField = NSTextField(labelWithString: "")
    private let secondaryField = NSTextField(labelWithString: "")
    private let countsField = NSTextField(labelWithString: "")
    private let dotView = NSView()

    override init(frame: NSRect) {
        super.init(frame: frame)

        dotView.translatesAutoresizingMaskIntoConstraints = false
        dotView.wantsLayer = true
        dotView.layer?.cornerRadius = 3.5

        primaryField.translatesAutoresizingMaskIntoConstraints = false
        primaryField.font = .systemFont(ofSize: 13)
        primaryField.textColor = Theme.textColor
        primaryField.lineBreakMode = .byTruncatingTail

        secondaryField.translatesAutoresizingMaskIntoConstraints = false
        secondaryField.font = .systemFont(ofSize: 12)
        secondaryField.textColor = Theme.secondaryTextColor
        secondaryField.lineBreakMode = .byTruncatingTail
        secondaryField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        countsField.translatesAutoresizingMaskIntoConstraints = false
        countsField.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        countsField.textColor = Theme.secondaryTextColor
        countsField.setContentCompressionResistancePriority(.required, for: .horizontal)
        countsField.setContentHuggingPriority(.required, for: .horizontal)

        addSubview(dotView)
        addSubview(primaryField)
        addSubview(secondaryField)
        addSubview(countsField)

        NSLayoutConstraint.activate([
            dotView.widthAnchor.constraint(equalToConstant: 7),
            dotView.heightAnchor.constraint(equalToConstant: 7),
            dotView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            dotView.centerYAnchor.constraint(equalTo: primaryField.centerYAnchor),

            primaryField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 28),
            primaryField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            primaryField.topAnchor.constraint(equalTo: topAnchor, constant: 12),

            secondaryField.leadingAnchor.constraint(equalTo: primaryField.leadingAnchor),
            secondaryField.trailingAnchor.constraint(lessThanOrEqualTo: countsField.leadingAnchor, constant: -6),
            secondaryField.topAnchor.constraint(equalTo: primaryField.bottomAnchor, constant: 3),

            countsField.trailingAnchor.constraint(equalTo: primaryField.trailingAnchor),
            countsField.firstBaselineAnchor.constraint(equalTo: secondaryField.firstBaselineAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private var isCurrent = false

    func configure(primary: String, secondary: String?, counts: String?, isCurrent: Bool) {
        self.isCurrent = isCurrent
        primaryField.stringValue = primary
        secondaryField.stringValue = secondary ?? ""
        secondaryField.isHidden = secondary == nil
        countsField.stringValue = counts ?? ""
        countsField.isHidden = counts == nil
        applyStyle(selected: false)
    }

    func setSelected(_ selected: Bool) {
        applyStyle(selected: selected)
    }

    private func applyStyle(selected: Bool) {
        let active = isCurrent || selected
        primaryField.font = active ? .boldSystemFont(ofSize: 13) : .systemFont(ofSize: 13)
        dotView.layer?.backgroundColor =
            active
            ? Theme.accentColor.cgColor
            : Theme.secondaryTextColor.withAlphaComponent(0.4).cgColor
    }
}

// MARK: - Preview with the version's changes

/// The version's text with the lines it added or rewrote tinted across the
/// whole width, as diff views draw them, scrolled to the first change.
@MainActor
final class VersionPreviewTextView: NSTextView {
    private(set) var marks: [(range: NSRange, kind: VersionChanges.Kind)] = []
    private(set) var inlineRanges: [NSRange] = []

    func show(_ text: String, marks newMarks: [VersionChanges.Mark], inlineRanges newInlineRanges: [NSRange] = []) {
        string = text
        marks = VersionChanges.ranges(of: newMarks, in: text)
        inlineRanges = newInlineRanges
        if let manager = layoutManager {
            let full = NSRange(location: 0, length: (text as NSString).length)
            manager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: full)
            if !newInlineRanges.isEmpty {
                let wordTint = Theme.accentColor.withAlphaComponent(0.22)
                for range in newInlineRanges where NSMaxRange(range) <= full.length {
                    manager.addTemporaryAttributes([.backgroundColor: wordTint], forCharacterRange: range)
                }
            }
        }
        needsDisplay = true
        guard let first = marks.first, let manager = layoutManager, let container = textContainer else {
            scrollToBeginningOfDocument(nil)
            return
        }
        let glyphs = manager.glyphRange(forCharacterRange: first.range, actualCharacterRange: nil)
        let rect = manager.boundingRect(forGlyphRange: glyphs, in: container)
        // A few lines of what comes before stay in view above the change.
        scroll(NSPoint(x: 0, y: max(0, rect.minY + textContainerOrigin.y - 60)))
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard !marks.isEmpty, let manager = layoutManager, let container = textContainer else { return }
        // Only the marks on screen: a version that pasted thousands of
        // lines would otherwise be walked, and laid out, on every frame.
        let dirty = rect.offsetBy(dx: -textContainerOrigin.x, dy: -textContainerOrigin.y)
        let visible = manager.characterRange(forGlyphRange: manager.glyphRange(forBoundingRect: dirty, in: container), actualGlyphRange: nil)
        // An empty last line has no glyph for the culling to find, so it is
        // always drawn; there is at most one.
        for mark in marks where mark.range.length == 0 || NSIntersectionRange(mark.range, visible).length > 0 {
            let color = mark.kind == .added ? Theme.versionAddedLine : Theme.versionRewrittenLine
            color.setFill()
            let glyphs = manager.glyphRange(forCharacterRange: mark.range, actualCharacterRange: nil)
            guard glyphs.length > 0 else {
                // An empty last line has no glyph, only the extra fragment.
                fillAcross(manager.extraLineFragmentRect, clippedTo: rect)
                continue
            }
            manager.enumerateLineFragments(forGlyphRange: glyphs) { fragment, _, _, _, _ in
                self.fillAcross(fragment, clippedTo: rect)
            }
        }
    }

    private func fillAcross(_ fragment: NSRect, clippedTo dirty: NSRect) {
        guard !fragment.isEmpty else { return }
        let line = NSRect(x: 0, y: fragment.minY + textContainerOrigin.y, width: bounds.width, height: fragment.height)
        guard line.intersects(dirty) else { return }
        line.fill()
    }
}
