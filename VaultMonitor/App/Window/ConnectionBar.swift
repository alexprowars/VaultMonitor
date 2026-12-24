import SwiftUI
import SwiftData

struct ConnectionBar: View {
    @Environment(Workspace.self) private var model
    @Environment(\.controlActiveState) private var active
    @Environment(\.pixelLength) private var pixel
    @Query(sort: \SavedServer.name) private var servers: [SavedServer]
    @Query private var keys: [SSHKey]
    @AppStorage("appearance") private var theme: Appearance = .system

    @Binding var sidebarCollapsed: Bool
    let sidebarWidth: CGFloat

    var body: some View {
        GlassEffectContainer(spacing: 4) {
            HStack(spacing: 0) {
                sidebarToggle
                    .padding(.trailing, Spacing.control)
                    // Leave room for the native window controls above the icon column.
                    .frame(width: sidebarCollapsed ? 138 : sidebarWidth, height: LayoutMetrics.toolbarHeight, alignment: .trailing)
                    .background(sidebarCollapsed ? Palette.canvas : Palette.sidebar)
                if !sidebarCollapsed { Divider().frame(width: pixel) }
                ViewThatFits(in: .horizontal) {
                    controls(compact: false)
                    controls(compact: true)
                }
                .padding(.leading, Spacing.workspace)
                .padding(.trailing, Spacing.panel)
            }
        }
        .frame(height: LayoutMetrics.toolbarHeight)
        .background(Palette.canvas)
        .background(WindowToolbar())
        .opacity(active == .inactive ? 0.9 : 1)
    }

    private var sidebarToggle: some View {
        let title = sidebarCollapsed ? tr("Expand Sidebar") : tr("Collapse Sidebar")
        return Button { sidebarCollapsed.toggle() } label: {
            Image(systemName: "sidebar.left").font(.panelSymbol).fixedSize()
                .frame(width: LayoutMetrics.toolbarControlHeight, height: LayoutMetrics.toolbarControlHeight)
        }
        .buttonStyle(.plain).toolbarSurface(interactive: true)
        .keyboardShortcut("s", modifiers: [.control, .command])
        .accessibilityLabel(title).help(title + " (⌃⌘S)")
    }

    private func controls(compact: Bool) -> some View {
        HStack(spacing: Spacing.control) {
            Text(model.page.title)
                .font(.sectionTitle).tracking(-0.2)
                .lineLimit(1).layoutPriority(1).accessibilityAddTraits(.isHeader)
            Spacer(minLength: Spacing.tight)
            serverMenu(compact: compact)
            status
            if model.changing { ProgressView().controlSize(.small).help(tr("Operation in progress…")) }
            HStack(spacing: 0) {
                inspectorToggle(compact: compact)
                terminalToggle(compact: compact).disabled(model.session?.profile.readOnly == true)
            }
            .fixedSize().padding(LayoutMetrics.toolbarInset).toolbarSurface()
            connectionAction
            HStack(spacing: 0) {
                Button {
                    model.refreshID = UUID()
                } label: {
                    Image(systemName: "arrow.clockwise").font(.panelSymbol).fixedSize()
                        .frame(width: LayoutMetrics.toolbarControlHeight, height: LayoutMetrics.toolbarItemHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).help(tr("Refresh (⌘R)")).accessibilityLabel(tr("Refresh"))
                moreMenu
            }.fixedSize().padding(LayoutMetrics.toolbarInset).toolbarSurface()
        }
    }

    private var status: some View {
        HStack(spacing: Spacing.small) {
            if model.connector.connecting != nil {
                ProgressView().controlSize(.small)
                Text(tr("Connecting…"))
            } else if model.session?.profile.readOnly == true {
                Label(tr("Read only"), systemImage: "lock.fill").foregroundStyle(Palette.amber)
            } else {
                StatusDot(color: model.session != nil ? Palette.green : Palette.muted)
                Text(model.session == nil ? tr("Disconnected") : tr("Connected"))
            }
        }.font(.panelText).fixedSize()
    }

    @ViewBuilder private var connectionAction: some View {
        if model.connector.connecting != nil {
            connectionButton(tr("Cancel")) { model.shutdown() }
        } else if model.session != nil {
            connectionButton(tr("Disconnect")) { model.requestDisconnect() }
        } else if !servers.isEmpty && model.page != .servers {
            connectionButton(tr("Servers")) { model.page = .servers }
        }
    }

    private func connectionButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.itemLabel).fixedSize().padding(.horizontal, Spacing.section)
                .frame(height: LayoutMetrics.toolbarControlHeight)
        }
        .buttonStyle(.plain).toolbarSurface(interactive: true)
    }

    private var moreMenu: some View {
        MoreMenu(toolbar: true) {
            Button(tr("Command Palette…"), systemImage: "command") { model.palette = true }
            if model.session != nil {
                Button(tr("Open Terminal"), systemImage: "terminal") { model.page = .terminal }
                ServerUtilitiesMenu()
                Divider()
            }
            Button(tr("Add Server…"), systemImage: "plus") { model.editor = Server() }
            Divider()
            Picker(tr("Appearance"), selection: $theme) {
                ForEach(Appearance.allCases) { mode in
                    Label(mode.title, systemImage: mode.icon).tag(mode)
                }
            }.pickerStyle(.inline)
            Divider()
            if model.access.enabled {
                Button(tr("Lock"), systemImage: "lock") { model.lock() }
            }
            Button(tr("Settings…"), systemImage: "gearshape") { model.showSettings = true }
        }
    }

    private func inspectorToggle(compact: Bool) -> some View {
        let open = model.inspectorVisible && model.page != .terminal
        return Button { model.inspectorVisible.toggle() } label: {
            toolLabel("sidebar.right", tr("Inspector"), compact: compact, selected: open)
        }
        .buttonStyle(.plain).disabled(model.session == nil || model.page == .terminal)
        .accessibilityAddTraits(open ? .isSelected : [])
        .help(tr("Inspector (⌘I)")).accessibilityLabel(tr("Inspector"))
    }

    private func terminalToggle(compact: Bool) -> some View {
        let docked = model.terminalDocked
        return Toggle(isOn: Binding(get: { model.terminalDocked }, set: model.setTerminalDocked)) {
            toolLabel("terminal", tr("Terminal"), compact: compact, selected: docked)
        }
        .toggleStyle(.button).buttonStyle(.plain)
        .disabled(model.session == nil)
        .help(model.session == nil ? tr("Connect to a server first") :
              docked ? tr("Hide terminal panel (⌘J)") : tr("Show the terminal at the bottom of every section (⌘J)"))
        .accessibilityLabel(tr("Terminal panel"))
    }

    private func toolLabel(_ icon: String, _ title: String, compact: Bool, selected: Bool) -> some View {
        HStack(spacing: Spacing.compact) {
            Image(systemName: icon).font(.panelSymbol).fixedSize()
            if !compact { Text(title).font(.itemLabel).fixedSize() }
        }
        .padding(.horizontal, compact ? Spacing.control : Spacing.row)
        .frame(height: LayoutMetrics.toolbarItemHeight)
        .foregroundStyle(selected ? Palette.accent : Palette.text)
        .background(selected ? Palette.selection : .clear, in: Capsule())
        .contentShape(Capsule())
    }

    private func serverMenu(compact: Bool) -> some View {
        Menu {
            ForEach(servers) { record in serverChoice(record.value) }
            if !servers.isEmpty { Divider() }
            Button(tr("Add Server…"), systemImage: "plus") { model.editor = Server() }
            Button(tr("Manage Servers"), systemImage: "server.rack") { model.page = .servers }
        } label: {
            HStack(spacing: Spacing.compact) {
                Image(systemName: "server.rack").font(.panelSymbol).fixedSize()
                Group {
                    if let name = model.connector.connecting?.name ?? model.session?.server.name {
                        Text(name)
                    } else {
                        ViewThatFits(in: .horizontal) {
                            Text(tr("Select a Server")).fixedSize()
                            Text(tr("Server"))
                        }
                    }
                }.lineLimit(1).font(.itemLabel)
                Spacer(minLength: Spacing.tight)
                Image(systemName: "chevron.down").font(.detailLabel).fixedSize()
            }
            .padding(.horizontal, Spacing.panel)
            .frame(minWidth: 120, idealWidth: compact ? 148 : 196, maxWidth: compact ? 164 : 208)
            .frame(height: LayoutMetrics.toolbarControlHeight).contentShape(Capsule())
        }
        .barMenu().toolbarSurface(interactive: true)
        .disabled(model.connector.connecting != nil).help(tr("Select a server and connect"))
    }

    private func serverChoice(_ server: Server) -> some View {
        Button {
            model.request(server, encrypted: keys.first { $0.id == server.keyID }?.encrypted == true)
        } label: {
            Label(server.name, systemImage: model.session?.server.id == server.id ? "checkmark" : "server.rack")
        }
    }
}
