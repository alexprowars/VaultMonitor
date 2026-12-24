import SwiftUI

@MainActor
final class VaultMonitorDelegate: NSObject, NSApplicationDelegate {
    let model = Workspace()
    private(set) var isWindowHidden = false
    private weak var window: NSWindow?
    private var closeDelegate: CloseDelegate?
    private var openWindow: OpenWindowAction?

    func attach(_ window: NSWindow, keepInMenuBar: Bool, openWindow: OpenWindowAction) {
        self.openWindow = openWindow
        if self.window !== window {
            self.window = window
            NotificationCenter.default.addObserver(self, selector: #selector(windowWillClose),
                                                   name: NSWindow.willCloseNotification, object: window)
        }
        if keepInMenuBar {
            if let closeDelegate, window.delegate === closeDelegate { return }
            closeDelegate = CloseDelegate(original: window.delegate) { [weak self] in self?.hideWindow() }
            window.delegate = closeDelegate
        } else if let closeDelegate {
            if window.delegate === closeDelegate { window.delegate = closeDelegate.original }
            self.closeDelegate = nil
            // Removing the status item while hidden must bring back the window.
            // Wait for SwiftUI to finish updating the window's view hierarchy.
            if isWindowHidden { Task { self.showWindow() } }
        }
    }

    @objc private func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow, closing === window else { return }
        NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: closing)
        window = nil
        model.windowDidClose()
    }

    private func hideWindow() {
        guard let window, !isWindowHidden else { return }
        isWindowHidden = true
        model.windowDidClose()
        window.orderOut(nil)
        NSApp.setActivationPolicy(.accessory)
    }

    func showWindow() {
        if isWindowHidden {
            NSApp.setActivationPolicy(.regular)
            isWindowHidden = false
        }
        if let window {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
            model.windowDidOpen()
        } else {
            openWindow?(id: "main")
        }
        NSApp.activate()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard model.windowClosed else { return true }
        showWindow()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.shutdown()
    }
}

/// Intercept only user-initiated closes. SwiftUI still handles all other window events.
private final class CloseDelegate: NSObject, NSWindowDelegate {
    weak var original: NSWindowDelegate?
    let hide: @MainActor () -> Void

    init(original: NSWindowDelegate?, hide: @escaping @MainActor () -> Void) {
        self.original = original
        self.hide = hide
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        hide()
        return false
    }

    override func responds(to selector: Selector!) -> Bool {
        super.responds(to: selector) || original?.responds(to: selector) == true
    }

    override func forwardingTarget(for selector: Selector!) -> Any? {
        original
    }
}

struct MainWindowLink: NSViewRepresentable {
    @Environment(\.openWindow) private var openWindow
    let app: VaultMonitorDelegate
    let keepInMenuBar: Bool

    final class Anchor: NSView {
        var link: MainWindowLink?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            attach()
        }
        func attach() {
            if let link, let window {
                link.app.attach(window, keepInMenuBar: link.keepInMenuBar, openWindow: link.openWindow)
            }
        }
    }

    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ view: Anchor, context: Context) {
        view.link = self
        view.attach()
    }
}
