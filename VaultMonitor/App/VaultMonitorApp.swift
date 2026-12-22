import SwiftUI
import SwiftData

@main
struct VaultMonitorApp: App {
    @State private var model = Workspace()
    @AppStorage(Preferences.menuKey) private var showMenuMetrics = true

    var body: some Scene {
        // Commands are part of the scene and don't inherit the content's locale.
        let _ = Localization.shared.selection
        let metricsVisible = showMenuMetrics && model.session != nil && !model.access.locked
        Window("VaultMonitor", id: "main") {
            AccessView()
                .environment(model)
                .modifier(AppTheme())
                // In full screen, the toolbar that aligns the window buttons would cover ConnectionBar.
                .windowToolbarFullScreenVisibility(.onHover)
                .frame(minWidth: LayoutMetrics.minimumWindowSize.width, minHeight: LayoutMetrics.minimumWindowSize.height)
                .onDisappear { model.shutdown() }
                .onReceive(NotificationCenter.default.publisher(for: NSLocale.currentLocaleDidChangeNotification)) { _ in
                    if Localization.shared.selection.language == .system { Localization.shared.select(.system) }
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    model.shutdown()
                }
        }
        .modelContainer(for: [SavedServer.self, SSHKey.self])
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1280, height: 790)
        .commands {
            #if VAULTMONITOR_UPDATES
            CommandGroup(after: .appInfo) {
                CheckForUpdatesButton().disabled(model.access.locked)
            }
            #endif
            CommandGroup(replacing: .newItem) {
                if !model.access.locked {
                    Button(tr("Add Server…")) { model.editor = Server() }.keyboardShortcut("n")
                }
            }
            CommandGroup(replacing: .appSettings) {
                Button(tr("Settings…")) { model.showSettings = true }.keyboardShortcut(",").disabled(model.access.locked)
            }
            CommandMenu(tr("Server")) {
                if !model.access.locked {
                    Button(tr("Command Palette…")) { model.palette = true }.keyboardShortcut("k")
                    Button(tr("Lock")) { model.lock() }.keyboardShortcut("l", modifiers: [.command, .shift])
                        .disabled(!model.access.enabled)
                    Button(tr("New SSH Tab")) { model.newTab() }.keyboardShortcut("t").disabled(model.session == nil)
                    Button(model.inspectorVisible ? tr("Hide Inspector") : tr("Show Inspector")) {
                        model.inspectorVisible.toggle()
                    }.keyboardShortcut("i").disabled(model.session == nil || model.page == .terminal)
                    Button(tr("Refresh")) { model.refreshID = UUID() }.keyboardShortcut("r")
                    Button(model.terminalDocked ? tr("Hide Terminal Panel") : tr("Show Terminal Panel")) {
                        model.setTerminalDocked(!model.terminalDocked)
                    }
                    .keyboardShortcut("j").disabled(model.session == nil)
                    Button(tr("Disconnect")) { model.requestDisconnect() }.disabled(model.session == nil)
                    Divider()
                    ForEach(Array(Page.allCases.prefix(9).enumerated()), id: \.offset) { index, page in
                        Button(page.title) { model.page = page }
                            .keyboardShortcut(KeyEquivalent(Character(String(index + 1))))
                    }
                    ForEach(Page.allCases.dropFirst(9)) { page in Button(page.title) { model.page = page } }
                }
            }
        }

        MenuBarExtra(isInserted: Binding(
            get: { metricsVisible },
            set: { if !$0 && model.session != nil && !model.access.locked { showMenuMetrics = false } }
        )) {
            if let server = model.session?.server, !model.access.locked {
                Text(server.name)
                Label(Format.percent(model.history.latest?.cpu), systemImage: "cpu")
                Label(model.history.latest.map { Format.capacity($0.memoryUsed, $0.memoryTotal) } ?? "—", systemImage: "memorychip")
                Divider()
                Button(tr("Open VaultMonitor")) {
                    NSApp.activate()
                    NSApp.windows.first { $0.title == "VaultMonitor" }?.makeKeyAndOrderFront(nil)
                }
                Button(tr("Refresh")) { model.refreshID = UUID() }
            }
        } label: {
            let title = MenuMetrics.title(model.history.latest, locked: model.access.locked)
            if metricsVisible, let image = MenuMetrics.icon(model.history.latest) {
                Image(nsImage: image).accessibilityLabel(Text(verbatim: title))
            } else {
                Text(verbatim: title)
            }
        }
    }
}
