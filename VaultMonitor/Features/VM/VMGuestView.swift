import SwiftUI
import SwiftData

extension VMView {
    @ViewBuilder func guestHeader(_ tab: VMGuestTab) -> some View {
        PanelToolbar {
            Button { vm.navigate(to: .machines) } label: {
                Label(tr("Machines"), systemImage: "chevron.left")
            }.buttonStyle(.plain).foregroundStyle(Palette.accent).fixedSize()
            if let data = vm.feed.value, !data.machines.isEmpty {
                CommandDivider()
                Menu {
                    ForEach(data.machines) { item in
                        Button {
                            vm.navigate(to: vm.section, guestID: item.id)
                        } label: {
                            let title = item.name + " · " + item.status
                            if item.id == vm.selected { Label(title, systemImage: "checkmark") }
                            else { Text(title) }
                        }
                    }
                } label: {
                    HStack(spacing: Spacing.small) {
                        Text(vm.current?.name ?? tr("Virtual machine")).font(.dialogTitle).lineLimit(1)
                        Image(systemName: "chevron.down").font(.detailLabel).foregroundStyle(Palette.muted)
                    }.frame(height: LayoutMetrics.buttonHeight).contentShape(Rectangle())
                }.barMenu().fittedPicker(maxWidth: 212).help(vm.current?.name ?? tr("Virtual machine"))
            }
            if let guest = vm.current {
                StateLabel(guest.displayStatus).fixedSize()
            }
        } trailing: {
            if model.changing { ProgressView().controlSize(.small) }
            if let guest = vm.current {
                VMSSHButton(guest: guest, compactLabel: true)
                vncButton(guest, compact: true)
                power(guest, labeled: true)
                guestMenu(guest)
            }
        }
        if vm.current != nil {
            PanelTabs(.primary, selection: Binding(get: { tab }, set: vm.show), values: VMGuestTab.allCases,
                      label: tr("Virtual machine")) { $0.title }
        }
    }

    @ViewBuilder func guestPage(_ tab: VMGuestTab, _ guest: VMGuest, _ data: VMInventory) -> some View {
        switch tab {
        case .overview:
            GuestMonitoring(connection: connection, guest: guest, points: vm.history[guest.id] ?? []) {
                vm.navigate(to: .agent)
            }
        case .console:
            ScrollView { consolePanel(guest) }
        case .snapshots: snapshots(data)
        case .backups: backups(data, guest: guest)
        case .settings: guestSettings(guest, data)
        }
    }

    private func vncButton(_ guest: VMGuest, compact: Bool) -> some View {
        Button {
            guard !model.access.locked, model.session === connection else { return }
            vm.openVNC(guest, on: connection, files: .init(ssh: model.guestSSH, container: context.container))
        } label: {
            if compact { Label("VNC", systemImage: "display") }
            else { Text(tr("Open VNC")) }
        }.buttonStyle(ActionStyle(primary: !compact)).fixedSize()
            .disabled(guest.display?.kind != "vnc" || !guest.active || blocked)
            .help(tr("Open VNC") + " · " + guest.name)
    }

    @ViewBuilder func power(_ guest: VMGuest, labeled: Bool = false) -> some View {
        let disabled = blocked || vm.processor?.dirty == true
        if guest.power.count == 1, let operation = guest.power.first {
            if labeled {
                Button { submit(VMRequest(operation, guest)) } label: {
                    Label(operation.title, systemImage: operation.symbol)
                }.buttonStyle(ActionStyle()).fixedSize().disabled(disabled)
            } else {
                IconButton(operation.symbol, operation.title, subject: guest.name) {
                    submit(VMRequest(operation, guest))
                }.disabled(disabled)
            }
        } else if !guest.power.isEmpty {
            Menu {
                ForEach(guest.power) { operation in
                    Button { submit(VMRequest(operation, guest)) } label: {
                        Label(operation.title, systemImage: operation.symbol)
                    }
                }
            } label: {
                HStack(spacing: labeled ? Spacing.small : Spacing.tight) {
                    Image(systemName: "power").font(.smallSymbol)
                    if labeled { Text(tr("Power")).font(.controlLabel) }
                    Image(systemName: "chevron.down").font(.detailLabel)
                }
                .padding(.horizontal, labeled ? Spacing.control : Spacing.tight)
                .frame(height: labeled ? LayoutMetrics.buttonHeight : LayoutMetrics.rowActionSize)
                .contentShape(Rectangle())
                .background(labeled ? Palette.chrome : .clear, in: RoundedRectangle(cornerRadius: LayoutMetrics.buttonRadius))
            }.barMenu().fixedSize().disabled(disabled)
                .help(tr("Power") + " · " + guest.name)
                .accessibilityLabel(tr("Power") + " · " + guest.name)
        }
    }

    func guestMenu(_ guest: VMGuest) -> some View {
        MoreMenu(subject: guest.name) {
            if vm.section == .machines {
                Button(tr("Open VM")) { vm.navigate(to: .monitoring, guestID: guest.id) }
                Button(tr("VM settings")) { vm.navigate(to: .processor, guestID: guest.id) }
                Button(tr("Show Inspector")) { inspect(guest) }
                Divider()
                Button(tr("Snapshots")) { vm.navigate(to: .snapshots, guestID: guest.id) }
                Button(tr("Backups")) { vm.navigate(to: .guestBackups, guestID: guest.id) }
                Divider()
            }
            operations(guest).disabled(blocked || !guest.persistent || vm.processor?.dirty == true)
        }
    }

    private func operations(_ guest: VMGuest) -> some View {
        Group {
            Button(tr("Clone VM")) { vm.open(.clone, guest: guest) }.disabled(!guest.off)
            Button(tr("Save VM as template")) { vm.open(.captureTemplate, guest: guest) }.disabled(!guest.off)
            Button(tr("Live migration")) { vm.open(.migrate, guest: guest) }
                .disabled(!guest.running || guest.auto || guest.shares?.isEmpty == false || guest.usesUSB || guest.pciAssigned == true)
            Divider()
            if guest.active {
                Button(tr("Force power off"), role: .destructive) { submit(VMRequest(.forceOff, guest)) }
            } else {
                Button(tr("Remove VM definition"), role: .destructive) { submit(VMRequest(.undefine, guest)) }
            }
        }
    }

    private func consolePanel(_ guest: VMGuest) -> some View {
        VStack(alignment: .leading, spacing: Spacing.panel) {
            VMSSHRow(guest: guest, connection: connection)
            Divider()
            HStack {
                Glyph(name: "cable.connector")
                VStack(alignment: .leading) {
                    Text(tr("Serial console")).font(.groupHeading)
                    Text(tr("Requires a configured guest serial port. Press Control-] to disconnect.")).foregroundStyle(Palette.muted)
                }
                Spacer()
                Button(tr("Open terminal")) { vm.serial(guest, workspace: model) }
                    .buttonStyle(ActionStyle()).disabled(!guest.active || !guest.serial || blocked)
            }
            Divider()
            HStack {
                Glyph(name: "display")
                VStack(alignment: .leading) {
                    Text(tr("Graphical console")).font(.groupHeading)
                    Text(guest.display.map { $0.kind.uppercased() + " · SSH" } ??
                         tr("No local VNC or SPICE display is available.")).foregroundStyle(Palette.muted)
                }
                Spacer()
                Button(tr("Open tunnel")) { vm.console = guest }
                    .buttonStyle(ActionStyle(primary: guest.display?.kind != "vnc"))
                    .disabled(guest.display == nil || blocked)
                if guest.display?.kind == "vnc" {
                    vncButton(guest, compact: false)
                }
            }
            Divider()
            HStack {
                Label(tr("Devices"), systemImage: "cable.connector")
                Spacer()
                Button(tr("USB devices")) { vm.navigate(to: .usb) }.buttonStyle(ActionStyle())
                Button(tr("Display")) { vm.navigate(to: .display) }.buttonStyle(ActionStyle())
            }
        }.padding(Spacing.section).panel()
    }
}
