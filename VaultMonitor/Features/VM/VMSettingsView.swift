import SwiftUI

extension VMView {
    func guestSettings(_ guest: VMGuest, _ data: VMInventory) -> some View {
        HStack(alignment: .top, spacing: Spacing.row) {
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: Spacing.row) {
                        ForEach(VMSection.settingsGroups, id: \.title) { group in
                            VStack(alignment: .leading, spacing: Spacing.tight) {
                                SectionLabel(group.title).padding(.horizontal, Spacing.compact)
                                ForEach(group.items) { item in
                                    SidebarItem(title: item.title, icon: item.symbol, selected: item == vm.section) {
                                        vm.navigate(to: item)
                                    }.id(item)
                                }
                            }
                        }
                    }.padding(.vertical, Spacing.compact).padding(.horizontal, Spacing.small)
                }
                .onChange(of: vm.section, initial: true) { reader.scrollTo(vm.section) }
            }
            .frame(width: LayoutMetrics.settingsSidebarWidth).panel()
            VStack(alignment: .leading, spacing: Spacing.row) {
                if !guest.off && [.processor, .disks, .adapter, .display].contains(vm.section) {
                    HStack(spacing: Spacing.compact) {
                        Image(systemName: "info.circle").foregroundStyle(Palette.accent)
                        Text(tr("Shut down the VM to change its hardware."))
                            .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        if guest.power.contains(.shutdown) {
                            Button(tr("Shut down")) { submit(VMRequest(.shutdown, guest)) }
                                .buttonStyle(ActionStyle()).disabled(blocked || vm.processor?.dirty == true)
                        }
                    }
                }
                switch vm.section {
                case .processor:
                    VMProcessorSettings(connection: connection, vm: vm, guest: guest, blocked: blocked)
                case .shares: sharedFolders(data)
                case .usb: usbDevices(data)
                case .pci: pciDevices(data)
                case .agent:
                    HStack {
                        Text(vm.section.title).font(.groupHeading)
                        Spacer()
                        IconButton("arrow.clockwise", tr("Refresh")) { model.refreshID = UUID() }
                            .barControl().disabled(vm.feed.loading)
                    }
                    VMGuestAgentView(connection: connection, vm: vm, data: data, guest: guest, blocked: blocked)
                default:
                    ScrollView {
                        VStack(alignment: .leading, spacing: Spacing.row) {
                            Text(vm.section.title).font(.dialogTitle)
                            switch vm.section {
                            case .general: generalSettings(guest)
                            case .disks: diskSettings(guest)
                            case .adapter: networkSettings(guest)
                            case .display: displaySettings(guest, data)
                            case .ssh: sshSettings(guest)
                            default: EmptyView()
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .id(vm.section)
        }
    }

    private func generalSettings(_ guest: VMGuest) -> some View {
        VStack(alignment: .leading, spacing: Spacing.row) {
            HStack {
                Glyph(name: "desktopcomputer")
                VStack(alignment: .leading, spacing: Spacing.tight) {
                    Text(guest.name).font(.groupHeading).textSelection(.enabled)
                    Text(guest.allocation).foregroundStyle(Palette.muted)
                }
                Spacer()
                StateLabel(guest.displayStatus)
            }
            Divider()
            LabeledContent("UUID") {
                Text(guest.id).font(.detailText).monospaced().textSelection(.enabled)
            }
            if guest.active && guest.guestAgent == true {
                GuestOSRow(guest: guest, connection: connection)
            }
            if let firmware = guest.firmware {
                LabeledContent(tr("Firmware"), value: firmware)
            }
            Divider()
            HStack {
                Text(tr("Autostart")).font(.groupHeading)
                Text(guest.auto ? tr("Enabled") : tr("Disabled")).foregroundStyle(Palette.muted)
                Spacer()
                Button(guest.auto ? tr("Disable autostart") : tr("Enable autostart")) {
                    submit(VMRequest(.auto, guest))
                }.buttonStyle(ActionStyle()).disabled(blocked || !guest.persistent || (!guest.auto && guest.pciManaged == true))
            }
        }.padding(Spacing.section).panel()
    }

    @ViewBuilder private func diskSettings(_ guest: VMGuest) -> some View {
        let editable = !blocked && guest.persistent && guest.off
        PanelToolbar {
            Button(tr("Disk limits")) { vm.open(.edit, guest: guest, tab: .disks) }
                .buttonStyle(ActionStyle()).disabled(blocked || !guest.persistent)
        } trailing: {
            CreateButton(tr("Attach disk")) { vm.open(.attach, guest: guest) }.disabled(!editable)
        }
        ForEach(guest.disks) { drive in
            HStack(spacing: Spacing.control) {
                Glyph(name: drive.kind == "cdrom" ? "opticaldisc" : "internaldrive")
                VStack(alignment: .leading, spacing: Spacing.tight) {
                    HStack {
                        Text(drive.device).font(.groupHeading)
                        if let discard = drive.discard {
                            Text("TRIM · " + (discard ? tr("Enabled") : tr("Disabled"))).foregroundStyle(Palette.muted)
                        }
                    }
                    Text(drive.path.isEmpty ? "—" : drive.path).lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(Palette.muted).textSelection(.enabled).help(drive.path)
                }
                Spacer(minLength: 0)
                if drive.kind == "disk" {
                    MoreMenu(subject: drive.device) { diskCommands(drive, guest: guest) }.disabled(!editable)
                } else if drive.kind == "cdrom" {
                    Button(tr("Change CD/DVD")) { vm.open(.media, guest: guest) { $0.device = drive.device } }
                        .buttonStyle(ActionStyle()).disabled(!editable)
                }
            }.padding(Spacing.row).panel()
        }
        if guest.running {
            Button(tr("Reclaim space with TRIM")) { submit(VMRequest(.trim, guest)) }
                .buttonStyle(ActionStyle()).disabled(blocked || !guest.persistent)
        }
    }

    private func networkSettings(_ guest: VMGuest) -> some View {
        let adapters = guest.adapters ?? guest.networks.map { VMAdapter(name: $0, model: nil, mac: nil) }
        return VStack(alignment: .leading, spacing: Spacing.panel) {
            PanelToolbar {
                Button(tr("Network limits")) { vm.open(.edit, guest: guest, tab: .network) }
                    .buttonStyle(ActionStyle()).disabled(blocked || !guest.persistent)
            } trailing: {
                Button(tr("Edit")) { vm.open(.adapter, guest: guest) }
                    .buttonStyle(ActionStyle()).disabled(blocked || !guest.off || !guest.persistent || adapters.count > 1)
            }
            if adapters.isEmpty {
                Text(tr("No network adapter")).foregroundStyle(Palette.muted)
            }
            ForEach(adapters.indices, id: \.self) { index in
                let adapter = adapters[index]
                VStack(alignment: .leading, spacing: Spacing.row) {
                    HStack {
                        Glyph(name: "network")
                        Text(adapter.name).font(.groupHeading).textSelection(.enabled)
                        Spacer()
                    }
                    if let model = adapter.model { LabeledContent(tr("Model"), value: model) }
                    if let mac = adapter.mac { LabeledContent("MAC", value: mac).textSelection(.enabled) }
                }.padding(Spacing.section).panel()
            }
        }
    }

    private func sshSettings(_ guest: VMGuest) -> some View {
        let ssh = model.guestSSH
        let profile = ssh.profile(for: guest, host: connection.profile.id)
        return VStack(alignment: .leading, spacing: Spacing.row) {
            LabeledContent(tr("Guest account"), value: profile.user.isEmpty ? "—" : profile.user)
            LabeledContent("IP", value: profile.address.isEmpty ? tr("Automatic IP") : profile.address)
            LabeledContent(tr("Port"), value: String(profile.port))
            Divider()
            PanelToolbar {
                Button(tr("Guest SSH settings")) { ssh.edit(guest, in: model) }
                    .buttonStyle(ActionStyle()).disabled(ssh.connecting != nil)
            } trailing: {
                VMSSHButton(guest: guest, showTitle: true)
            }
        }.padding(Spacing.section).panel()
    }
}

private struct GuestOSRow: View {
    let guest: VMGuest
    let connection: SSHSession
    @Environment(Workspace.self) private var model
    @State private var details = Feed<GuestDetails>()

    var body: some View {
        LabeledContent(tr("Guest OS"), value: details.value?.os ?? "—")
            .task(id: guest.stamp + model.refreshID.uuidString) {
                guard model.session === connection, !model.access.locked else { return }
                await details.poll {
                    try await VMRequest(.guestInfo, guest).send(connection, as: GuestDetails.self)
                }
            }
    }
}
