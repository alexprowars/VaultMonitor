import AppKit
import XCTest
@testable import VaultMonitor

func requireWindowTests() throws {
    try XCTSkipIf(TestHost.background, "This test opens native windows or menus. Run make test-ui to include it.")
}

@MainActor
func descendants<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
    view.subviews.flatMap { child in
        if let match = child as? T { return [match] }
        return descendants(type, in: child)
    }
}

/// Even an initially hidden window can be ordered on screen by a SwiftUI alert.
/// Some controls also require a live window number for layout or event delivery.
@MainActor
final class TestWindow: NSPanel {
    init(size: CGSize) {
        let left = NSScreen.screens.map(\.frame.minX).min() ?? 0
        let rect = NSRect(origin: NSPoint(x: left - size.width - 1, y: 0), size: size)
        super.init(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        alphaValue = 0
        ignoresMouseEvents = true
        hasShadow = false
        animationBehavior = .none
        hidesOnDeactivate = false
        isRestorable = false
        isExcludedFromWindowsMenu = true
    }

    func detach() {
        if isVisible { orderOut(nil) }
        contentView = nil
    }
}
