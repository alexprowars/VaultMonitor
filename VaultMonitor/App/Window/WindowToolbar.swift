import SwiftUI

/// Let AppKit center the native window controls on the connection bar.
struct WindowToolbar: NSViewRepresentable {
    final class Anchor: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, window.styleMask.contains(.titled), window.toolbar == nil else { return }
            window.toolbarStyle = .unified
            window.titlebarSeparatorStyle = .none
            let toolbar = NSToolbar(identifier: "VaultMonitor.ConnectionBar")
            toolbar.displayMode = .iconOnly
            window.toolbar = toolbar
        }
    }

    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ nsView: Anchor, context: Context) {}
}
