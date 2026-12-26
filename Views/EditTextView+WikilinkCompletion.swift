import AppKit
import MiaoYanCore

// MARK: - Wikilink (`[[`) Live Autocomplete

extension EditTextView {
    var isWikilinkCompletionVisible: Bool {
        wikilinkPopup?.isVisible == true
    }

    /// The SwiftUI window takes the editor out for a preview or a presentation, which asks no responder to resign.
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { hideWikilinkCompletion(dismissedByUser: false) }
        super.viewWillMove(toWindow: newWindow)
    }

    private func activeWikilinkQuery() -> WikilinkEditing.ActiveQuery? {
        guard let storage = textStorage else { return nil }
        return WikilinkEditing.activeQuery(
            in: storage.mutableString, caret: selectedRange().location, codeLines: storage.codeLines)
    }

    func handleWikilinkCompletionKeyDown(_ event: NSEvent) -> Bool {
        guard isWikilinkCompletionVisible, !hasMarkedText() else { return false }
        guard activeWikilinkQuery() != nil else {
            hideWikilinkCompletion(dismissedByUser: false)
            return false
        }
        // Arrow keys on macOS hardware carry .numericPad and .function in
        // .deviceIndependentFlagsMask; only reject user modifier keys.
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard flags.isEmpty else { return false }
        switch Int(event.keyCode) {
        case 125:  // kVK_DownArrow
            wikilinkPopup?.moveSelection(1)
            return true
        case 126:  // kVK_UpArrow
            wikilinkPopup?.moveSelection(-1)
            return true
        case 36, 48:  // kVK_Return, kVK_Tab
            return acceptWikilinkCompletion()
        case 53:  // kVK_Escape
            shouldIgnoreEscapeNavigation = true
            hideWikilinkCompletion(dismissedByUser: true)
            return true
        default:
            return false
        }
    }

    func candidateWikilinkTitles(for query: String, openOffset: Int? = nil) -> [String] {
        let currentTitle = storageNote?.title ?? EditTextView.note?.title
        let candidates: WikilinkEditing.Candidates
        if let openOffset, cachedWikilinkOpenOffset == openOffset, let cachedWikilinkCandidates {
            candidates = cachedWikilinkCandidates
        } else {
            let activeNotes = storage.noteList
                .filter { !$0.isTrash() && !$0.project.isExternal }
                .sorted { $0.modifiedLocalAt > $1.modifiedLocalAt }
            // Count titles across the library so duplicate note titles in
            // different folders surface with `Folder/Title` disambiguation.
            let rootPath = storage.getMainProject().url.resolvingSymlinksInPath().path
            var countsByLowerTitle: [String: Int] = [:]
            for note in activeNotes {
                countsByLowerTitle[note.title.lowercased(), default: 0] += 1
            }
            for entry in AppEnvironment.current.wikilinkIndex.indexedFiles {
                let lower = entry.title.lowercased()
                if !activeNotes.contains(where: { $0.url.resolvingSymlinksInPath().path == entry.url.resolvingSymlinksInPath().path }) {
                    countsByLowerTitle[lower, default: 0] += 1
                }
            }
            func displayTarget(title: String, url: URL) -> String {
                guard (countsByLowerTitle[title.lowercased()] ?? 0) > 1 else { return title }
                let dir = url.deletingLastPathComponent().resolvingSymlinksInPath().path
                if dir.hasPrefix(rootPath + "/") {
                    let rel = String(dir.dropFirst(rootPath.count + 1))
                    if !rel.isEmpty { return "\(rel)/\(title)" }
                }
                return title
            }
            let recent = activeNotes.map { displayTarget(title: $0.title, url: $0.url) }
            let recentSet = Set(recent)
            let indexed = Set(
                AppEnvironment.current.wikilinkIndex.indexedFiles.map { displayTarget(title: $0.title, url: $0.url) }
            ).union(AppEnvironment.current.wikilinkIndex.allIndexedTitles.filter { (countsByLowerTitle[$0.lowercased()] ?? 0) <= 1 })
                .subtracting(recentSet)
                .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            candidates = WikilinkEditing.Candidates(titles: recent + indexed)
            if let openOffset {
                cachedWikilinkOpenOffset = openOffset
                cachedWikilinkCandidates = candidates
            }
        }
        return WikilinkEditing.rankCandidates(
            candidates,
            query: query,
            excluding: currentTitle,
            limit: 24)
    }

    func refreshWikilinkCompletion() {
        // Composing only hides the list: clearing the dismissal as well
        // brought it back after Escape at every word committed.
        if hasMarkedText() {
            wikilinkPopup?.hide()
            return
        }
        guard isEditable, !isPreviewModeActive,
            let hostWindow = window, hostWindow.isVisible, hostWindow.firstResponder === self
        else {
            hideWikilinkCompletion(dismissedByUser: false)
            return
        }

        let caret = selectedRange().location
        guard selectedRange().length == 0,
            let active = activeWikilinkQuery()
        else {
            dismissedWikilinkOpenOffset = nil
            cachedWikilinkOpenOffset = nil
            cachedWikilinkCandidates = nil
            hideWikilinkCompletion(dismissedByUser: false)
            return
        }

        if dismissedWikilinkOpenOffset == active.openLocation {
            hideWikilinkCompletion(dismissedByUser: true)
            return
        }
        dismissedWikilinkOpenOffset = nil

        let items = candidateWikilinkTitles(for: active.query, openOffset: active.openLocation)
        guard !items.isEmpty else {
            hideWikilinkCompletion(dismissedByUser: false)
            return
        }

        var actual = NSRange(location: 0, length: 0)
        let caretScreenRect = firstRect(
            forCharacterRange: NSRange(location: min(caret, (string as NSString).length), length: 0),
            actualRange: &actual)
        let popup =
            wikilinkPopup
            ?? WikilinkCompletionPopup { [weak self] chosen in
                _ = self?.acceptWikilinkCompletion(chosenTitle: chosen)
            }
        wikilinkPopup = popup
        popup.show(items: items, nearScreenRect: caretScreenRect, parentWindow: hostWindow)
    }

    func hideWikilinkCompletion(dismissedByUser: Bool) {
        if dismissedByUser,
            let active = activeWikilinkQuery()
        {
            dismissedWikilinkOpenOffset = active.openLocation
        } else if !dismissedByUser {
            dismissedWikilinkOpenOffset = nil
        }
        wikilinkPopup?.hide()
    }

    @discardableResult
    func acceptWikilinkCompletion(chosenTitle: String? = nil) -> Bool {
        guard let targetTitle = chosenTitle ?? wikilinkPopup?.selectedTitle,
            let active = activeWikilinkQuery()
        else {
            hideWikilinkCompletion(dismissedByUser: false)
            return false
        }
        hideWikilinkCompletion(dismissedByUser: false)
        let edit = WikilinkEditing.completionEdit(for: targetTitle, query: active)
        breakUndoCoalescing()
        insertText(edit.replacement, replacementRange: edit.range)
        setSelectedRange(edit.selection)
        fillHighlightLinks(range: paragraphsAroundCaret())
        saveCursorPosition()
        return true
    }
}

@MainActor
final class WikilinkCompletionPopup {
    private static let panelWidth: CGFloat = 280
    private static let rowHeight: CGFloat = 28
    private static let rowSpacing: CGFloat = 2
    private static let innerPadding: CGFloat = 5
    private static let maxVisibleRows = 7

    private let panel: NSPanel
    private let containerView = PopupContainerView()
    private let scrollView = NSScrollView()
    private let documentView = PopupDocumentView()
    private var rowViews: [PopupRowView] = []
    private var items: [String] = []
    private var selectedIndex = 0
    private let onSelect: (String) -> Void

    var isVisible: Bool { panel.isVisible && !items.isEmpty }
    var selectedTitle: String? {
        items.indices.contains(selectedIndex) ? items[selectedIndex] : nil
    }

    init(onSelect: @escaping (String) -> Void) {
        self.onSelect = onSelect
        let p = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: Self.panelWidth, height: 40),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.ignoresMouseEvents = false
        p.level = .floating
        p.hidesOnDeactivate = true

        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        OverlayScrollers.apply(to: scrollView)
        scrollView.documentView = documentView
        containerView.addSubview(scrollView)

        p.contentView = containerView
        self.panel = p
    }

    func show(items: [String], nearScreenRect rect: NSRect, parentWindow: NSWindow) {
        let previousSelection = selectedTitle
        self.items = items
        if let prev = previousSelection, let idx = items.firstIndex(of: prev) {
            selectedIndex = idx
        } else {
            selectedIndex = 0
        }

        panel.appearance = parentWindow.effectiveAppearance
        let width = Self.panelWidth
        let contentHeight =
            CGFloat(items.count) * Self.rowHeight
            + CGFloat(max(0, items.count - 1)) * Self.rowSpacing
            + Self.innerPadding * 2
        let visibleCount = min(items.count, Self.maxVisibleRows)
        let visibleHeight =
            CGFloat(visibleCount) * Self.rowHeight
            + CGFloat(max(0, visibleCount - 1)) * Self.rowSpacing
            + Self.innerPadding * 2 + 2

        let screenFrame =
            parentWindow.screen?.visibleFrame
            ?? NSScreen.main?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var originX = min(max(screenFrame.minX + 8, rect.minX), screenFrame.maxX - width - 8)
        var originY = rect.minY - visibleHeight - 6
        if originY < screenFrame.minY + 8 {
            originY = rect.maxY + 6
        }
        originX = originX.rounded()
        originY = originY.rounded()

        containerView.frame = NSRect(x: 0, y: 0, width: width, height: visibleHeight)
        scrollView.frame = NSRect(x: 1, y: 1, width: width - 2, height: visibleHeight - 2)
        documentView.frame = NSRect(x: 0, y: 0, width: width - 2, height: contentHeight)
        rebuildRows(rowWidth: width - 2 - Self.innerPadding * 2)

        panel.setFrame(NSRect(x: originX, y: originY, width: width, height: visibleHeight), display: true)
        panel.invalidateShadow()
        containerView.needsDisplay = true
        scrollSelectedRowToVisible()
        if panel.parent !== parentWindow {
            parentWindow.addChildWindow(panel, ordered: .above)
        }
        panel.orderFront(nil)
    }

    func hide() {
        items = []
        if let parent = panel.parent {
            parent.removeChildWindow(panel)
        }
        panel.orderOut(nil)
    }

    func moveSelection(_ delta: Int) {
        guard !items.isEmpty else { return }
        selectedIndex = (selectedIndex + delta + items.count) % items.count
        for (idx, row) in rowViews.enumerated() {
            row.isSelected = idx == selectedIndex
        }
        scrollSelectedRowToVisible()
    }

    private func scrollSelectedRowToVisible() {
        guard rowViews.indices.contains(selectedIndex) else { return }
        let target = rowViews[selectedIndex].frame.insetBy(dx: 0, dy: -Self.innerPadding)
        documentView.scrollToVisible(target)
    }

    private func rebuildRows(rowWidth: CGFloat) {
        rowViews.forEach { $0.removeFromSuperview() }
        rowViews.removeAll(keepingCapacity: true)
        for (idx, title) in items.enumerated() {
            let y = Self.innerPadding + CGFloat(idx) * (Self.rowHeight + Self.rowSpacing)
            let row = PopupRowView(
                frame: NSRect(x: Self.innerPadding, y: y, width: rowWidth, height: Self.rowHeight),
                title: title,
                isSelected: idx == selectedIndex,
                onHover: { [weak self] in
                    guard let self, self.items.indices.contains(idx), self.selectedIndex != idx else { return }
                    self.selectedIndex = idx
                    for (i, r) in self.rowViews.enumerated() { r.isSelected = i == idx }
                },
                onClick: { [weak self] in
                    self?.onSelect(title)
                }
            )
            rowViews.append(row)
            documentView.addSubview(row)
        }
    }

    private final class PopupDocumentView: NSView {
        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    /// Paints solid backing-store pixels in `draw(_:)` so macOS WindowServer
    /// never clicks through the non-activating panel into the editor underneath.
    private final class PopupContainerView: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            needsDisplay = true
        }

        override func draw(_ dirtyRect: NSRect) {
            let radius = Theme.Metrics.floatingCornerRadius
            let appearance = effectiveAppearance
            let fill = Theme.panelBackgroundColor.resolvedColor(for: appearance)
            let stroke = Theme.panelHairlineColor.resolvedColor(for: appearance)
            let bgPath = NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius)
            fill.setFill()
            bgPath.fill()
            let strokePath = NSBezierPath(
                roundedRect: bounds.insetBy(dx: 0.25, dy: 0.25),
                xRadius: max(0, radius - 0.25),
                yRadius: max(0, radius - 0.25))
            strokePath.lineWidth = 0.5
            stroke.setStroke()
            strokePath.stroke()
        }
    }

    private final class PopupRowView: NSView {
        private let label = NSTextField(labelWithString: "")
        private let onHover: () -> Void
        private let onClick: () -> Void
        private var tracking: NSTrackingArea?

        var isSelected: Bool {
            didSet {
                if isSelected != oldValue { needsDisplay = true }
            }
        }

        init(
            frame: NSRect,
            title: String,
            isSelected: Bool,
            onHover: @escaping () -> Void,
            onClick: @escaping () -> Void
        ) {
            self.isSelected = isSelected
            self.onHover = onHover
            self.onClick = onClick
            super.init(frame: frame)

            label.stringValue = title
            label.alignment = .left
            label.font = NSFont.systemFont(ofSize: 13, weight: .regular)
            label.textColor = Theme.Ink.primary
            label.lineBreakMode = .byTruncatingTail
            label.translatesAutoresizingMaskIntoConstraints = false
            addSubview(label)
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
                label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
                label.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func hitTest(_ point: NSPoint) -> NSView? {
            let local = superview.map { convert(point, from: $0) } ?? point
            return bounds.contains(local) ? self : nil
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let tracking { removeTrackingArea(tracking) }
            let area = NSTrackingArea(
                rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
            addTrackingArea(area)
            tracking = area
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            label.textColor = Theme.Ink.primary.resolvedColor(for: effectiveAppearance)
            needsDisplay = true
        }

        override func mouseEntered(with event: NSEvent) {
            onHover()
        }

        override func mouseDown(with event: NSEvent) {
            onClick()
        }

        override func draw(_ dirtyRect: NSRect) {
            let appearance = effectiveAppearance
            label.textColor = Theme.Ink.primary.resolvedColor(for: appearance)
            guard isSelected else { return }
            let path = NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6)
            Theme.selectionBackgroundColor.resolvedColor(for: appearance).setFill()
            path.fill()
        }
    }
}
