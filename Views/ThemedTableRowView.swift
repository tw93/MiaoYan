import Cocoa

@MainActor
class ThemedTableRowView: NSTableRowView {
    /// Increase Contrast in System Settings. Replaced in tests.
    static var increasesContrast: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast }

    override var isEmphasized: Bool {
        get { false }
        set {}
    }

    override var isSelected: Bool {
        didSet {
            if oldValue != isSelected {
                needsDisplay = true
            }
        }
    }

    override var backgroundColor: NSColor {
        get { .clear }
        set {}
    }

    override func drawBackground(in dirtyRect: NSRect) {}

    func selectionRect() -> NSRect {
        return bounds
    }

    func selectionBackgroundColor() -> NSColor {
        Theme.selectionBackgroundColor
    }

    override func drawSelection(in dirtyRect: NSRect) {
        if isSelected {
            let path = NSBezierPath(roundedRect: selectionRect(), xRadius: 8, yRadius: 8)
            selectionBackgroundColor().resolvedColor(for: effectiveAppearance).setFill()
            path.fill()

            // The sand fill is close to the paper; Increase Contrast asks
            // for an edge that can be seen.
            guard Self.increasesContrast() else { return }
            let edge = NSBezierPath(roundedRect: selectionRect().insetBy(dx: 0.5, dy: 0.5), xRadius: 7.5, yRadius: 7.5)
            Theme.editorTextColor.resolvedColor(for: effectiveAppearance).setStroke()
            edge.stroke()
        }
    }
}
