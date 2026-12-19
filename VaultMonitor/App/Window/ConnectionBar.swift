import SwiftUI
import SwiftData

struct ConnectionBar: View {
    @Environment(Workspace.self) private var model
    @Environment(\.controlActiveState) private var active
    @Query(sort: \SavedServer.name) private var servers: [SavedServer]
    @Query private var keys: [SSHKey]
    @AppStorage("appearance") private var theme: Appearance = .system

    var body: some View {
        controls
            .padding(.leading, 96).padding(.trailing, Spacing.panel).frame(height: 52)
            .background(Palette.toolbar)
            .background(WindowToolbar())
            .opacity(active == .inactive ? 0.9 : 1)
    }

    private var controls: some View {
        HStack(spacing: Spacing.control) {
            HStack(spacing: 9) {
                BrandMark().frame(width: 27, height: 27)
                Text("VaultMonitor").font(.system(size: 15, weight: .bold)).tracking(-0.25)
            }
            .fixedSize().padding(.trailing, 9)
            serverMenu
            HStack(spacing: 7) {
                if model.connector.connecting != nil {
                    ProgressView().controlSize(.small)
                    Text(tr("Connecting…"))
                } else {
                    StatusDot(color: model.session != nil ? Palette.green : Palette.muted.opacity(0.65))
                    Text(model.session == nil ? tr("Disconnected") : tr("Connected"))
                }
            }.font(.panelText).fixedSize().padding(.leading, Spacing.compact)
            Spacer(minLength: 0)
            if model.changing { ProgressView().controlSize(.small).help(tr("Operation in progress…")) }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Spacing.small) { inspectorToggle(compact: false); terminalToggle; sshMenu }.fixedSize()
                HStack(spacing: Spacing.small) { inspectorToggle(compact: true); terminalToggle }.fixedSize()
            }
            if model.connector.connecting != nil {
                Button(tr("Cancel")) { model.shutdown() }.buttonStyle(BarButtonStyle())
            } else if model.session != nil {
                Button(tr("Disconnect")) { model.requestDisconnect() }.buttonStyle(BarButtonStyle())
            } else if !servers.isEmpty {
                Button(tr("Servers")) { model.page = .servers }.buttonStyle(BarButtonStyle())
            }
            Button {
                model.refreshID = UUID()
            } label: {
                Image(systemName: "arrow.clockwise").font(.system(size: 16, weight: .medium))
            }.buttonStyle(BarButtonStyle()).help(tr("Refresh (⌘R)")).accessibilityLabel(tr("Refresh"))
            Menu {
                Button(tr("Command Palette…"), systemImage: "command") { model.palette = true }
                if model.session != nil {
                    ServerUtilitiesMenu()
                    Divider()
                }
                Button(tr("Add Server…"), systemImage: "plus") { model.editor = Server() }
                Button(tr("SSH Keys…"), systemImage: "key") { model.showKeys = true }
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
            } label: {
                Image(systemName: "ellipsis").font(.dialogTitle)
                    .frame(width: 41, height: 30).barControl()
            }
            .barMenu().accessibilityLabel(tr("More"))
        }
    }

    private func inspectorToggle(compact: Bool) -> some View {
        let open = model.inspectorVisible && model.page != .terminal
        return Button { model.inspectorVisible.toggle() } label: {
            HStack(spacing: 7) {
                Image(systemName: "info.circle").font(.smallSymbol)
                if !compact { Text(tr("Inspector")).font(.controlLabel) }
            }
            .padding(.horizontal, 11).frame(height: 30)
            .foregroundStyle(open ? Palette.blue : Palette.text).barControl(selected: open)
        }
        .buttonStyle(.plain).disabled(model.session == nil || model.page == .terminal)
        .opacity(model.session == nil || model.page == .terminal ? 0.48 : 1)
        .help(tr("Inspector (⌘I)")).accessibilityLabel(tr("Inspector"))
    }

    private var terminalToggle: some View {
        let docked = model.terminalDocked
        return Toggle(isOn: Binding(get: { model.terminalDocked }, set: model.setTerminalDocked)) {
            HStack(spacing: 7) {
                Image(systemName: "terminal").font(.smallSymbol)
                Text(tr("Terminal")).font(.controlLabel)
            }
            .fixedSize().padding(.horizontal, 11).frame(height: 30)
            .foregroundStyle(docked ? Palette.blue : Palette.text)
            .barControl(selected: docked)
            .contentShape(Rectangle())
        }
        .toggleStyle(.button).buttonStyle(.plain)
        .disabled(model.session == nil)
        .opacity(model.session == nil ? 0.48 : 1)
        .help(model.session == nil ? tr("Connect to a server first") :
              docked ? tr("Hide terminal panel (⌘J)") : tr("Show the terminal at the bottom of every section (⌘J)"))
        .accessibilityLabel(tr("Terminal panel"))
    }

    private var serverMenu: some View {
        Menu {
            ForEach(servers) { record in serverChoice(record.value) }
            if !servers.isEmpty { Divider() }
            Button(tr("Add Server…"), systemImage: "plus") { model.editor = Server() }
            Button(tr("Manage Servers"), systemImage: "server.rack") { model.page = .servers }
        } label: {
            HStack(spacing: Spacing.control) {
                Image(systemName: "server.rack").font(.panelSymbol).foregroundStyle(Palette.symbol)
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
                Spacer(minLength: 4)
                Chevron()
            }
            .padding(.horizontal, 11).frame(minWidth: 158, idealWidth: 240, maxWidth: 250).frame(height: 31)
            .barControl()
        }.barMenu().frame(maxWidth: 250).disabled(model.connector.connecting != nil).help(tr("Select a server and connect"))
    }

    private func serverChoice(_ server: Server) -> some View {
        Button {
            model.request(server, encrypted: keys.first { $0.id == server.keyID }?.encrypted == true)
        } label: {
            Label(server.name, systemImage: model.session?.server.id == server.id ? "checkmark" : "server.rack")
        }
    }

    private var sshMenu: some View {
        Menu {
            Button(tr("Open Terminal"), systemImage: "terminal") { model.page = .terminal }.disabled(model.session == nil)
            Divider()
            Button(tr("SSH Keys…"), systemImage: "key") { model.showKeys = true }
            Button(tr("Import Key…"), systemImage: "square.and.arrow.down") { model.showImport = true }
        } label: {
            HStack(spacing: Spacing.control) {
                Image(systemName: "key").font(.smallSymbol)
                Text("SSH").font(.controlLabel)
                Chevron()
            }.padding(.horizontal, Spacing.row).frame(height: 30).barControl()
        }.barMenu().fixedSize()
    }

    private struct Chevron: View {
        var body: some View {
            Image(systemName: "chevron.down").font(.detailLabel)
        }
    }
}
