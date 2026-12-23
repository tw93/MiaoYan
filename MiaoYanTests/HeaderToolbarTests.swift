import AppKit
import XCTest

@testable import MiaoYan

final class HeaderToolbarTests: XCTestCase {
    @MainActor
    private func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 960, height: 600),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        return window
    }

    /// macOS 26.0 paints the title bar over the notes and its toolbar keeps
    /// the header's clicks, so the window opens without one there.
    @MainActor
    func testMacOS260GoesWithoutTheHeaderToolbar() {
        for (major, minor, patch, expected) in [(26, 0, 0, false), (26, 0, 1, false), (26, 1, 0, true), (15, 0, 0, true), (27, 0, 0, true)] {
            let window = makeWindow()
            HeaderToolbar.install(
                on: window, identifier: "HeaderToolbarTest",
                version: OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: patch))
            XCTAssertEqual(window.toolbar != nil, expected, "macOS \(major).\(minor).\(patch)")
        }
    }

    @MainActor
    func testAToolbarThatKeepsTheHeadersClicksIsRemoved() throws {
        let window = makeWindow()
        HeaderToolbar.install(
            on: window, identifier: "HeaderToolbarTest",
            version: OperatingSystemVersion(majorVersion: 26, minorVersion: 1, patchVersion: 0))
        let content = try XCTUnwrap(window.contentView)
        let frameView = try XCTUnwrap(content.superview)

        HeaderToolbar.removeIfItKeepsClicks(from: window)
        XCTAssertNotNil(window.toolbar, "clicks reach the header, so the toolbar stays")

        // What the system's own view does on the versions that keep clicks.
        let cover = NSView(frame: NSRect(x: 0, y: frameView.bounds.height - 52, width: frameView.bounds.width, height: 52))
        frameView.addSubview(cover)
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
        let removed = expectation(description: "the check runs after the window comes forward")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { removed.fulfill() }
        wait(for: [removed], timeout: 2)
        XCTAssertNil(window.toolbar)
    }

    /// The same check against AppKit's own title bar, which keeps the clicks
    /// once it is not transparent; measured on macOS 26.7 and 27.3.
    @MainActor
    func testAnOpaqueSystemTitleBarIsSeenKeepingClicks() throws {
        guard #available(macOS 26.1, *) else { throw XCTSkip("measured on macOS 26 and later") }
        let window = makeWindow()
        HeaderToolbar.install(on: window, identifier: "HeaderToolbarTest")
        window.layoutIfNeeded()
        XCTAssertFalse(HeaderToolbar.keepsClicks(in: window))
        window.titlebarAppearsTransparent = false
        window.layoutIfNeeded()
        XCTAssertTrue(HeaderToolbar.keepsClicks(in: window))
    }

    /// The settings window's header is real content under the same toolbar.
    @MainActor
    func testTheSettingsTabsAreReachable() throws {
        let window = try XCTUnwrap(PrefsWindowController().window)
        window.layoutIfNeeded()
        XCTAssertFalse(HeaderToolbar.keepsClicks(in: window))
    }
}
