import AppKit
import XCTest
@testable import VaultMonitor

final class WindowChromeTests: XCTestCase {
    @MainActor
    func testBackgroundHostKeepsAppAndLayoutWindowsOffScreen() {
        XCTAssertTrue(TestHost.running)
        let panel = TestWindow(size: .init(width: 1280, height: 790))
        defer { panel.detach() }
        panel.orderFront(nil)
        if TestHost.background {
            XCTAssertEqual(NSApp.activationPolicy(), .accessory)
            XCTAssertFalse(NSApp.isActive)
            XCTAssertFalse(NSApp.windows.contains { $0.title == "VaultMonitor" && $0.isVisible })
        }
        XCTAssertEqual(panel.alphaValue, 0)
        XCTAssertTrue(panel.ignoresMouseEvents)
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
        XCTAssertFalse(NSScreen.screens.contains { $0.frame.intersects(panel.frame) })
    }

    @MainActor
    func testMenuBarModeHidesAndRestoresTheSameWindow() async throws {
        try requireWindowTests()
        let window = try XCTUnwrap(NSApp.windows.first { $0.title == "VaultMonitor" })
        let anchor = try XCTUnwrap(find(MainWindowLink.Anchor.self, in: XCTUnwrap(window.contentView)))
        let app = try XCTUnwrap(anchor.link?.app)
        // Override only this test process, without writing the user's preferences.
        let defaults = UserDefaults.standard
        let original = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        func setMenuBar(_ enabled: Bool?) {
            var arguments = original
            if let enabled { arguments[Preferences.menuKey] = enabled }
            defaults.removeVolatileDomain(forName: UserDefaults.argumentDomain)
            defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
        }
        defer { setMenuBar(nil); app.showWindow() }
        setMenuBar(true)
        try await Task.sleep(for: .milliseconds(300))
        guard anchor.link?.keepInMenuBar == true else { return XCTFail("Menu bar mode did not activate") }

        window.performClose(nil)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(app.isWindowHidden)
        XCTAssertTrue(app.model.windowClosed)
        XCTAssertFalse(window.isVisible)
        XCTAssertEqual(NSApp.activationPolicy(), .accessory)
        XCTAssertFalse(app.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false))
        XCTAssertFalse(app.isWindowHidden)
        XCTAssertFalse(app.model.windowClosed)
        XCTAssertTrue(window.isVisible)
        XCTAssertEqual(NSApp.activationPolicy(), .regular)

        // A background XCTest host has no key window. Send the actual ⌘W action to its main window.
        let close = try XCTUnwrap(NSApp.mainMenu?.items.flatMap { $0.submenu?.items ?? [] }.first {
            $0.keyEquivalent == "w" && $0.keyEquivalentModifierMask == .command
        })
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(close.action), to: window, from: close))
        XCTAssertTrue(app.isWindowHidden)
        setMenuBar(false)
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertEqual(anchor.link?.keepInMenuBar, false)
        XCTAssertTrue(window.isVisible)
        XCTAssertEqual(NSApp.activationPolicy(), .regular)
        XCTAssertFalse(app.applicationShouldTerminateAfterLastWindowClosed(NSApp))

        // Without the menu bar item, AppKit closes the window and the Dock reopens the scene.
        window.performClose(nil)
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertFalse(window.isVisible)
        XCTAssertTrue(app.model.windowClosed)
        XCTAssertEqual(NSApp.activationPolicy(), .regular)
        XCTAssertFalse(app.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false))
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertFalse(app.model.windowClosed)
        XCTAssertTrue(NSApp.windows.contains { $0.title == "VaultMonitor" && $0.isVisible })
    }

    @MainActor
    func testNativeControlsAlignWithConnectionBarAfterResize() throws {
        try requireWindowTests()
        let window = try XCTUnwrap(NSApp.windows.first { $0.title == "VaultMonitor" })
        let original = window.frame
        defer { window.setFrame(original, display: false) }
        let root = try XCTUnwrap(window.contentView?.superview)
        for size in [LayoutMetrics.minimumWindowSize, NSSize(width: 1280, height: 790)] {
            window.setContentSize(size)
            root.layoutSubtreeIfNeeded()
            let anchor = try XCTUnwrap(find(WindowToolbar.Anchor.self, in: root))
            let header = anchor.convert(anchor.bounds, to: nil)
            XCTAssertEqual(header.height, LayoutMetrics.toolbarHeight, accuracy: 0.5)
            for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                let button = try XCTUnwrap(window.standardWindowButton(type))
                let frame = button.convert(button.bounds, to: nil)
                XCTAssertEqual(frame.midY, header.midY, accuracy: 0.5)
            }
            // The transparent toolbar must pass clicks through to the SwiftUI connection bar.
            let point = NSPoint(x: header.minX + 330, y: header.midY)
            XCTAssertTrue(root.hitTest(point) === window.contentView)
        }
    }

    @MainActor
    private func find<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
        if let anchor = view as? T { return anchor }
        for child in view.subviews {
            if let anchor = find(type, in: child) { return anchor }
        }
        return nil
    }
}
