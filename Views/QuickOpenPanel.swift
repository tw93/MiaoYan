import Cocoa
import MiaoYanCore

/// Type part of a title, press Return, and the note opens: one panel over the
/// main window that lists the library's notes, the recent ones first.
@MainActor
final class QuickOpenPanel: NSPanel, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    struct Item: Equatable {
        let title: String
        /// The folder the note is in, empty at the top of the library.
        let folder: String
        let url: URL
    }

    private enum Metrics {
        static let width: CGFloat = 520
        static let fieldHeight: CGFloat = 48
        static let rowHeight: CGFloat = 34
        static let visibleRows = 9
        static let padding: CGFloat = 6
        static let textInset: CGFloat = 18
        static let limit = 50
    }

    private let items: [Item]
    private let search: NoteTitleSearch
    private let onOpen: (URL) -> Void
    private(set) var found: [Item] = []

    let field = NSTextField()
    private let table = QuickOpenTableView()
    private let scrollView = NSScrollView()
    private let emptyLabel = NSTextField(labelWithString: "")
    private var listHeight: NSLayoutConstraint?
    private var isClosing = false

    /// `items` in the order to list them in before anything is typed.
    init(items: [Item], onOpen: @escaping (URL) -> Void) {
        self.items = items
        self.onOpen = onOpen
        search = NoteTitleSearch(titles: items.map(\.title))
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: Metrics.width, height: Metrics.fieldHeight),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        setAccessibilityLabel(I18n.str("Quick Open"))
        setUp()
        refresh()
    }

    /// A borderless panel does not take the keyboard unless it says so.
    override var canBecomeKey: Bool { true }

    func present(over parent: NSWindow) {
        appearanceSource = parent
        // The top edge stays while the list under it grows and shrinks.
        let top = parent.frame.maxY - max(80, parent.frame.height * 0.16)
        setFrameOrigin(NSPoint(x: (parent.frame.midX - frame.width / 2).rounded(), y: (top - frame.height).rounded()))
        parent.addChildWindow(self, ordered: .above)
        makeKeyAndOrderFront(nil)
        makeFirstResponder(field)
    }

    func dismiss() {
        guard !isClosing else { return }
        isClosing = true
        let parent = parent
        parent?.removeChildWindow(self)
        orderOut(nil)
        if isKeyWindow || NSApp.keyWindow == nil { parent?.makeKey() }
    }

    override func resignKey() {
        super.resignKey()
        dismiss()
    }

    override func cancelOperation(_ sender: Any?) { dismiss() }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(NSWindow.performClose(_:)) {
            return true
        }
        return super.validateUserInterfaceItem(item)
    }

    override func performClose(_ sender: Any?) {
        dismiss()
    }

    // MARK: - Finding

    /// Lists what matches the words in the field.
    func refresh() {
        found = search.matches(for: field.stringValue, limit: Metrics.limit).map { items[$0] }
        table.reloadData()
        emptyLabel.isHidden = !found.isEmpty
        resize()
        if !found.isEmpty { select(0) }
    }

    var selectedRow: Int { table.selectedRow }

    private func select(_ row: Int, announces: Bool = false) {
        guard found.indices.contains(row) else { return }
        table.selectRowIndexes([row], byExtendingSelection: false)
        table.scrollRowToVisible(row)
        guard announces else { return }
        // The typing stays in the field, so VoiceOver is told what is chosen.
        NSAccessibility.post(
            element: self, notification: .announcementRequested,
            userInfo: [.announcement: Self.spoken(found[row]), .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    private static func spoken(_ item: Item) -> String {
        item.folder.isEmpty ? item.title : "\(item.title), \(item.folder)"
    }

    private func open(_ row: Int) {
        guard found.indices.contains(row) else { return }
        let url = found[row].url
        dismiss()
        onOpen(url)
    }

    func controlTextDidChange(_ obj: Notification) {
        // Letters still being composed are not yet the words to find.
        guard (field.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
        refresh()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        // Return and the arrows belong to the input method while it composes.
        guard !textView.hasMarkedText() else { return false }
        switch selector {
        case #selector(NSResponder.moveDown(_:)):
            select(min(table.selectedRow + 1, found.count - 1), announces: true)
        case #selector(NSResponder.moveUp(_:)):
            select(max(table.selectedRow - 1, 0), announces: true)
        case #selector(NSResponder.insertNewline(_:)):
            open(table.selectedRow)
        case #selector(NSResponder.cancelOperation(_:)):
            dismiss()
        case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)):
            break
        default:
            return false
        }
        return true
    }

    // MARK: - Table

    func numberOfRows(in tableView: NSTableView) -> Int { found.count }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { QuickOpenRowView() }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let identifier = NSUserInterfaceItemIdentifier("note")
        let cell = tableView.makeView(withIdentifier: identifier, owner: nil) as? QuickOpenCellView ?? QuickOpenCellView()
        cell.identifier = identifier
        cell.show(found[row])
        cell.setAccessibilityLabel(Self.spoken(found[row]))
        return cell
    }

    @objc private func rowClicked() { open(table.clickedRow) }

    // MARK: - Layout

    private func resize() {
        let rows = CGFloat(min(max(found.count, 1), Metrics.visibleRows))
        let height = rows * Metrics.rowHeight + Metrics.padding * 2
        listHeight?.constant = height
        let total = Metrics.fieldHeight + 1 + height
        guard abs(frame.height - total) > 0.5 else { return }
        setFrame(NSRect(x: frame.minX, y: frame.maxY - total, width: Metrics.width, height: total), display: true)
        invalidateShadow()
    }

    private func setUp() {
        let container = QuickOpenBackground(dividerFromTop: Metrics.fieldHeight)
        contentView = container

        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = FontConfiguration.interfaceFont(size: 16)
        field.textColor = Theme.Ink.primary
        field.placeholderAttributedString = NSAttributedString(
            string: I18n.str("Note title"),
            attributes: [.font: FontConfiguration.interfaceFont(size: 16), .foregroundColor: NSColor.placeholderTextColor])
        field.setAccessibilityLabel(I18n.str("Note title"))
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.delegate = self

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("note"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .plain
        table.rowHeight = Metrics.rowHeight
        table.intercellSpacing = .zero
        table.backgroundColor = .clear
        table.selectionHighlightStyle = .none
        table.focusRingType = .none
        table.refusesFirstResponder = true
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(rowClicked)
        table.onHover = { [weak self] in self?.select($0) }
        table.setAccessibilityLabel(I18n.str("Quick Open"))

        scrollView.documentView = table
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        OverlayScrollers.apply(to: scrollView)
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsets(top: Metrics.padding, left: 0, bottom: Metrics.padding, right: 0)

        emptyLabel.stringValue = I18n.str("No results")
        emptyLabel.font = FontConfiguration.interfaceFont(size: 14)
        emptyLabel.textColor = Theme.Ink.tertiary

        for view in [field, scrollView, emptyLabel] {
            view.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(view)
        }
        let height = scrollView.heightAnchor.constraint(equalToConstant: Metrics.rowHeight)
        listHeight = height
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: Metrics.textInset),
            field.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -Metrics.textInset),
            field.centerYAnchor.constraint(equalTo: container.topAnchor, constant: Metrics.fieldHeight / 2),
            scrollView.topAnchor.constraint(equalTo: container.topAnchor, constant: Metrics.fieldHeight + 1),
            scrollView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            height,
            emptyLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: Metrics.textInset),
            emptyLabel.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor),
        ])
    }
}

/// The floating layer's opaque paper, hairline and corners, with the line
/// under the field.
private final class QuickOpenBackground: NSView {
    private let dividerFromTop: CGFloat

    init(dividerFromTop: CGFloat) {
        self.dividerFromTop = dividerFromTop
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let radius = Theme.Metrics.floatingCornerRadius
        Theme.panelBackgroundColor.resolvedColor(for: effectiveAppearance).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
        let hairline = Theme.panelHairlineColor.resolvedColor(for: effectiveAppearance)
        hairline.setStroke()
        let edge = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.25, dy: 0.25), xRadius: radius - 0.25, yRadius: radius - 0.25)
        edge.lineWidth = 0.5
        edge.stroke()
        Theme.fillDivider(NSRect(x: 0, y: dividerFromTop, width: bounds.width, height: 1), color: hairline, appearance: effectiveAppearance)
    }
}

private final class QuickOpenTableView: NSTableView {
    var onHover: ((Int) -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.filter { $0.owner === self }.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }

    /// The row under a moving pointer is the one Return opens; a list that
    /// changes under a still pointer keeps the keyboard's choice.
    override func mouseMoved(with event: NSEvent) {
        let row = row(at: convert(event.locationInWindow, from: nil))
        if row >= 0, row != selectedRow { onHover?(row) }
    }
}

private final class QuickOpenRowView: ThemedTableRowView {
    override func selectionRect() -> NSRect { bounds.insetBy(dx: 6, dy: 1) }

    override func draw(_ dirtyRect: NSRect) {
        if isSelected { drawSelection(in: dirtyRect) }
    }
}

private final class QuickOpenCellView: NSTableCellView {
    private let title = NSTextField(labelWithString: "")
    private let folder = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        for label in [title, folder] {
            label.translatesAutoresizingMaskIntoConstraints = false
            label.lineBreakMode = .byTruncatingTail
            label.maximumNumberOfLines = 1
            label.setAccessibilityElement(false)
            addSubview(label)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        title.font = FontConfiguration.interfaceFont(size: 14)
        title.textColor = Theme.Ink.primary
        // The end of a path names the folder.
        folder.lineBreakMode = .byTruncatingHead
        folder.font = FontConfiguration.interfaceFont(size: 12)
        folder.textColor = Theme.Ink.tertiary
        // A long title gives way first, and the folder has its own limit.
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        title.setContentHuggingPriority(.required, for: .horizontal)
        folder.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            title.centerYAnchor.constraint(equalTo: centerYAnchor),
            folder.leadingAnchor.constraint(equalTo: title.trailingAnchor, constant: 10),
            folder.firstBaselineAnchor.constraint(equalTo: title.firstBaselineAnchor),
            folder.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -18),
            folder.widthAnchor.constraint(lessThanOrEqualToConstant: 150),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func show(_ item: QuickOpenPanel.Item) {
        title.stringValue = item.title
        folder.stringValue = item.folder
        title.addCharacterSpacing()
        folder.addCharacterSpacing()
    }
}
