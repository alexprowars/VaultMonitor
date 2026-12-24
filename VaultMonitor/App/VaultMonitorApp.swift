import SwiftUI
import SwiftData

enum TestHost {
    static let running = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil ||
        NSClassFromString("XCTestCase") != nil
    static let background = running && ProcessInfo.processInfo.environment["VAULTMONITOR_WINDOW_TESTS"] != "1"
}

@main
struct VaultMonitorApp: App {
    @NSApplicationDelegateAdaptor(VaultMonitorDelegate.self) private var app
    private var model: Workspace { app.model }
    @AppStorage(Preferences.menuKey) private var keepInMenuBar = false

    init() {
        if TestHost.background { NSApplication.shared.setActivationPolicy(.accessory) }
    }

    var body: some Scene {
        // Commands are part of the scene and don't inherit the content's locale.
        let _ = Localization.shared.selection
        let metricsVisible = keepInMenuBar && model.session != nil && !model.access.locked
        Window("VaultMonitor", id: "main") {
            AccessView()
                .environment(model)
                .modifier(AppTheme())
                .background(MainWindowLink(app: app, keepInMenuBar: keepInMenuBar))
                // In full screen, the toolbar that aligns the window buttons would cover ConnectionBar.
                .windowToolbarFullScreenVisibility(.onHover)
                .frame(minWidth: LayoutMetrics.minimumWindowSize.width, minHeight: LayoutMetrics.minimumWindowSize.height)
                .onAppear { model.windowDidOpen() }
                .onReceive(NotificationCenter.default.publisher(for: NSLocale.currentLocaleDidChangeNotification)) { _ in
                    if Localization.shared.selection.language == .system { Localization.shared.select(.system) }
                }
        }
        .modelContainer(for: [SavedServer.self, SSHKey.self])
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1280, height: 790)
        .defaultLaunchBehavior(TestHost.background ? .suppressed : .automatic)
        .restorationBehavior(TestHost.background ? .disabled : .automatic)
        .commands {
            #if VAULTMONITOR_UPDATES
            CommandGroup(after: .appInfo) {
                CheckForUpdatesButton().disabled(model.access.locked)
            }
            #endif
            CommandGroup(replacing: .newItem) {
                if !model.access.locked {
                    Button(tr("Add Server…")) {
                        if model.windowClosed { app.showWindow() }
                        model.editor = Server()
                    }.keyboardShortcut("n")
                }
            }
            CommandGroup(replacing: .appSettings) {
                Button(tr("Settings…")) {
                    if model.windowClosed { app.showWindow() }
                    model.showSettings = true
                }.keyboardShortcut(",").disabled(model.access.locked)
            }
            CommandMenu(tr("Server")) {
                if !model.windowClosed, !model.access.locked {
                    Button(tr("Command Palette…")) { model.palette = true }.keyboardShortcut("k")
                    Button(tr("Lock")) { model.lock() }.keyboardShortcut("l", modifiers: [.command, .shift])
                        .disabled(!model.access.enabled)
                    Button(tr("New SSH Tab")) { model.newTab() }.keyboardShortcut("t").disabled(model.session?.profile.readOnly != false)
                    Button(model.inspectorVisible ? tr("Hide Inspector") : tr("Show Inspector")) {
                        model.inspectorVisible.toggle()
                    }.keyboardShortcut("i").disabled(model.session == nil || model.page == .terminal)
                    Button(tr("Refresh")) { model.refreshID = UUID() }.keyboardShortcut("r")
                    Button(model.terminalDocked ? tr("Hide Terminal Panel") : tr("Show Terminal Panel")) {
                        model.setTerminalDocked(!model.terminalDocked)
                    }
                    .keyboardShortcut("j").disabled(model.session?.profile.readOnly != false)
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

        MenuBarExtra(isInserted: TestHost.background ? .constant(false) : $keepInMenuBar) {
            Button(tr("Open VaultMonitor")) { app.showWindow() }
            Divider()
            Button(tr("Quit VaultMonitor")) { NSApp.terminate(nil) }.keyboardShortcut("q")
        } label: {
            if metricsVisible {
                MenuMetricsLabel(model: model)
            } else {
                Image(systemName: "server.rack").accessibilityLabel("VaultMonitor")
            }
        }
    }
}
