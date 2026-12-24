import Cocoa

/// The library's tags between the search field and the note list, in one or
/// two rows. The list starts under it, so the first result is never hidden.
@MainActor
final class TagStripView: NSView {
    private enum Metrics {
        static let chipHeight: CGFloat = 24
        static let gap: CGFloat = 6
        static let top: CGFloat = 10
        static let bottom: CGFloat = 12
        static let rows = 2
    }

    var onChoose: ((String) -> Void)?
    private(set) var tags: [String] = []
    private var chips: [TagChip] = []
    private var shown = 0
    private lazy var height = heightAnchor.constraint(equalToConstant: 0)
    /// The list's distance from the field, 0 without the tags.
    private var listTop: NSLayoutConstraint?

    /// Goes under `field` and moves the top of `list`, which the storyboard
    /// puts right under the field, down by its own height while it shows.
    func install(under field: NSView, above list: NSView) {
        guard superview == nil, let container = field.superview else { return }
        listTop = container.constraints.first {
            $0.firstItem === list && $0.firstAttribute == .top && $0.secondItem === field && $0.secondAttribute == .bottom
        }
        translatesAutoresizingMaskIntoConstraints = false
        isHidden = true
        container.addSubview(self, positioned: .above, relativeTo: list)
        NSLayoutConstraint.activate([
            topAnchor.constraint(equalTo: field.bottomAnchor),
            leadingAnchor.constraint(equalTo: container.leadingAnchor),
            trailingAnchor.constraint(equalTo: container.trailingAnchor),
            height,
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(I18n.str("Tags"))
    }

    override var isFlipped: Bool { true }

    /// Nothing to offer hides it.
    func show(_ new: [String]) {
        if isHidden != new.isEmpty {
            isHidden = new.isEmpty
            placeList()
        }
        guard new != tags else { return }
        tags = new
        chips.forEach { $0.removeFromSuperview() }
        // Two rows hold no more than this, whatever the width.
        chips = new.prefix(40).map { tag in
            let chip = TagChip(tag: tag)
            chip.target = self
            chip.action = #selector(chosen(_:))
            addSubview(chip)
            return chip
        }
        needsLayout = true
    }

    @objc private func chosen(_ chip: TagChip) { onChoose?(chip.tagName) }

    override func layout() {
        super.layout()
        let inset: CGFloat = 13
        let right = bounds.width - inset
        var x = inset
        var row = 0
        shown = 0
        for chip in chips {
            let width = min(chip.fittingWidth, right - inset)
            if x > inset, x + width > right {
                row += 1
                x = inset
            }
            // The rest are less used, and typing `#` and a letter finds them.
            chip.isHidden = row >= Metrics.rows
            guard !chip.isHidden else { continue }
            chip.frame = NSRect(
                x: x, y: Metrics.top + CGFloat(row) * (Metrics.chipHeight + Metrics.gap), width: width, height: Metrics.chipHeight)
            x += width + Metrics.gap
            shown += 1
        }
        let rows = CGFloat(min(row + 1, Metrics.rows))
        let wanted = Metrics.top + rows * Metrics.chipHeight + (rows - 1) * Metrics.gap + Metrics.bottom
        if height.constant != wanted {
            height.constant = wanted
            placeList()
        }
    }

    private func placeList() {
        listTop?.constant = isHidden ? 0 : height.constant
    }

    var shownTags: [String] { chips.filter { !$0.isHidden }.map(\.tagName) }

    override func draw(_ dirtyRect: NSRect) {
        fillMiaoYanPaneBackground(dirtyRect.intersection(bounds))
        Theme.fillDivider(
            NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1), color: Theme.panelHairlineColor, appearance: effectiveAppearance)
    }

    /// A click between two chips is not a click on the note under them.
    override func mouseDown(with event: NSEvent) {}
}

private final class TagChip: NSButton {
    let tagName: String
    private var isHovered = false {
        didSet { needsDisplay = true }
    }
    private var text: NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        return NSAttributedString(
            string: "#" + tagName,
            attributes: [
                .font: FontConfiguration.interfaceFont(size: 12), .paragraphStyle: style,
                .foregroundColor: (isHovered || isHighlighted ? Theme.Ink.primary : Theme.Ink.secondary).resolvedColor(for: effectiveAppearance),
            ])
    }

    init(tag: String) {
        tagName = tag
        super.init(frame: .zero)
        isBordered = false
        title = "#" + tag
        focusRingType = .none
        // The typing stays in the search field.
        refusesFirstResponder = true
        setAccessibilityLabel("#" + tag)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    var fittingWidth: CGFloat { ceil(text.size().width) + 18 }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.filter { $0.owner === self }.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    override func draw(_ dirtyRect: NSRect) {
        let fill = isHovered || isHighlighted ? Theme.Settings.controlHoverFill : Theme.Settings.controlFill
        fill.resolvedColor(for: effectiveAppearance).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
        let text = text
        let size = text.size()
        text.draw(
            with: NSRect(x: 9, y: ((bounds.height - size.height) / 2).rounded(), width: bounds.width - 18, height: size.height),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}
