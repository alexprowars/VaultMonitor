import SwiftUI

struct VMGuestAgentView: View {
    let connection: SSHSession
    @Bindable var vm: VMViewModel
    let data: VMInventory
    let guest: VMGuest
    let blocked: Bool
    @Environment(Workspace.self) private var model
    @State var report = Feed<VMGuestAgentInfo>()
    @State private var windows: Bool?
    @State private var service: VMGuestService?
    @State private var selectedDrive = ""
    @State private var selectedImage = ""

    private var ssh: VMSSHProfile { model.guestSSH.profile(for: guest, host: connection.profile.id) }
    private var connected: Bool { guest.running && guest.guestAgent == true }
    private var probeID: String {
        guest.stamp + String(connected) + String(data.writable) + model.refreshID.uuidString
    }
    private var windowsMode: Binding<Bool> {
        Binding(get: { windows ?? guest.windowsHint ?? false }, set: { windows = $0 })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.panel) {
                status
                VStack(alignment: .leading, spacing: Spacing.row) {
                    Picker(tr("Guest OS"), selection: windowsMode) {
                        Text("Linux").tag(false)
                        Text("Windows").tag(true)
                    }.panelTabStyle().fixedSize()
                    if windowsMode.wrappedValue { windowsSetup } else { linuxSetup }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(Spacing.section).panel()
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .task(id: probeID) {
            report.reset()
            guard connected, data.writable, !model.access.locked else { return }
            await report.poll(every: 30) {
                try await VMRequest(.agentInfo, guest).send(connection, as: VMGuestAgentInfo.self)
            }
        }
        .sheet(item: $service) { operation in
            VMGuestServiceSheet(connection: connection, guest: guest, service: operation, profile: ssh)
        }
        .onChange(of: model.access.locked) { if model.access.locked { service = nil } }
    }

    private var status: some View {
        VStack(alignment: .leading, spacing: Spacing.row) {
            HStack(spacing: Spacing.row) {
                Glyph(name: "cpu")
                VStack(alignment: .leading, spacing: 4) {
                    Text("QEMU Guest Agent").font(.dialogTitle)
                    if connected, report.error == nil, let info = report.value {
                        Text(([info.version] + info.capabilities).joined(separator: " · "))
                            .foregroundStyle(Palette.muted).lineLimit(1).truncationMode(.middle)
                    } else {
                        Text("org.qemu.guest_agent.0").font(.codeDetail).foregroundStyle(Palette.muted)
                    }
                }
                Spacer(minLength: 0)
                if report.loading { ProgressView().controlSize(.small) }
                StateLabel(text: connected && report.error != nil ? tr("No response") : guest.agentStatus,
                           color: connected && report.error == nil ? Palette.green : guest.running ? Palette.amber : Palette.muted)
            }
            if let error = report.error, connected {
                Notice(text: error)
            } else if guest.agentConfig == .conflict || guest.agentChannel == .conflict {
                hint(tr("The agent port has an incompatible configuration. Check the VM channel in libvirt."))
            } else if guest.agentConfig == .missing {
                HStack(spacing: Spacing.control) {
                    hint(tr("Power off the VM to add the VirtIO channel for QEMU Guest Agent."))
                    Spacer(minLength: 0)
                    Button(tr("Add agent channel")) { submit(VMRequest(.addAgentChannel, guest)) }
                        .buttonStyle(ActionStyle(primary: true)).disabled(blocked || !guest.canAddAgentChannel).fixedSize()
                }
            } else if guest.agentChannel == .missing {
                hint(tr("The channel is configured for the next boot. Shut down the VM completely, then start it again."))
            } else if !guest.running {
                hint(tr("The channel is configured. Start the VM to check the agent."))
            } else if !connected {
                hint(tr("The channel is available. The guest service may be stopped or missing."))
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(Spacing.section).panel()
    }

    @ViewBuilder private var linuxSetup: some View {
        HStack(spacing: Spacing.row) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Debian · Ubuntu · Fedora").font(.headline)
                if ssh.user.isEmpty {
                    hint(tr("Set the guest SSH account to manage the service."))
                } else {
                    Text(["SSH", ssh.user, ssh.address.isEmpty ? tr("Automatic IP") : ssh.address, String(ssh.port)]
                        .joined(separator: " · ")).foregroundStyle(Palette.muted).lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer(minLength: 0)
            Button(tr("Guest SSH settings")) { model.guestSSH.edit(guest, in: model) }
                .buttonStyle(ActionStyle(primary: ssh.user.isEmpty)).fixedSize().disabled(model.guestSSH.connecting != nil)
        }
        Divider()
        VStack(alignment: .leading, spacing: Spacing.control) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Spacing.control) {
                    serviceButton(.install)
                    serviceButton(connected ? .stop : .start)
                    serviceButton(.restart)
                    Spacer(minLength: 0)
                    serviceButton(.diagnose)
                    serviceButton(.remove)
                }.fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: Spacing.control) {
                    HStack(spacing: Spacing.control) {
                        serviceButton(.install)
                        serviceButton(connected ? .stop : .start)
                        serviceButton(.restart)
                    }
                    HStack(spacing: Spacing.control) {
                        serviceButton(.diagnose)
                        serviceButton(.remove)
                    }
                }
            }
        }.disabled(blocked || ssh.user.isEmpty || !guest.running || model.guestSSH.connecting != nil)
        hint(tr("The commands run over SSH inside the selected VM. Use an account with root or sudo access."))
    }

    private func serviceButton(_ operation: VMGuestService) -> some View {
        Button(operation.title) { service = operation }
            .buttonStyle(ActionStyle(primary: !connected && operation == .install, destructive: operation == .remove))
            .disabled((try? operation.validate(guest)) == nil).fixedSize().help(operation.explanation)
    }

    private var drives: [VMDrive] { guest.disks.filter { $0.kind == "cdrom" } }
    private var drive: VMDrive? {
        if selectedDrive.isEmpty { return drives.first(where: { $0.path.isEmpty }) ?? drives.first }
        return drives.first { $0.id == selectedDrive }
    }
    private var images: [VMFile] { data.files.filter { $0.iso && $0.pool == vm.poolID } }
    private var image: VMFile? {
        if selectedImage.isEmpty { return images.first { $0.name.lowercased().hasPrefix("virtio-win") } }
        return images.first { $0.id == selectedImage }
    }

    @ViewBuilder private var windowsSetup: some View {
        let editable = guest.off && guest.persistent && !blocked
        if let pool = data.availablePools.first(where: { $0.id == vm.poolID }) {
            HStack(spacing: Spacing.control) {
                Picker(tr("Storage"), selection: $vm.poolID) {
                    ForEach(data.availablePools) { Text($0.name).tag($0.id) }
                }.vmToolbarPicker(maxWidth: 160).onChange(of: vm.poolID) { selectedImage = "" }
                Picker("ISO", selection: Binding(get: { image?.id ?? "" }, set: { selectedImage = $0 })) {
                    Text(tr("Select an ISO")).tag("")
                    ForEach(images) { Text($0.name).tag($0.id) }
                }.labelsHidden().controlSize(.large).truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading).help(image?.id ?? pool.path)
                Button(tr("Download VirtIO ISO")) { vm.isoPool = pool }
                    .buttonStyle(ActionStyle()).fixedSize().disabled(blocked || vm.downloading)
            }
            HStack(spacing: Spacing.control) {
                if drives.isEmpty {
                    Text(tr("New SATA CD/DVD drive")).foregroundStyle(Palette.muted)
                } else {
                    Picker("CD/DVD", selection: Binding(get: { drive?.id ?? "" }, set: { selectedDrive = $0 })) {
                        ForEach(drives) { item in
                            Text(item.device + " · " + (item.path.isEmpty ? tr("Empty") : (item.path as NSString).lastPathComponent))
                                .tag(item.id)
                        }
                    }.controlSize(.large).lineLimit(1).truncationMode(.middle)
                    if let drive, !drive.path.isEmpty {
                        Button(tr("Eject")) {
                            var request = VMRequest(.media, guest)
                            request.device = drive.device
                            submit(request)
                        }.buttonStyle(ActionStyle()).fixedSize().disabled(!editable)
                    }
                }
                Spacer(minLength: 0)
                Button(tr("Attach VirtIO ISO")) {
                    guard let image else { return }
                    var request = VMRequest(.agentISO, guest)
                    request.select(image)
                    request.device = drive?.device ?? ""
                    submit(request)
                }.buttonStyle(ActionStyle(primary: true)).fixedSize()
                    .disabled(!editable || image == nil || (!drives.isEmpty && drive == nil) || drive?.path == image?.id)
            }
        } else {
            Button(tr("Storage")) { vm.section = .storage }.buttonStyle(ActionStyle())
        }
        Divider()
        hint(tr("Attach the VirtIO ISO while the VM is off. Start Windows and install the VirtIO serial driver from vioserial if needed. Run this installer as administrator on 64-bit Windows."))
        HStack {
            Text("guest-agent\\qemu-ga-x86_64.msi").font(.codeDetail).textSelection(.enabled)
            Spacer()
            if guest.running {
                Button(tr("Console")) { vm.section = .console }.buttonStyle(ActionStyle())
            }
        }
        hint(tr("Manage the service in services.msc. To uninstall, use Installed apps in Windows."))
    }

    private func hint(_ text: String) -> some View {
        Text(text).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
    }

    private func submit(_ request: VMRequest) {
        model.propose { try request.change() }
    }
}
