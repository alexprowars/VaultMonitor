import SwiftUI

extension VMView {
    @ViewBuilder func usbDevices(_ data: VMInventory) -> some View {
        if let guest = vm.current, let devices = data.usb {
            HStack(spacing: Spacing.control) {
                guestPicker(data)
                Spacer(minLength: 0)
                SearchBox(query: $vm.query, hint: tr("Search USB devices")).frame(maxWidth: 222)
                IconButton("arrow.clockwise", tr("Refresh")) { model.refreshID = UUID() }
                    .barControl().disabled(vm.feed.loading)
            }
            if guest.usbReady != true {
                HStack(spacing: Spacing.control) {
                    Text(tr("USB is disabled. Power off the VM to add a controller."))
                        .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button(VMUSBRequest.Operation.enableUSB.title) { usbAction(.enableUSB, guest) }
                        .buttonStyle(ActionStyle()).disabled(blocked || !guest.off || !guest.persistent)
                }
            } else if guest.off {
                Text(tr("Choose which USB devices to connect the next time VaultMonitor starts this VM."))
                    .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            } else if !guest.running {
                Text(tr("Resume or shut down the VM to manage USB devices.")).foregroundStyle(Palette.muted)
            }
            if devices.isEmpty {
                EmptyMessage(icon: "cable.connector", title: tr("No USB devices"),
                             detail: tr("Plug a device into the server. USB hubs and host controllers are hidden.")).panel()
            } else {
                let rows = devices.filter { vm.matches($0.name + " " + $0.description + " " + $0.ownerName) }
                RecordList(rows: rows.sorted { $0.owner == guest.id && $1.owner != guest.id },
                           error: nil, loading: vm.feed.loading) { device in
                    usbRow(device, guest: guest)
                }
            }
            Text(tr("Auto-connect checks the same port and device on starts from VaultMonitor. Libvirt autostart skips these rules."))
                .font(.detailText).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        } else if data.machines.isEmpty {
            PanelMessage(message: tr("No virtual machines"))
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func usbRow(_ device: VMUSBDevice, guest: VMGuest) -> some View {
        let actions = device.actions(for: guest)
        let status = device.status(for: guest)
        let own = device.owner == guest.id
        return HStack(spacing: Spacing.control) {
            Glyph(name: device.symbol, color: actions.isEmpty ? Palette.muted : Palette.accent, size: 35)
            VStack(alignment: .leading, spacing: 5) {
                Text(device.name).font(.headline).help(device.name)
                Text(device.description).foregroundStyle(Palette.muted).help(device.description)
            }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            StateLabel(text: status, color: !device.reason.isEmpty ? Palette.amber :
                        own && device.live ? Palette.green : own ? Palette.accent : Palette.muted)
                .font(.detailText).lineLimit(1).help(status)
            if let primary = actions.first {
                Button(primary.title) { usbAction(primary, guest, device) }
                    .buttonStyle(ActionStyle()).fixedSize().disabled(blocked)
            }
            if let other = actions.dropFirst().first {
                MoreMenu(subject: device.name) {
                    Button(other.title) { usbAction(other, guest, device) }
                }.disabled(blocked)
            }
        }.padding(Spacing.row)
    }

    private func usbAction(_ op: VMUSBRequest.Operation, _ guest: VMGuest, _ device: VMUSBDevice? = nil) {
        model.propose { try VMUSBRequest(op, guest: guest, device: device).change(for: guest, device: device) }
    }
}
