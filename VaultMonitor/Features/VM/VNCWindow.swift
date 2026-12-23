import SwiftUI
import SwiftData
import WebKit
import UniformTypeIdentifiers

struct VNCFileAccess {
    let ssh: VMSSHController
    let container: ModelContainer
}

/// Only this group of window shells survives an automatic SSH recovery.
/// Each viewer disposes of WebKit, clipboard data and the old SSH forward.
@MainActor
final class VNCWindows {
    private var windows: [String: VNCWindow] = [:]

    func show(_ guest: VMGuest, on session: SSHSession, files: VNCFileAccess) {
        guard guest.active, guest.display?.kind == "vnc", session.connected else { return }
        let id = guest.id
        if windows[id] == nil {
            windows[id] = VNCWindow(guest, session: session, files: files) { [weak self] in self?.windows[id] = nil }
        }
        windows[id]?.show(guest, on: session)
    }

    func close() {
        for window in Array(windows.values) { window.close() }
        windows.removeAll()
    }

    func suspend() {
        for window in Array(windows.values) { window.suspend() }
    }

    func resume(on session: SSHSession) {
        for window in Array(windows.values) { window.resume(on: session) }
    }
}

@MainActor
final class VNCWindow: NSObject, NSWindowDelegate {
    private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1024, height: 696),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                  backing: .buffered, defer: true)
    let viewer = VNCViewer()
    private var connectionTask: Task<Void, Never>?
    private let server: Server
    private let onClose: () -> Void

    init(_ machine: VMGuest, session: SSHSession, files: VNCFileAccess, onClose: @escaping () -> Void) {
        server = session.server
        self.onClose = onClose
        super.init()
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.tabbingMode = .disallowed
        window.collectionBehavior = .fullScreenPrimary
        window.title = "\(machine.name) — \(session.server.name) · VNC"
        let content = VNCContent(viewer: viewer, name: machine.name, access: files,
                                 toggleFullScreen: { [weak self] in self?.toggleFullScreen() },
                                 close: { [weak self] in self?.close() })
        let host = NSHostingView(rootView: content.modifier(AppTheme()))
        host.sizingOptions = []
        window.contentView = host
        window.contentMinSize = NSSize(width: 520, height: 360)
        if let frame = window.screen?.visibleFrame {
            window.setContentSize(NSSize(width: min(1120, frame.width * 0.87), height: min(840, frame.height * 0.82)))
        }
        window.center()
    }

    func show(_ guest: VMGuest, on session: SSHSession) {
        window.makeKeyAndOrderFront(nil)
        switch viewer.phase {
        case .idle, .failed: break
        default: return
        }
        connectionTask?.cancel()
        connectionTask = Task { [weak viewer] in
            guard !Task.isCancelled else { return }
            await viewer?.open(guest, on: session)
        }
    }

    func suspend() {
        connectionTask?.cancel()
        connectionTask = nil
        if !viewer.waitForSSH() { close() }
    }

    func resume(on session: SSHSession) {
        guard session.server == server, viewer.automaticReconnect else { close(); return }
        viewer.resume(on: session)
    }

    func windowDidResignKey(_ notification: Notification) { viewer.clearModifiers() }

    func toggleFullScreen() { window.toggleFullScreen(nil) }

    func windowDidEnterFullScreen(_ notification: Notification) { viewer.fullScreen = true }
    func windowDidExitFullScreen(_ notification: Notification) { viewer.fullScreen = false }
    func windowDidChangeBackingProperties(_ notification: Notification) { viewer.refreshDisplay() }

    func close() { window.close() }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard let files = viewer.files, files.pending > 0 else { return true }
        let alert = NSAlert()
        alert.messageText = tr("Cancel SFTP transfers and close VNC?")
        alert.informativeText = tr("Keep the VNC window open until the transfers finish.")
        alert.addButton(withTitle: tr("Keep open"))
        alert.addButton(withTitle: tr("Cancel transfers"))
        alert.beginSheetModal(for: sender) { [weak self] result in
            if result == .alertSecondButtonReturn { self?.close() }
        }
        return false
    }

    func windowWillClose(_ notification: Notification) {
        connectionTask?.cancel()
        connectionTask = nil
        viewer.stop()
        window.contentView = nil
        onClose()
    }
}

private struct VNCContent: View {
    let viewer: VNCViewer
    let name: String
    let access: VNCFileAccess
    let toggleFullScreen: () -> Void
    let close: () -> Void
    @State private var password = ""
    @State private var showingClipboard = false
    @State private var showingOptions = false
    @State private var barVisible = true
    @State private var overBar = false
    @State private var pinned = false
    @State private var capture: Capture?
    @State private var panel: NSSavePanel?
    @State private var notice: String?
    @FocusState private var passwordFocused: Bool
    private enum Capture { case save, copy }

    private var autoHide: Bool {
        viewer.fullScreen && viewer.phase == .connected && barVisible && !overBar && !pinned &&
            !showingClipboard && !showingOptions && viewer.fileSheet == nil && capture == nil
    }

    private var canCapture: Bool {
        viewer.phase == .connected && viewer.metrics?.hasFrame == true && capture == nil
    }

    var body: some View {
        @Bindable var viewer = viewer
        GeometryReader { area in
            VStack(spacing: 0) {
                if !viewer.fullScreen {
                    toolbar(width: area.size.width)
                    Divider()
                }
                ZStack {
                    if let web = viewer.webView {
                        VNCDisplay(web: web).id(ObjectIdentifier(web))
                            .allowsHitTesting(viewer.phase == .connected)
                            .accessibilityLabel(tr("Graphical console"))
                    }
                    if viewer.phase != .connected {
                        Palette.canvas
                        VStack(spacing: Spacing.row) {
                            overlay
                        }.frame(width: 380).padding(Spacing.sheet)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .bottomLeading) {
                    if viewer.display.showStats, let metrics = viewer.metrics {
                        Text(metrics.summary).font(.codeDetail).lineLimit(1).minimumScaleFactor(0.7)
                            .foregroundStyle(.white).padding(.horizontal, 10).padding(.vertical, 6)
                            .background(.black.opacity(0.76), in: RoundedRectangle(cornerRadius: 8))
                            .padding(Spacing.control).allowsHitTesting(false)
                    }
                }
                if viewer.phase == .connected && viewer.keyboardVisible {
                    Divider()
                    VNCKeyboardPanel(viewer: viewer)
                        .frame(height: min(292, area.size.width * 0.32, area.size.height * 0.44))
                        .disabled(viewer.clipboard.typing)
                }
            }
            .overlay(alignment: .top) {
                if viewer.fullScreen && (barVisible || viewer.phase != .connected) {
                    toolbar(width: area.size.width)
                        .background(.regularMaterial)
                        .onHover { overBar = $0 }
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .onContinuousHover { location in
                guard viewer.fullScreen, case .active(let point) = location, point.y < 8, !barVisible else { return }
                withAnimation(.easeOut(duration: 0.15)) { barVisible = true }
            }
            .overlay(alignment: .bottom) {
                if let notice {
                    Text(notice).font(.controlLabel).padding(Spacing.row)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                        .padding(Spacing.panel).allowsHitTesting(false)
                }
            }
        }.background(Palette.canvas).foregroundStyle(Palette.text)
        .sheet(item: $viewer.fileSheet, onDismiss: viewer.fileSheetDismissed) { files in
            VNCFilesSheet(files: files).modelContainer(access.container)
                // AppKit otherwise keeps the initial SSH form's dimensions when
                // the same sheet switches to the two panes or shows the queue.
                .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                    guard viewer.fileSheet === files, let sheet = viewer.webView?.window?.attachedSheet,
                          size.width > 0, size.height > 0, sheet.contentView?.bounds.size != size else { return }
                    sheet.setContentSize(size)
                }
        }
        .onChange(of: viewer.phase) {
            if viewer.phase != .password { password = "" }
            if viewer.phase != .connected {
                showingClipboard = false
                showingOptions = false
                panel?.cancel(nil)
                capture = nil
                notice = nil
            }
        }
        .onDisappear { panel?.cancel(nil) }
        .onChange(of: viewer.fullScreen) {
            overBar = false
            barVisible = true
            showingClipboard = false
            showingOptions = false
        }
        .task(id: autoHide) {
            guard autoHide else { return }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            withAnimation(.easeIn(duration: 0.15)) { barVisible = false }
        }
        .task(id: notice) {
            guard notice != nil else { return }
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            notice = nil
        }
        .task(id: capture) { if let capture { await screenshot(capture) } }
        .task(id: viewer.clipboard.automatic) {
            while viewer.clipboard.automatic && !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
                viewer.sendClipboard(ifChanged: true)
            }
        }
    }

    private func toolbar(width: CGFloat) -> some View {
        let compact = width < 970
        let narrow = width < 730
        return HStack(spacing: compact ? Spacing.small : Spacing.control) {
            Menu {
                Toggle(tr("Automatically reconnect VNC"), isOn: Binding(
                    get: { viewer.automaticReconnect }, set: { viewer.automaticReconnect = $0 }
                ))
                if viewer.fullScreen {
                    Toggle(tr("Keep toolbar visible"), isOn: $pinned)
                }
                Divider()
                Button(tr("Save screenshot…")) { capture = .save }.disabled(!canCapture)
                Button(tr("Copy screenshot")) { capture = .copy }.disabled(!canCapture)
            } label: {
                Label("VNC · SSH", systemImage: "lock.fill")
            }.fixedSize().menuStyle(.borderlessButton).disabled(viewer.phase == .waitingSSH)
                .help(tr("VNC connection settings"))
            if width >= 1130, let metrics = viewer.metrics {
                Text(metrics.resolution + "   ·   \(metrics.fps) FPS").font(.detailText)
                    .monospacedDigit().foregroundStyle(Palette.muted).lineLimit(1)
            }
            Spacer(minLength: 0)
            Group {
                Button {
                    viewer.keyboardVisible.toggle()
                } label: {
                    Label(tr("Keyboard"), systemImage: viewer.keyboardVisible ? "keyboard.chevron.compact.down" : "keyboard")
                }.buttonStyle(ActionStyle(primary: viewer.keyboardVisible))
                    .accessibilityIdentifier("vnc.keyboard").help(tr("On-screen keyboard"))
                Button {
                    viewer.clipboard.notice = nil
                    showingClipboard.toggle()
                } label: {
                    Label(tr("Clipboard"), systemImage: viewer.clipboard.automatic ? "arrow.triangle.2.circlepath" : "clipboard")
                }.buttonStyle(ActionStyle()).help(tr("Clipboard"))
                    .popover(isPresented: $showingClipboard) { clipboardPanel }
                Button {
                    viewer.openFiles(using: access.ssh)
                } label: {
                    Label("SFTP", systemImage: viewer.files?.failed == true ? "exclamationmark.triangle" :
                            (viewer.files?.pending ?? 0) > 0 ? "arrow.up.arrow.down.circle.fill" : "folder")
                }.buttonStyle(ActionStyle(primary: (viewer.files?.pending ?? 0) > 0))
                    .accessibilityIdentifier("vnc.sftp").help(tr("Transfer files via SFTP"))
                if narrow {
                    Menu {
                        Button("Esc") { viewer.send(.escape) }
                        Button("F12") { viewer.send(.f12) }
                        Button("Ctrl + Alt + Del") { viewer.send(.ctrlAltDel) }
                    } label: { Image(systemName: "command") }.help(tr("Send keys"))
                } else {
                    Button("Esc") { viewer.send(.escape) }.buttonStyle(ActionStyle())
                    Button("F12") { viewer.send(.f12) }.buttonStyle(ActionStyle())
                    Button("Ctrl + Alt + Del") { viewer.send(.ctrlAltDel) }.buttonStyle(ActionStyle())
                }
            }.fixedSize().disabled(viewer.phase != .connected || viewer.clipboard.typing)
                .labelStyle(VNCToolbarLabel(compact: compact))
            Divider().frame(height: 20)
            IconButton("camera", tr("Save screenshot…")) { capture = .save }
                .disabled(!canCapture).accessibilityIdentifier("vnc.screenshot")
            IconButton("slider.horizontal.3", tr("Display settings")) { showingOptions.toggle() }
                .disabled(viewer.phase != .connected)
                .popover(isPresented: $showingOptions) { VNCDisplayPanel(viewer: viewer) }
                .accessibilityIdentifier("vnc.display")
            IconButton(viewer.fullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                       viewer.fullScreen ? tr("Exit full screen") : tr("Full screen"), action: toggleFullScreen)
                .accessibilityIdentifier("vnc.fullscreen")
        }.padding(Spacing.control)
    }

    private func screenshot(_ action: Capture) async {
        defer { if !Task.isCancelled { capture = nil } }
        guard let web = viewer.webView, let window = web.window else { return }
        do {
            let png = try await viewer.screenshot()
            guard !Task.isCancelled, viewer.webView === web, window.isVisible else { return }
            if action == .copy {
                try viewer.clipboard.copyScreenshot(png)
                notice = tr("Screenshot copied")
            } else {
                let save = NSSavePanel()
                save.allowedContentTypes = [.png]
                save.nameFieldStringValue = VNCScreenshot.name(name)
                save.canCreateDirectories = true
                panel = save
                defer { panel = nil }
                guard await save.beginSheetModal(for: window) == .OK, let url = save.url, !Task.isCancelled,
                      window.isVisible, viewer.webView === web else { return }
                try png.write(to: url, options: .atomic)
                notice = tr("Screenshot saved") + " · " + url.lastPathComponent
            }
        } catch {
            if !Task.isCancelled && viewer.webView === web { notice = error.localizedDescription }
        }
    }

    private var clipboardPanel: some View {
        let clipboard = viewer.clipboard
        return VStack(alignment: .leading, spacing: Spacing.row) {
            Label(tr("Clipboard"), systemImage: "clipboard").font(.groupHeading)
            if clipboard.available {
                Toggle(tr("Sync text while this window is active"),
                       isOn: Binding(get: { clipboard.automatic }, set: clipboard.sync))
                Text(tr("Newly copied text is shared both ways for this session. Requires a guest desktop agent."))
                    .foregroundStyle(Palette.muted)
                HStack {
                    Button(tr("Mac → VM")) { viewer.sendClipboard() }.buttonStyle(ActionStyle())
                    Button(tr("VM → Mac")) { clipboard.copyToMac() }.buttonStyle(ActionStyle())
                        .disabled(!clipboard.canCopy)
                }
            } else {
                Text(tr("Shut down the VM, enable VNC clipboard in VM settings → Display, then start the VM."))
                Text(tr("Requires a guest desktop with the SPICE agent. On Debian or Ubuntu, install spice-vdagent inside the VM."))
                    .foregroundStyle(Palette.muted)
            }
            Divider()
            Text(tr("For installers and terminals, type one line from the Mac clipboard using the US keyboard layout. Enter is not pressed."))
                .foregroundStyle(Palette.muted)
            Button(tr("Type one line")) {
                if viewer.typeLine() { showingClipboard = false }
            }.buttonStyle(ActionStyle())
            if let notice = clipboard.notice { Text(notice).font(.panelText).foregroundStyle(Palette.muted) }
        }.fixedSize(horizontal: false, vertical: true).padding(Spacing.section).frame(width: 350)
    }

    @ViewBuilder private var overlay: some View {
        switch viewer.phase {
        case .idle, .connecting:
            ProgressView()
            Text(tr("Waiting for the VNC display over SSH…")).foregroundStyle(Palette.muted)
        case .waitingSSH:
            ProgressView()
            Text(tr("Waiting for SSH to reconnect…")).font(.dialogTitle)
            Text(tr("VNC will resume when VaultMonitor reconnects to this server."))
                .multilineTextAlignment(.center).foregroundStyle(Palette.muted)
            Button(tr("Close"), action: close).buttonStyle(ActionStyle())
        case .retrying(let number, let seconds, let reason):
            Image(systemName: "arrow.triangle.2.circlepath").font(.featureSymbol).foregroundStyle(Palette.accent)
            Text(tr("Reconnecting VNC") + " · \(number) / \(VNCRetries.delays.count)").font(.dialogTitle)
            Text(reason).foregroundStyle(Palette.muted).multilineTextAlignment(.center).lineLimit(3)
            Text(tr("Next attempt") + " · \(seconds) " + tr("sec")).monospacedDigit()
            HStack(spacing: Spacing.control) {
                Button(tr("Stop"), action: viewer.cancelRetry).buttonStyle(ActionStyle())
                Button(tr("Retry now"), action: viewer.retryNow).buttonStyle(ActionStyle(primary: true))
            }
        case .password:
            Text(tr("VNC password")).font(.dialogTitle)
            Text(tr("Enter the password set for this VM’s VNC display.")).foregroundStyle(Palette.muted)
                .multilineTextAlignment(.center)
            SecureField(tr("VNC password"), text: $password)
                .formField().focused($passwordFocused).onSubmit { authenticate() }
                .onAppear { passwordFocused = true }
            HStack {
                Button(tr("Cancel"), action: close).buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
                Spacer()
                Button(tr("Connect")) { authenticate() }
                    .buttonStyle(ActionStyle(primary: true)).disabled(password.isEmpty).keyboardShortcut(.defaultAction)
            }
        case .failed(let reason):
            Notice(text: reason)
            Button(tr("Reconnect"), action: viewer.retryNow).buttonStyle(ActionStyle(primary: true))
        case .connected:
            EmptyView()
        }
    }

    private func authenticate() {
        viewer.authenticate(password)
        password = ""
    }
}

private struct VNCToolbarLabel: LabelStyle {
    let compact: Bool
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: Spacing.small) {
            configuration.icon
            if !compact { configuration.title }
        }
    }
}

private struct VNCDisplay: NSViewRepresentable {
    let web: WKWebView
    func makeNSView(context: Context) -> WKWebView { web }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}
