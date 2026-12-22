import AppKit
import XCTest
@testable import VaultMonitor

final class WindowChromeTests: XCTestCase {
    @MainActor
    func testNativeControlsAlignWithConnectionBarAfterResize() throws {
        let window = try XCTUnwrap(NSApp.windows.first { $0.title == "VaultMonitor" })
        let original = window.frame
        defer { window.setFrame(original, display: false) }
        let root = try XCTUnwrap(window.contentView?.superview)
        for size in [LayoutMetrics.minimumWindowSize, NSSize(width: 1280, height: 790)] {
            window.setContentSize(size)
            root.layoutSubtreeIfNeeded()
            let anchor = try XCTUnwrap(findToolbar(in: root))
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
    private func findToolbar(in view: NSView) -> WindowToolbar.Anchor? {
        if let anchor = view as? WindowToolbar.Anchor { return anchor }
        for child in view.subviews {
            if let anchor = findToolbar(in: child) { return anchor }
        }
        return nil
    }
}
