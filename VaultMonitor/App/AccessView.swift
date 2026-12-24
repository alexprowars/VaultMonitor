import SwiftUI
import SwiftData

struct AccessView: View {
    @Environment(\.modelContext) private var context
    @Environment(Workspace.self) private var model
    private let events = NSWorkspace.shared.notificationCenter

    var body: some View {
        ZStack {
            // A menu bar close orders the window out without destroying the scene.
            // Remove all foreground tasks, including page-specific polling and log streams.
            if model.windowClosed {
                Color.clear
            } else if model.access.locked {
                VStack(spacing: Spacing.section) {
                    Image(systemName: "touchid").font(.system(size: 46)).foregroundStyle(Palette.accent)
                    Text(tr("VaultMonitor is locked")).font(.dialogTitle)
                    if let error = model.access.error { Notice(text: error).frame(maxWidth: 380) }
                    Button(tr("Unlock")) { Task { await model.access.authenticate() } }
                        .buttonStyle(ActionStyle(primary: true)).disabled(model.access.busy).keyboardShortcut(.defaultAction)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity).foregroundStyle(Palette.text)
                .background(Palette.canvas).background(WindowToolbar()).ignoresSafeArea()
            } else {
                RootView().onAppear {
                    // A hosted test run must never open the user's saved connection.
                    if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil,
                       NSClassFromString("XCTestCase") == nil {
                        model.connectAtLaunch(in: context)
                    }
                }
            }
        }
        .onReceive(events.publisher(for: NSWorkspace.willSleepNotification)) { _ in model.lock() }
        .onReceive(events.publisher(for: NSWorkspace.screensDidSleepNotification)) { _ in model.lock() }
        .onReceive(events.publisher(for: NSWorkspace.sessionDidResignActiveNotification)) { _ in model.lock() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didHideNotification)) { _ in model.lock() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didMiniaturizeNotification)) { event in
            if (event.object as? NSWindow)?.title == "VaultMonitor" { model.lock() }
        }
    }
}
