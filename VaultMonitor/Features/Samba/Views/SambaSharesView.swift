import SwiftUI

struct SambaSharesView: View {
    let connection: SSHSession
    let info: SambaInventory
    let machine: Bool
    @Bindable var vm: SambaSharesViewModel
    @Binding var draft: SambaDraft?
    @Binding var acl: SambaShare?
    let check: (SambaShare) -> Void
    @Environment(Workspace.self) private var model
    @State private var eject: SMBVolume?
    @State private var copied = ""
    @State private var bonjour = false
    @State private var protocols = false
    private var host: String { vm.host(connection.server) }
    private var rows: [SambaShare] { vm.filtered(info, machine: machine) }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.row) {
            HStack(spacing: Spacing.control) {
                SearchBox(query: $vm.query, hint: tr("Name or directory")).frame(maxWidth: 250)
                Spacer(minLength: 0)
                Text("smb://").foregroundStyle(Palette.muted)
                TextField(connection.server.host, text: $vm.server).formField().frame(maxWidth: 195)
                    .help(tr("Finder hostname or IP address for this profile"))
                if !machine {
                    IconButton("slider.horizontal.3", tr("SMB versions")) { protocols = true }.barControl()
                        .sheet(isPresented: $protocols) { SMBProtocolsView(connection: connection, info: info) }
                }
                Button(machine ? tr("Set up Time Machine") : tr("New share")) {
                    draft = SambaDraft(machine: machine)
                }.buttonStyle(ActionStyle(primary: true)).disabled(model.changing)
            }
            if SMBAddress.url(host: host, share: "test") == nil {
                Notice(text: tr("Enter an SSH alias, IP address or hostname without a protocol or port."))
            }
            if machine {
                HStack {
                    Label(info.mdns ? tr("Bonjour is available. Samba can advertise Time Machine destinations.")
                                 : tr("Bonjour was not detected. Check Avahi, mDNS support in Samba and multicast DNS registration."),
                      systemImage: "bonjour").foregroundStyle(info.mdns ? Palette.green : Palette.amber)
                    Spacer()
                    Button(tr("Browse Bonjour")) { bonjour = true }.buttonStyle(ActionStyle())
                }.sheet(isPresented: $bonjour) { SambaBonjourView() }
            }
            if rows.isEmpty && vm.query.isEmpty {
                EmptyMessage(icon: machine ? "clock.arrow.circlepath" : "folder.badge.plus",
                             title: machine ? tr("No backup destinations") : tr("No shared folders"),
                             detail: machine ? tr("Create a private folder for a Mac and set the capacity reported to Time Machine.")
                                             : tr("Choose a directory, then specify who can access it.")).panel()
            } else {
                RecordList(rows: rows, error: nil, loading: false) { item in row(item) }
            }
            Text(tr("Finder uses your Mac’s SMB credentials. Changes to shares require permission to reload Samba."))
                .font(.caption).foregroundStyle(Palette.muted)
        }
        .onAppear { vm.loadHost(connection.server) }
        .onChange(of: vm.server) { vm.saveHost(connection.server) }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in vm.scan() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in vm.scan() }
        .alert(tr("Disconnect network drive?"), isPresented: Binding(get: { eject != nil }, set: { if !$0 { eject = nil } }),
               presenting: eject) { disk in
            Button(tr("Cancel"), role: .cancel) {}
            Button(tr("Disconnect")) {
                Task {
                    do {
                        try await vm.eject(disk)
                    } catch { model.error = error.localizedDescription }
                }
            }
        } message: { disk in Text(disk.id.path) }
    }

    private func row(_ share: SambaShare) -> some View {
        let url = SMBAddress.url(host: host, share: share.name)
        let disk = url.flatMap { target in vm.volumes.first(where: { SMBAddress.matches($0.remote, target) }) }
        return VStack(alignment: .leading, spacing: Spacing.compact) {
            HStack(spacing: Spacing.row) {
                Glyph(name: share.machine ? "clock.arrow.circlepath" : share.hidden ? "lock.fill" : "folder.fill",
                      color: share.enabled ? (share.machine ? Palette.purple : Palette.blue) : Palette.muted, size: 36)
                VStack(alignment: .leading, spacing: Spacing.tight) {
                    HStack(spacing: 7) {
                        Text(share.name).font(.rowTitle).lineLimit(1)
                        StatusDot(color: share.enabled ? Palette.green : Palette.muted)
                            .help(share.enabled ? tr("Enabled") : tr("Disabled"))
                        if share.hidden { Image(systemName: "eye.slash").help(tr("Hidden")) }
                        if share.guest { Image(systemName: "person.crop.circle.badge.checkmark").help(tr("Guest access")) }
                        if share.recycle { Image(systemName: "trash").help(tr("Recycle bin")) }
                        if share.fruit { Image(systemName: "apple.logo").help("vfs_fruit") }
                    }
                    Text(share.path.isEmpty ? "—" : share.path)
                        .foregroundStyle(Palette.muted).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: Spacing.tight) {
                    Text(share.enabled ? (share.readOnly ? tr("Read only") : tr("Read and write")) : tr("Disabled"))
                        .fontWeight(.medium)
                    Text(share["valid users"].isEmpty ? tr("All users") : share["valid users"])
                        .foregroundStyle(Palette.muted).lineLimit(1).help(share["valid users"])
                }.frame(maxWidth: 160, alignment: .trailing)
                IconButton(copied == share.name ? "checkmark" : "doc.on.doc", tr("Copy SMB address")) {
                    guard let url else { return }
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.writeObjects([url.absoluteString as NSString])
                    copied = share.name
                }.disabled(url == nil).help(url?.absoluteString ?? "")
                ViewThatFits(in: .horizontal) {
                    Button(tr("Check access")) { check(share) }.buttonStyle(ActionStyle()).fixedSize()
                    IconButton("person.badge.shield.checkmark", tr("Check access")) { check(share) }
                }.disabled(!share.directory)
                Button(tr("Open in Finder")) { open(url, disk) }
                    .buttonStyle(ActionStyle()).disabled(disk == nil && (!share.enabled || url == nil))
                menu(share, url: url, disk: disk)
            }
            if machine { TimeMachineUsage(share: share, info: info, connection: connection).id(info.revision) }
        }.padding(.horizontal, 15).padding(.vertical, 13)
        .task(id: copied) {
            if copied == share.name {
                try? await Task.sleep(for: .seconds(2))
                if !Task.isCancelled { copied = "" }
            }
        }
    }

    private func menu(_ item: SambaShare, url: URL?, disk: SMBVolume?) -> some View {
        Menu {
            Button(tr("Check access")) { check(item) }.disabled(!item.directory)
            Button(tr("Directory ACL")) { acl = item }.disabled(!item.directory)
            Button(tr("Edit share")) { draft = SambaDraft(share: item) }.disabled(!item.editable)
            Divider()
            if let disk {
                Button(tr("Disconnect network drive")) { eject = disk }
            } else {
                Button(tr("Connect network drive")) { open(url, nil) }.disabled(!item.enabled || url == nil)
            }
            Button(tr("Open in Files")) { model.files.remote.add(item.path); model.page = .files }.disabled(!item.directory)
            Divider()
            Button(item.enabled ? tr("Disable share") : tr("Enable share")) {
                model.propose {
                    try SambaRequest(action: "update", revision: info.revision, name: item.name, fields: ["available":item.enabled ? "no" : "yes"])
                        .change(item.enabled ? tr("Disable share?") : tr("Enable share?"), item.name + "\n" + item.path, destructive: item.enabled)
                }
            }.disabled(!item.editable)
            Button(tr("Remove share"), role: .destructive) {
                model.propose {
                    try SambaRequest(action: "remove", revision: info.revision, name: item.name)
                        .change(tr("Remove share?"), item.name + " · " + item.path + "\n" +
                                tr("The directory, its contents and recycled files will be kept. Scheduled cleanup for this share will stop."), destructive: true)
                }
            }.disabled(!item.editable)
        } label: { Image(systemName: "ellipsis.circle").font(.panelSymbol) }
        .menuIndicator(.hidden).menuStyle(.borderlessButton).fixedSize()
        .help(item.editable ? tr("Actions") : tr("Special, included or complex share. Configuration is read-only."))
    }

    private func open(_ url: URL?, _ disk: SMBVolume?) {
        guard let target = disk?.id ?? url else { return }
        if !NSWorkspace.shared.open(target) { model.error = tr("Finder could not open this address.") }
    }
}

private struct TimeMachineUsage: View {
    let share: SambaShare
    let info: SambaInventory
    let connection: SSHSession
    @State private var usage = Feed<UInt64>()
    @State private var measure = false
    @State private var backups = false
    var body: some View {
        HStack {
            Text(tr("Reported capacity")).foregroundStyle(Palette.muted)
            Text(share.limit.isEmpty || share.limit == "0" ? tr("Unlimited") : share.limit)
            Spacer()
            if let error = usage.error { Text(error).lineLimit(1).foregroundStyle(Palette.amber).help(error) }
            if let bytes = usage.value { Text(tr("Used") + "  " + Format.bytes(Double(bytes))).monospacedDigit() }
            if usage.loading { ProgressView().controlSize(.small) }
            Button(tr("Mac backups")) { backups = true }.buttonStyle(ActionStyle())
                .sheet(isPresented: $backups) { MacBackupsView(connection: connection, share: share, info: info) }
            Button(tr("Calculate usage")) { measure.toggle() }.buttonStyle(ActionStyle()).disabled(usage.loading)
        }.padding(.leading, 48)
        .task(id: measure) {
            guard measure || usage.updated != nil || usage.error != nil else { return }
            await usage.measureUsage(on: connection, info: info, share: share)
        }
    }
}
