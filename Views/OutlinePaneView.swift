import Cocoa
import MiaoYanCore

/// The docked outline: a column at the right of the content that lists the
/// note's headings, drawn as the note list is. `OutlineController` fills it.
@MainActor
final class OutlinePaneView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    private enum Metrics {
        static let headerHeight: CGFloat = 52
        static let rowHeight: CGFloat = 28
        /// The words of a top heading stand on the note list's title line.
        static let textLeading: CGFloat = 20
        static let textTrailing: CGFloat = 16
        static let indent: CGFloat = 12
        /// Past this a heading keeps its step, or its words had no room.
        static let deepestStep = 4
        static let fontSize: CGFloat = 13
        static let buttonSize: CGFloat = 20
        static let glyphSize: CGFloat = 12
    }

    var onSelect: ((Int) -> Void)?
    var onFloat: (() -> Void)?
    var onClose: (() -> Void)?

    private let table = OutlineTableView()
    private let scrollView = NSScrollView()
    private let emptyLabel = NSTextField(labelWithString: "")
    private let floatButton = NSButton()
    private let closeButton = NSButton()
    private var headings: [NoteOutline.Heading] = []
    private var topLevel = 1

    override init(frame: NSRect) {
        super.init(frame: frame)
        setUp()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        // The rect asked can reach past the view, over the title bar beside it.
        fillMiaoYanPaneBackground(dirtyRect.intersection(bounds))
        let line = NSRect(x: 0, y: 0, width: 1, height: bounds.height)
        if line.intersects(dirtyRect) {
            Theme.fillDivider(line, color: Theme.splitDividerColor, appearance: effectiveAppearance)
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
        table.enumerateAvailableRowViews { row, _ in row.needsDisplay = true }
    }

    // MARK: - Content

    /// Shows a note's headings; nil when no note is open.
    func show(_ new: [NoteOutline.Heading]?) {
        emptyLabel.isHidden = new?.isEmpty != true
        let new = new ?? []
        guard new != headings else { return }
        let sameRows = new.map(\.title) == headings.map(\.title) && new.map(\.level) == headings.map(\.level)
        headings = new
        topLevel = new.map(\.level).min() ?? 1
        // Typing in the text moves every heading below it and changes no row.
        if !sameRows { table.reloadData() }
    }

    var currentRow: Int? { table.selectedRow >= 0 ? table.selectedRow : nil }

    func setCurrent(_ row: Int?) {
        guard row != currentRow else { return }
        let before = currentRow
        guard let row, headings.indices.contains(row) else {
            table.deselectAll(nil)
            if let before { restyle(before) }
            return
        }
        table.selectRowIndexes([row], byExtendingSelection: false)
        if let before { restyle(before) }
        restyle(row)
        table.scrollRowToVisible(row)
    }

    func setCanFloat(_ canFloat: Bool) {
        floatButton.isHidden = !canFloat
    }

    /// The interface font or language changed.
    func refreshText() {
        applyLabels()
        table.reloadData()
    }

    private func restyle(_ row: Int) {
        guard let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? OutlineCellView else { return }
        fill(cell, row: row)
    }

    private func fill(_ cell: OutlineCellView, row: Int) {
        let heading = headings[row]
        let step = min(heading.level - topLevel, Metrics.deepestStep)
        cell.show(
            heading.title, font: FontConfiguration.interfaceFont(size: Metrics.fontSize),
            color: row == table.selectedRow ? Theme.textColor : Theme.secondaryTextColor,
            leading: Metrics.textLeading + CGFloat(step) * Metrics.indent, trailing: Metrics.textTrailing)
        // VoiceOver reads the depth that the indent shows.
        cell.setAccessibilityLabel(String(format: I18n.str("%@, level %d"), heading.title, step + 1))
    }

    // MARK: - Table

    func numberOfRows(in tableView: NSTableView) -> Int { headings.count }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { OutlineRowView() }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let identifier = NSUserInterfaceItemIdentifier("outline")
        let cell = tableView.makeView(withIdentifier: identifier, owner: nil) as? OutlineCellView ?? OutlineCellView()
        cell.identifier = identifier
        fill(cell, row: row)
        return cell
    }

    @objc func rowClicked() {
        let row = table.clickedRow >= 0 ? table.clickedRow : table.selectedRow
        choose(row)
    }

    func choose(_ row: Int) {
        guard headings.indices.contains(row) else { return }
        setCurrent(row)
        onSelect?(row)
    }

    @objc private func floatClicked() { onFloat?() }
    @objc private func closeClicked() { onClose?() }

    // MARK: - Layout

    private func setUp() {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("outline"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .plain
        table.rowHeight = Metrics.rowHeight
        table.intercellSpacing = .zero
        table.backgroundColor = .clear
        table.selectionHighlightStyle = .none
        table.focusRingType = .none
        table.allowsEmptySelection = true
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(rowClicked)
        // The caret stays in the text while the pointer uses the outline.
        table.refusesFirstResponder = true

        scrollView.documentView = table
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.horizontalScrollElasticity = .none
        scrollView.autohidesScrollers = true
        OverlayScrollers.apply(to: scrollView)
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: 12, right: 0)

        emptyLabel.textColor = Theme.secondaryTextColor
        emptyLabel.isHidden = true

        for (button, symbol, action) in [
            (floatButton, "rectangle.inset.topright.filled", #selector(floatClicked)), (closeButton, "xmark", #selector(closeClicked)),
        ] {
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: Metrics.glyphSize, weight: .regular))
            button.target = self
            button.action = action
            Theme.configureChromeIconButton(button)
            button.contentTintColor = Theme.inactiveIconColor
        }
        applyLabels()

        for view in [scrollView, emptyLabel, floatButton, closeButton] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: topAnchor, constant: Metrics.headerHeight),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 1),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            emptyLabel.topAnchor.constraint(equalTo: scrollView.topAnchor, constant: 6),
            emptyLabel.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor, constant: Metrics.textLeading),
            closeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Metrics.textTrailing),
            closeButton.centerYAnchor.constraint(equalTo: topAnchor, constant: Metrics.headerHeight / 2),
            floatButton.trailingAnchor.constraint(equalTo: closeButton.leadingAnchor, constant: -12),
            floatButton.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),
        ])
        for button in [floatButton, closeButton] {
            button.widthAnchor.constraint(equalToConstant: Metrics.buttonSize).isActive = true
            button.heightAnchor.constraint(equalToConstant: Metrics.buttonSize).isActive = true
        }
    }

    private func applyLabels() {
        table.setAccessibilityLabel(I18n.str("Table of Contents"))
        emptyLabel.stringValue = I18n.str("No headings")
        emptyLabel.font = FontConfiguration.interfaceFont(size: Metrics.fontSize)
        for (button, label) in [(floatButton, "Float over the Preview"), (closeButton, "Close Table of Contents")] {
            button.toolTip = I18n.str(label)
            button.setAccessibilityLabel(I18n.str(label))
        }
    }
}

private final class OutlineTableView: NSTableView {
    /// The first click on an inactive window goes to the heading at once.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class OutlineRowView: ThemedTableRowView {
    override func selectionRect() -> NSRect { bounds.insetBy(dx: 8, dy: 1) }

    override func draw(_ dirtyRect: NSRect) {
        if isSelected { drawSelection(in: dirtyRect) }
    }
}

private final class OutlineCellView: NSTableCellView {
    private let label = NSTextField(labelWithString: "")
    private lazy var leading = label.leadingAnchor.constraint(equalTo: leadingAnchor)
    private lazy var trailing = label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor)

    init() {
        super.init(frame: .zero)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.allowsExpansionToolTips = true
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        // One element per row, read by the cell's own label.
        label.setAccessibilityElement(false)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        addSubview(label)
        textField = label
        NSLayoutConstraint.activate([leading, trailing, label.centerYAnchor.constraint(equalTo: centerYAnchor)])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func show(_ title: String, font: NSFont, color: NSColor, leading: CGFloat, trailing: CGFloat) {
        label.font = font
        label.stringValue = title
        label.textColor = color
        label.addCharacterSpacing()
        self.leading.constant = leading
        self.trailing.constant = -trailing
    }
}
