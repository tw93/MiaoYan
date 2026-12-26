import AppKit
import MiaoYanCore

@MainActor
class ContentViewController: NSViewController, NSPopoverDelegate {
    private static let contentWidth: CGFloat = 268

    private var wordsValueLabel: NSTextField!
    private var wordsTitleLabel: NSTextField!
    private var charsValueLabel: NSTextField!
    private var charsTitleLabel: NSTextField!
    private var paragraphsValueLabel: NSTextField!
    private var paragraphsTitleLabel: NSTextField!
    private var readingTimeValueLabel: NSTextField!
    private var readingTimeTitleLabel: NSTextField!

    private var modifiedTitleLabel: NSTextField!
    private var modifiedValueLabel: NSTextField!
    private var createdTitleLabel: NSTextField!
    private var createdValueLabel: NSTextField!

    private var backlinksTitleLabel: NSTextField!
    private var backlinksCountLabel: NSTextField!
    private var backlinksStack: NSStackView!
    private var scrollView: NSScrollView!
    private var scrollHeightConstraint: NSLayoutConstraint!
    private var topSeparator: NSView!
    private var bottomSeparator: NSView!
    private var backlinkRows: [BacklinkRowView] = []
    private var appearanceObservation: NSKeyValueObservation?

    /// The note to describe; the window leaves it nil and the list's
    /// selection is used.
    var note: Note?
    /// Invoked when a backlink row is clicked; defaults to routing through `miaoyan://goto/`.
    var onSelectBacklink: ((String) -> Void)?

    init() {
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 296, height: 240))
        view.wantsLayer = true
        appearanceObservation = view.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.updateAppearance()
            }
        }

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 14),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),
            stack.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -14),
        ])

        let wordsCell = makeMetricCell()
        let charsCell = makeMetricCell()
        let parasCell = makeMetricCell()
        let readCell = makeMetricCell()
        wordsValueLabel = wordsCell.value
        wordsTitleLabel = wordsCell.title
        charsValueLabel = charsCell.value
        charsTitleLabel = charsCell.title
        paragraphsValueLabel = parasCell.value
        paragraphsTitleLabel = parasCell.title
        readingTimeValueLabel = readCell.value
        readingTimeTitleLabel = readCell.title

        stack.addArrangedSubview(makeMetricRow(left: wordsCell.container, right: charsCell.container))
        stack.addArrangedSubview(makeMetricRow(left: parasCell.container, right: readCell.container))

        topSeparator = makeHairline()
        stack.addArrangedSubview(topSeparator)

        let modRow = makeDateRow()
        let creRow = makeDateRow()
        modifiedTitleLabel = modRow.title
        modifiedValueLabel = modRow.value
        createdTitleLabel = creRow.title
        createdValueLabel = creRow.value
        stack.addArrangedSubview(modRow.container)
        stack.addArrangedSubview(creRow.container)

        bottomSeparator = makeHairline()
        stack.addArrangedSubview(bottomSeparator)

        let headerRow = NSStackView()
        headerRow.orientation = .horizontal
        headerRow.alignment = .firstBaseline
        headerRow.translatesAutoresizingMaskIntoConstraints = false
        headerRow.widthAnchor.constraint(equalToConstant: Self.contentWidth).isActive = true

        backlinksTitleLabel = NSTextField(labelWithString: "")
        backlinksTitleLabel.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        backlinksCountLabel = NSTextField(labelWithString: "")
        backlinksCountLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        backlinksCountLabel.alignment = .right
        backlinksCountLabel.setContentHuggingPriority(.required, for: .horizontal)

        headerRow.addArrangedSubview(backlinksTitleLabel)
        headerRow.addArrangedSubview(NSView())
        headerRow.addArrangedSubview(backlinksCountLabel)
        stack.addArrangedSubview(headerRow)

        backlinksStack = NSStackView()
        backlinksStack.orientation = .vertical
        backlinksStack.alignment = .leading
        backlinksStack.spacing = 2
        backlinksStack.translatesAutoresizingMaskIntoConstraints = false

        let documentView = FlippedContainerView()
        documentView.translatesAutoresizingMaskIntoConstraints = false
        documentView.addSubview(backlinksStack)
        NSLayoutConstraint.activate([
            backlinksStack.topAnchor.constraint(equalTo: documentView.topAnchor),
            backlinksStack.leadingAnchor.constraint(equalTo: documentView.leadingAnchor),
            backlinksStack.trailingAnchor.constraint(equalTo: documentView.trailingAnchor),
            backlinksStack.bottomAnchor.constraint(equalTo: documentView.bottomAnchor),
            backlinksStack.widthAnchor.constraint(equalToConstant: Self.contentWidth),
        ])

        scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.widthAnchor.constraint(equalToConstant: Self.contentWidth).isActive = true
        scrollHeightConstraint = scrollView.heightAnchor.constraint(equalToConstant: 84)
        scrollHeightConstraint.isActive = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false
        scrollView.documentView = documentView

        stack.addArrangedSubview(scrollView)
        updateAppearance()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        refresh()
    }

    func refresh() {
        _ = view
        updateAppearance()

        guard let note = note ?? ViewController.shared()?.notesTableView.getSelectedNote() else { return }
        note.ensureContentLoaded()
        let raw = note.content.unLoadImages().string
        let stats = NoteStatistics.measure(raw)
        let locale = I18n.currentLocale

        let numberFormatter = NumberFormatter()
        numberFormatter.numberStyle = .decimal
        numberFormatter.locale = locale
        func formatted(_ value: Int) -> String {
            numberFormatter.string(from: NSNumber(value: value)) ?? "\(value)"
        }

        wordsTitleLabel.stringValue = I18n.str("Words")
        wordsValueLabel.stringValue = formatted(stats.words)
        charsTitleLabel.stringValue = I18n.str("Characters")
        charsValueLabel.stringValue = formatted(stats.characters)
        paragraphsTitleLabel.stringValue = I18n.str("Paragraphs")
        paragraphsValueLabel.stringValue = formatted(stats.paragraphs)
        readingTimeTitleLabel.stringValue = I18n.str("Reading Time")
        readingTimeValueLabel.stringValue = stats.formattedReadingTime(locale: locale)

        modifiedTitleLabel.stringValue = I18n.str("Modified")
        modifiedValueLabel.stringValue = note.getUpdateTime() ?? ""
        createdTitleLabel.stringValue = I18n.str("Created")
        createdValueLabel.stringValue = note.getCreateTime() ?? ""

        let env = AppEnvironment.current
        let backlinkItems = env.wikilinkIndex.getBacklinkItems(for: note, in: env.storage)
        backlinksTitleLabel.stringValue = I18n.str("Backlinks")
        rebuildBacklinkRows(backlinkItems)
        if backlinkItems.isEmpty {
            backlinksCountLabel.stringValue = I18n.str("None")
            scrollView.isHidden = true
        } else {
            backlinksCountLabel.stringValue = formatted(backlinkItems.count)
            let totalHeight = backlinkItems.reduce(CGFloat(0)) { $0 + ($1.snippet != nil ? 42 : 28) }
            scrollHeightConstraint.constant = min(totalHeight, 152)
            scrollView.isHidden = false
        }
        view.layoutSubtreeIfNeeded()
        preferredContentSize = view.fittingSize
    }

    func selectBacklink(_ title: String, line: Int? = nil) {
        if let onSelectBacklink {
            onSelectBacklink(title)
            return
        }
        (NSApp.delegate as? AppDelegate)?.openGotoTarget(title, targetLine: line ?? 0)
    }

    struct RenderedSummary: Equatable {
        let words: String
        let chars: String
        let paragraphs: String
        let readingTime: String
        let backlinks: [String]
    }

    /// Exposed for unit tests verifying rendered metrics and backlink rows.
    var renderedSummaryForTesting: RenderedSummary {
        RenderedSummary(
            words: wordsValueLabel.stringValue,
            chars: charsValueLabel.stringValue,
            paragraphs: paragraphsValueLabel.stringValue,
            readingTime: readingTimeValueLabel.stringValue,
            backlinks: backlinkRows.map(\.title)
        )
    }

    private struct LabeledPairViews {
        let container: NSStackView
        let title: NSTextField
        let value: NSTextField
    }

    private func rebuildBacklinkRows(_ items: [WikilinkIndex.BacklinkItem]) {
        backlinksStack.arrangedSubviews.forEach { sub in
            backlinksStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }
        backlinkRows = items.map { item in
            let row = BacklinkRowView(title: item.sourceTitle, snippet: item.snippet) { [weak self] picked in
                self?.selectBacklink(picked, line: item.line)
            }
            row.widthAnchor.constraint(equalToConstant: Self.contentWidth).isActive = true
            row.applyTheme()
            backlinksStack.addArrangedSubview(row)
            return row
        }
    }

    private func makeMetricCell() -> LabeledPairViews {
        let value = NSTextField(labelWithString: "0")
        value.font = NSFont.monospacedDigitSystemFont(ofSize: 16, weight: .semibold)
        value.lineBreakMode = .byTruncatingTail

        let title = NSTextField(labelWithString: "")
        title.font = NSFont.systemFont(ofSize: 12)
        title.lineBreakMode = .byTruncatingTail

        let cell = NSStackView(views: [value, title])
        cell.orientation = .vertical
        cell.alignment = .leading
        cell.spacing = 2
        cell.translatesAutoresizingMaskIntoConstraints = false
        return LabeledPairViews(container: cell, title: title, value: value)
    }

    private func makeMetricRow(left: NSView, right: NSView) -> NSStackView {
        let colWidth = (Self.contentWidth - 12) / 2
        left.widthAnchor.constraint(equalToConstant: colWidth).isActive = true
        right.widthAnchor.constraint(equalToConstant: colWidth).isActive = true
        let row = NSStackView(views: [left, right])
        row.orientation = .horizontal
        row.alignment = .top
        row.spacing = 12
        row.translatesAutoresizingMaskIntoConstraints = false
        row.widthAnchor.constraint(equalToConstant: Self.contentWidth).isActive = true
        return row
    }

    private func makeDateRow() -> LabeledPairViews {
        let title = NSTextField(labelWithString: "")
        title.font = NSFont.systemFont(ofSize: 12)
        title.setContentHuggingPriority(.required, for: .horizontal)

        let value = NSTextField(labelWithString: "")
        value.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        value.alignment = .right
        value.lineBreakMode = .byTruncatingTail

        let row = NSStackView(views: [title, NSView(), value])
        row.orientation = .horizontal
        row.alignment = .firstBaseline
        row.spacing = 8
        row.translatesAutoresizingMaskIntoConstraints = false
        row.widthAnchor.constraint(equalToConstant: Self.contentWidth).isActive = true
        return LabeledPairViews(container: row, title: title, value: value)
    }

    private func makeHairline() -> NSView {
        let line = NSView()
        line.wantsLayer = true
        line.translatesAutoresizingMaskIntoConstraints = false
        line.widthAnchor.constraint(equalToConstant: Self.contentWidth).isActive = true
        line.heightAnchor.constraint(equalToConstant: 0.5).isActive = true
        return line
    }

    private func updateAppearance() {
        view.layer?.backgroundColor = Theme.panelBackgroundColor.resolvedColor(for: view.effectiveAppearance).cgColor
        for label in [wordsValueLabel, charsValueLabel, paragraphsValueLabel, readingTimeValueLabel, modifiedValueLabel, createdValueLabel, backlinksTitleLabel] {
            label?.textColor = Theme.textColor
        }
        for label in [wordsTitleLabel, charsTitleLabel, paragraphsTitleLabel, readingTimeTitleLabel, modifiedTitleLabel, createdTitleLabel, backlinksCountLabel] {
            label?.textColor = Theme.secondaryTextColor
        }
        let hairline = Theme.panelHairlineColor.resolvedColor(for: view.effectiveAppearance).cgColor
        topSeparator?.layer?.backgroundColor = hairline
        bottomSeparator?.layer?.backgroundColor = hairline
        backlinkRows.forEach { $0.applyTheme() }
    }
}

private final class FlippedContainerView: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
private final class BacklinkRowView: NSView {
    let title: String
    private let snippet: String?
    private let onSelect: (String) -> Void
    private let titleField = NSTextField(labelWithString: "")
    private let snippetField = NSTextField(labelWithString: "")
    private let chevronView = NSImageView()
    private var isHovered = false {
        didSet { updateHighlight() }
    }
    private var tracking: NSTrackingArea?

    init(title: String, snippet: String? = nil, onSelect: @escaping (String) -> Void) {
        self.title = title
        self.snippet = snippet
        self.onSelect = onSelect
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = Theme.Metrics.selectionCornerRadius
        layer?.cornerCurve = .continuous
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: snippet != nil ? 40 : 26).isActive = true

        titleField.stringValue = title
        titleField.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        titleField.lineBreakMode = .byTruncatingTail
        titleField.translatesAutoresizingMaskIntoConstraints = false

        snippetField.stringValue = snippet ?? ""
        snippetField.font = NSFont.systemFont(ofSize: 10.5)
        snippetField.lineBreakMode = .byTruncatingTail
        snippetField.translatesAutoresizingMaskIntoConstraints = false
        snippetField.isHidden = snippet == nil

        if let symbol = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: Theme.Metrics.rowChevron, weight: .semibold))
        {
            chevronView.image = symbol
        }
        chevronView.translatesAutoresizingMaskIntoConstraints = false
        chevronView.setContentHuggingPriority(.required, for: .horizontal)

        titleField.setAccessibilityElement(false)
        snippetField.setAccessibilityElement(false)
        chevronView.setAccessibilityElement(false)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(snippet.map { "\(title), \($0)" } ?? title)

        addSubview(titleField)
        addSubview(chevronView)
        if snippet != nil {
            addSubview(snippetField)
            NSLayoutConstraint.activate([
                titleField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
                titleField.topAnchor.constraint(equalTo: topAnchor, constant: 4),
                titleField.trailingAnchor.constraint(lessThanOrEqualTo: chevronView.leadingAnchor, constant: -6),
                snippetField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
                snippetField.topAnchor.constraint(equalTo: titleField.bottomAnchor, constant: 1),
                snippetField.trailingAnchor.constraint(lessThanOrEqualTo: chevronView.leadingAnchor, constant: -6),
                chevronView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
                chevronView.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
        } else {
            NSLayoutConstraint.activate([
                titleField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
                titleField.centerYAnchor.constraint(equalTo: centerYAnchor),
                titleField.trailingAnchor.constraint(lessThanOrEqualTo: chevronView.leadingAnchor, constant: -6),
                chevronView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
                chevronView.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func applyTheme() {
        titleField.textColor = Theme.textColor
        snippetField.textColor = Theme.secondaryTextColor
        chevronView.contentTintColor = Theme.secondaryTextColor
        updateHighlight()
    }

    private func updateHighlight() {
        layer?.backgroundColor =
            isHovered
            ? Theme.selectionBackgroundColor.resolvedColor(for: effectiveAppearance).cgColor
            : NSColor.clear.cgColor
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        tracking = area
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
    }

    override var acceptsFirstResponder: Bool { true }

    override var focusRingMaskBounds: NSRect { bounds }

    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds, xRadius: Theme.Metrics.selectionCornerRadius, yRadius: Theme.Metrics.selectionCornerRadius).fill()
    }

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.isEmpty, event.keyCode == 36 || event.keyCode == 76 || event.charactersIgnoringModifiers == " " {
            onSelect(title)
            return
        }
        super.keyDown(with: event)
    }

    override func accessibilityPerformPress() -> Bool {
        onSelect(title)
        return true
    }

    override func mouseUp(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        guard bounds.contains(local) else { return }
        onSelect(title)
    }
}
