import Carbon.HIToolbox
import Cocoa

@MainActor
class PreviewSearchBar: NSView {
    /// Without its magnifier and clear button a search field starts its text
    /// on the capsule's rounded edge; keep it as far in as the list's search.
    private final class InsetCell: NSSearchFieldCell {
        override func searchTextRect(forBounds rect: NSRect) -> NSRect {
            var text = super.searchTextRect(forBounds: rect)
            text.origin.x = rect.minX + SearchFieldCell.padding
            text.size.width = rect.width - SearchFieldCell.padding * 2
            return text
        }

        override func drawingRect(forBounds rect: NSRect) -> NSRect {
            searchTextRect(forBounds: rect)
        }
    }

    private class InsetField: NSSearchField {
        override class var cellClass: AnyClass? {
            get { InsetCell.self }
            set {}
        }
    }

    private final class SearchField: InsetField {
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            if handlePreviewShortcuts(event) {
                return true
            }
            return false
        }

        override func keyDown(with event: NSEvent) {
            if handlePreviewShortcuts(event) {
                return
            }
            super.keyDown(with: event)
        }

        private func handlePreviewShortcuts(_ event: NSEvent) -> Bool {
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard flags.contains(.command), !flags.contains(.option), !flags.contains(.control) else {
                return false
            }

            switch Int(event.keyCode) {
            case Int(kVK_ANSI_3):
                if NSApp.sendAction(#selector(ViewController.togglePreview(_:)), to: nil, from: self) {
                    return true
                }
                AppContext.shared.viewController?.togglePreview()
                return true
            case Int(kVK_ANSI_4):
                if NSApp.sendAction(#selector(ViewController.togglePresentation(_:)), to: nil, from: self) {
                    return true
                }
                AppContext.shared.viewController?.togglePresentation()
                return true
            default:
                return false
            }
        }
    }

    enum Mode {
        case find
        case replace
    }

    private let searchField = SearchField()
    private let replaceField = InsetField()
    private let matchLabel = NSTextField()
    private let previousButton = NSButton()
    private let nextButton = NSButton()
    private let replaceButton = NSButton()
    private let replaceAllButton = NSButton()
    private let doneButton = NSButton()
    private var panelBaseColor: NSColor = Theme.backgroundColor

    private var currentMatchIndex: Int = 0
    private var totalMatches: Int = 0
    private var mode: Mode = .find

    var onSearch: ((String) -> Void)?
    var onNext: (() -> Void)?
    var onPrevious: (() -> Void)?
    var onReplace: ((String) -> Void)?
    var onReplaceAll: ((String) -> Void)?
    var onClose: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        setupUI()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupUI()
    }

    private func setupUI() {
        translatesAutoresizingMaskIntoConstraints = false
        autoresizingMask = []
        wantsLayer = true
        applyCornerMask()
        layer?.borderWidth = 0
        layer?.borderColor = nil
        updatePanelBackground()

        searchField.placeholderString = I18n.str("Search")
        searchField.font = NSFont.systemFont(ofSize: 13)
        searchField.target = self
        searchField.action = #selector(searchFieldChanged)
        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.sendsSearchStringImmediately = true
        searchField.focusRingType = .none
        searchField.delegate = self
        if let cell = searchField.cell as? NSSearchFieldCell {
            cell.focusRingType = .none
            cell.searchButtonCell = nil
            cell.cancelButtonCell = nil
        }
        addSubview(searchField)

        replaceField.placeholderString = I18n.str("Replace")
        replaceField.font = NSFont.systemFont(ofSize: 13)
        replaceField.translatesAutoresizingMaskIntoConstraints = false
        replaceField.focusRingType = .none
        replaceField.delegate = self
        if let cell = replaceField.cell as? NSSearchFieldCell {
            cell.focusRingType = .none
            cell.searchButtonCell = nil
            cell.cancelButtonCell = nil
        }
        addSubview(replaceField)

        matchLabel.isEditable = false
        matchLabel.isBordered = false
        matchLabel.drawsBackground = false
        matchLabel.font = NSFont.systemFont(ofSize: 12)
        matchLabel.textColor = .secondaryLabelColor
        matchLabel.alignment = .center
        matchLabel.stringValue = ""
        matchLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(matchLabel)

        previousButton.image = NSImage(systemSymbolName: "chevron.up", accessibilityDescription: I18n.str("Previous"))
        previousButton.bezelStyle = .shadowlessSquare
        previousButton.isBordered = false
        previousButton.target = self
        previousButton.action = #selector(previousClicked)
        previousButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(previousButton)

        nextButton.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: I18n.str("Next"))
        nextButton.bezelStyle = .shadowlessSquare
        nextButton.isBordered = false
        nextButton.target = self
        nextButton.action = #selector(nextClicked)
        nextButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(nextButton)

        replaceButton.image = NSImage(named: "icon_replace")
        replaceButton.toolTip = I18n.str("Replace")
        replaceButton.setAccessibilityLabel(I18n.str("Replace"))
        replaceButton.bezelStyle = .shadowlessSquare
        replaceButton.isBordered = false
        replaceButton.target = self
        replaceButton.action = #selector(replaceClicked)
        replaceButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(replaceButton)

        replaceAllButton.image = NSImage(named: "icon_replace_all")
        replaceAllButton.toolTip = I18n.str("Replace All")
        replaceAllButton.setAccessibilityLabel(I18n.str("Replace All"))
        replaceAllButton.bezelStyle = .shadowlessSquare
        replaceAllButton.isBordered = false
        replaceAllButton.target = self
        replaceAllButton.action = #selector(replaceAllClicked)
        replaceAllButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(replaceAllButton)

        doneButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: I18n.str("Done"))
        doneButton.bezelStyle = .shadowlessSquare
        doneButton.isBordered = false
        doneButton.target = self
        doneButton.action = #selector(doneClicked)
        doneButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(doneButton)

        replaceField.isHidden = true
        replaceButton.isHidden = true
        replaceAllButton.isHidden = true

        setupConstraints()
    }

    private var searchFieldTopConstraint: NSLayoutConstraint!

    /// The bar's width where the pane has the room.
    static let preferredWidth: CGFloat = 360

    /// Holds the bar at the pane's right edge and inside its left one: in a
    /// split narrower than the bar it ran over the note list.
    func constraints(in pane: NSView, trailing: CGFloat) -> [NSLayoutConstraint] {
        let width = widthAnchor.constraint(equalToConstant: Self.preferredWidth)
        width.priority = .defaultHigh
        let leading = leadingAnchor.constraint(greaterThanOrEqualTo: pane.leadingAnchor, constant: 8)
        leading.priority = .required - 1
        return [topAnchor.constraint(equalTo: pane.topAnchor), trailingAnchor.constraint(equalTo: pane.trailingAnchor, constant: -trailing), width, leading]
    }

    private func setupConstraints() {
        searchFieldTopConstraint = searchField.topAnchor.constraint(equalTo: topAnchor, constant: 8)
        // The fields give way in a narrow pane; the buttons keep their size.
        let fieldWidth = searchField.widthAnchor.constraint(equalToConstant: 180)
        fieldWidth.priority = .defaultHigh + 1

        NSLayoutConstraint.activate([
            searchField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            searchFieldTopConstraint,
            fieldWidth,
            searchField.widthAnchor.constraint(greaterThanOrEqualToConstant: 70),

            matchLabel.leadingAnchor.constraint(equalTo: searchField.trailingAnchor, constant: 6),
            matchLabel.centerYAnchor.constraint(equalTo: searchField.centerYAnchor),
            matchLabel.widthAnchor.constraint(equalToConstant: 50),

            previousButton.leadingAnchor.constraint(equalTo: matchLabel.trailingAnchor, constant: 6),
            previousButton.centerYAnchor.constraint(equalTo: searchField.centerYAnchor),
            previousButton.widthAnchor.constraint(equalToConstant: 28),
            previousButton.heightAnchor.constraint(equalToConstant: 22),

            nextButton.leadingAnchor.constraint(equalTo: previousButton.trailingAnchor, constant: 2),
            nextButton.centerYAnchor.constraint(equalTo: searchField.centerYAnchor),
            nextButton.widthAnchor.constraint(equalToConstant: 28),
            nextButton.heightAnchor.constraint(equalToConstant: 22),

            doneButton.leadingAnchor.constraint(greaterThanOrEqualTo: nextButton.trailingAnchor, constant: 8),
            doneButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            doneButton.centerYAnchor.constraint(equalTo: searchField.centerYAnchor),
            doneButton.widthAnchor.constraint(equalToConstant: 28),
            doneButton.heightAnchor.constraint(equalToConstant: 22),

            replaceField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            replaceField.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 6),
            replaceField.widthAnchor.constraint(equalTo: searchField.widthAnchor),

            replaceButton.leadingAnchor.constraint(equalTo: previousButton.leadingAnchor),
            replaceButton.centerYAnchor.constraint(equalTo: replaceField.centerYAnchor),
            replaceButton.widthAnchor.constraint(equalToConstant: 28),
            replaceButton.heightAnchor.constraint(equalToConstant: 22),

            replaceAllButton.leadingAnchor.constraint(equalTo: replaceButton.trailingAnchor, constant: 2),
            replaceAllButton.centerYAnchor.constraint(equalTo: replaceField.centerYAnchor),
            replaceAllButton.widthAnchor.constraint(equalToConstant: 28),
            replaceAllButton.heightAnchor.constraint(equalToConstant: 22),
        ])
    }

    @objc private func searchFieldChanged() {
        let searchText = searchField.stringValue
        onSearch?(searchText)
    }

    @objc private func previousClicked() {
        onPrevious?()
    }

    @objc private func nextClicked() {
        onNext?()
    }

    @objc private func replaceClicked() {
        let replaceText = replaceField.stringValue
        onReplace?(replaceText)
    }

    @objc private func replaceAllClicked() {
        let replaceText = replaceField.stringValue
        onReplaceAll?(replaceText)
    }

    @objc private func doneClicked() {
        onClose?()
    }

    func updateMatchInfo(current: Int, total: Int) {
        currentMatchIndex = current
        totalMatches = total

        if total > 0 {
            matchLabel.stringValue = "\(current)/\(total)"
            matchLabel.textColor = .labelColor
        } else if !searchField.stringValue.isEmpty {
            matchLabel.stringValue = "0/0"
            matchLabel.textColor = Theme.linkColor
        } else {
            matchLabel.stringValue = ""
        }

        previousButton.isEnabled = total > 0
        nextButton.isEnabled = total > 0
        replaceButton.isEnabled = total > 0
        replaceAllButton.isEnabled = total > 0
    }

    func setMode(_ newMode: Mode) {
        mode = newMode
        let isReplaceMode = (mode == .replace)
        replaceField.isHidden = !isReplaceMode
        replaceButton.isHidden = !isReplaceMode
        replaceAllButton.isHidden = !isReplaceMode

        if isReplaceMode {
            searchFieldTopConstraint.constant = 11
        } else {
            searchFieldTopConstraint.constant = 8
        }
    }

    private func clearSearchField() {
        if let editor = searchField.currentEditor() {
            editor.selectAll(nil)
            editor.delete(nil)
        }
        searchField.stringValue = ""
        onSearch?("")
    }

    func focusSearchField(selectAll: Bool = false) {
        window?.makeFirstResponder(searchField)
        if selectAll, let editor = searchField.currentEditor() {
            DispatchQueue.main.async {
                editor.selectAll(nil)
            }
        }
    }

    func setSearchText(_ text: String, selectAll: Bool = true) {
        searchField.stringValue = text
        if selectAll {
            window?.makeFirstResponder(searchField)
            if let editor = searchField.currentEditor() {
                editor.selectAll(nil)
            }
        }
    }

    func configureAppearance(baseColor: NSColor) {
        panelBaseColor = baseColor
        updatePanelBackground()
    }

    var searchText: String {
        searchField.stringValue
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if event.keyCode == kVK_Delete,
            flags.contains(.command),
            !flags.contains(.option),
            !flags.contains(.control),
            let firstResponder = window?.firstResponder as? NSTextView
        {
            if let editor = replaceField.currentEditor() as? NSTextView, firstResponder === editor {
                guard !editor.hasMarkedText() else { return false }
                editor.string = ""
                return true
            }
            if let editor = searchField.currentEditor() as? NSTextView, firstResponder === editor {
                guard !editor.hasMarkedText() else { return false }
                clearSearchField()
                return true
            }
        }
        return false
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onClose?()
        } else if event.keyCode == 36 {
            if event.modifierFlags.contains(.shift) {
                onPrevious?()
            } else {
                onNext?()
            }
        } else {
            super.keyDown(with: event)
        }
    }
}

extension PreviewSearchBar: NSSearchFieldDelegate {
    func controlTextDidChange(_ obj: Notification) {
        guard obj.object as? NSControl !== replaceField else { return }
        let searchText = searchField.stringValue
        onSearch?(searchText)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard !textView.hasMarkedText() else { return false }
        if control === replaceField {
            return replaceFieldCommand(commandSelector)
        }
        switch commandSelector {
        case #selector(NSResponder.insertTab(_:)) where mode == .replace, #selector(NSResponder.insertBacktab(_:)) where mode == .replace:
            window?.makeFirstResponder(replaceField)
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            onClose?()
            return true
        case #selector(NSText.deleteToBeginningOfLine(_:)),
            #selector(NSText.deleteToBeginningOfParagraph(_:)):
            clearSearchField()
            return true
        case #selector(NSResponder.insertNewline(_:)),
            #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                onPrevious?()
            } else {
                onNext?()
            }
            return true
        default:
            return false
        }
    }

    private func replaceFieldCommand(_ commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)):
            window?.makeFirstResponder(searchField)
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            onClose?()
            return true
        case #selector(NSResponder.insertNewline(_:)),
            #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
            if replaceButton.isEnabled { replaceClicked() }
            return true
        default:
            return false
        }
    }
}

extension PreviewSearchBar {
    /// Perceived brightness of `color`, or nil when it cannot be resolved.
    fileprivate static func luminance(of color: NSColor) -> CGFloat? {
        guard let rgb = color.usingColorSpace(.sRGB) else { return nil }
        return 0.2126 * rgb.redComponent + 0.7152 * rgb.greenComponent + 0.0722 * rgb.blueComponent
    }

    fileprivate static func isDarkPanel(_ color: NSColor) -> Bool {
        (luminance(of: color) ?? 1) < 0.5
    }

    fileprivate static func panelBackgroundColor(base: NSColor) -> NSColor {
        guard let rgb = base.usingColorSpace(.sRGB) else {
            return base
        }
        if isDarkPanel(rgb) {
            // Dark mode: deepen the tone slightly for clearer separation
            return (rgb.shadow(withLevel: 0.18) ?? rgb)
        } else {
            // Light mode: add subtle depth so the bar stays visible
            return (rgb.shadow(withLevel: 0.08) ?? rgb)
        }
    }

    fileprivate func updatePanelBackground() {
        guard wantsLayer else { return }
        let panelColor = PreviewSearchBar.panelBackgroundColor(base: panelBaseColor)
        layer?.backgroundColor = panelColor.cgColor

        // The fill is a computed colour, but the search field, the match count
        // and every SF Symbol glyph render against the view's own appearance,
        // which is the window's. On a dark panel inside a light window that
        // left near-black chevrons and a close button on a near-black bar,
        // and a bright search field beside them (#557). Pin the appearance to
        // the panel so all of them follow the surface they sit on, the way
        // Toast pins its hairline to the dark pill it draws.
        appearance = NSAppearance(named: PreviewSearchBar.isDarkPanel(panelColor) ? .darkAqua : .aqua)

        updateShadowAppearance(for: panelColor)
        applyCornerMask()
    }

    fileprivate func updateShadowAppearance(for color: NSColor) {
        guard wantsLayer, PreviewSearchBar.luminance(of: color) != nil else { return }
        Theme.FloatingShadow.apply(to: layer, onDarkSurface: PreviewSearchBar.isDarkPanel(color))
    }

    fileprivate func applyCornerMask() {
        guard wantsLayer else { return }
        layer?.cornerRadius = Theme.Metrics.floatingCornerRadius
        layer?.maskedCorners = [.layerMinXMinYCorner, .layerMinXMaxYCorner]
        // The corner radius already rounds the fill; masking to bounds
        // also cut away the FloatingShadow on this same layer.
        layer?.masksToBounds = false
    }
}
