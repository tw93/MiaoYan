import AppKit

/// The empty unified toolbar that puts a window's traffic lights on the line
/// of the 52pt header the window draws itself. The header's own controls lie
/// under the system's title bar and rely on it being clear and letting clicks
/// through. macOS 26.0 is reported to do neither: it paints the title bar
/// over the top of the scroll views and its toolbar keeps the clicks.
@MainActor
enum HeaderToolbar {
    /// The line the header's controls sit on, down from the window's top.
    static let controlLine: CGFloat = 26

    /// macOS 26.0.x goes without the toolbar: the plain title bar ends above
    /// the scroll views, and only the traffic lights sit higher.
    static func isSafe(on version: OperatingSystemVersion) -> Bool {
        !(version.majorVersion == 26 && version.minorVersion == 0)
    }

    static func install(
        on window: NSWindow, identifier: String,
        version: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion
    ) {
        window.titlebarSeparatorStyle = .none
        guard isSafe(on: version) else { return }
        window.toolbar = NSToolbar(identifier: identifier)
        window.toolbarStyle = .unified
        // A later version that keeps the clicks is caught by looking, a turn
        // after the window comes forward, when its title bar is laid out.
        // Before macOS 26 a hit test there names the title bar although the
        // header gets its clicks, so looking would remove a working toolbar.
        guard version.majorVersion >= 26 else { return }
        NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main
        ) { [weak window] _ in
            Task { @MainActor in
                if let window { removeIfItKeepsClicks(from: window) }
            }
        }
    }

    /// Full screen hides the toolbar and moves the title bar to a window of
    /// its own, so there is nothing to check there.
    static func removeIfItKeepsClicks(from window: NSWindow) {
        guard window.toolbar != nil, !window.styleMask.contains(.fullScreen), keepsClicks(in: window) else { return }
        window.toolbar = nil
    }

    static func keepsClicks(in window: NSWindow) -> Bool {
        guard let content = window.contentView, let frameView = content.superview else { return false }
        let bounds = content.bounds
        // Past the traffic lights: the middle of the header and its right end,
        // where the search field, the title, the tabs and the buttons are.
        return [bounds.midX, bounds.maxX - 34].contains { x in
            let y = content.isFlipped ? bounds.minY + controlLine : bounds.maxY - controlLine
            let point = content.convert(NSPoint(x: x, y: y), to: frameView)
            let target = frameView.superview.map { frameView.convert(point, to: $0) } ?? point
            guard let hit = frameView.hitTest(target), hit !== frameView else { return false }
            return !hit.isDescendant(of: content)
        }
    }
}
