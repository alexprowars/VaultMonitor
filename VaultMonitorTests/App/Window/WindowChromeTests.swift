import AppKit
import XCTest
@testable import VaultMonitor

final class WindowChromeTests: XCTestCase {
    @MainActor
    func testConnectionBarStaysInContentAreaInFullScreen() async throws {
        let window = try XCTUnwrap(NSApp.windows.first { $0.title == "VaultMonitor" })
        window.makeKeyAndOrderFront(nil)
        let root = try XCTUnwrap(window.contentView?.superview)
        let anchor = try XCTUnwrap(findToolbar(in: root))

        for event in [NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification] {
            let transition = XCTNSNotificationExpectation(name: event, object: window)
            window.toggleFullScreen(nil)
            let result = await XCTWaiter.fulfillment(of: [transition], timeout: 5)
            XCTAssertEqual(result, .completed)
            root.layoutSubtreeIfNeeded()
            let header = anchor.convert(anchor.bounds, to: nil)
            if event == NSWindow.didEnterFullScreenNotification {
                // AppKit can cover the header with a separate toolbar window even when hit testing succeeds.
                XCTAssertTrue(window.contentLayoutRect.contains(header))
            }
            let point = NSPoint(x: header.minX + 330, y: header.midY)
            XCTAssertTrue(root.hitTest(point) === window.contentView)
        }
    }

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
            if size.width == 1280 {
                let area = root.convert(NSRect(x: 0, y: header.minY, width: 230, height: header.height), from: nil)
                if let bitmap = root.bitmapImageRepForCachingDisplay(in: area) {
                    root.cacheDisplay(in: area, to: bitmap)
                    if let data = bitmap.representation(using: .png, properties: [:]) {
                        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
                        attachment.name = "WindowControls"
                        attachment.lifetime = .keepAlways
                        add(attachment)
                    }
                }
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
