import SwiftUI

struct SambaSharesView: View {
    let connection: SSHSession
    let info: SambaInventory
    let inventory: Feed<SambaInventory>
    let machine: Bool
    @Bindable var vm: SambaSharesViewModel
    @Binding var draft: SambaDraft?
    @Binding var acl: SambaShare?
    let check: (SambaShare) -> Void
    @Environment(Workspace.self) private var model
    @State private var eject: SMBVolume?
    @State private var copied = ""
    @State private var bonjour = false
    private var host: String { vm.host(connection.server) }
    private var rows: [SambaShare] { vm.filtered(info, machine: machine) }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.row) {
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
                let grid = Self.shareGrid
                RecordList(rows: rows, error: nil, loading: false, filtered: !vm.query.isEmpty,
                           header: { grid.header }) { item in
                    row(item, grid: grid)
                }
            }
            Text(tr("Finder uses your Mac’s SMB credentials. Changes to shares require permission to reload Samba."))
                .font(.detailText).foregroundStyle(Palette.muted)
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

    static var shareGrid: RecordGrid {
        RecordGrid(columns: [
            .init(tr("Share"), weight: 46, minimum: 158),
            .init(tr("Status"), weight: 15, minimum: 90),
            .init(tr("Access"), weight: 14, minimum: 104),
            .init(tr("Users"), weight: 25, minimum: 108)
        ], actionsWidth: 4 * LayoutMetrics.rowActionSize + 3 * Spacing.tight)
    }

    private func row(_ share: SambaShare, grid: RecordGrid) -> some View {
        let url = SMBAddress.url(host: host, share: share.name)
        let disk = url.flatMap { target in vm.volumes.first(where: { SMBAddress.matches($0.remote, target) }) }
        let current: @MainActor () -> Bool = { [weak inventory, revision = info.revision] in
            guard let inventory, inventory.error == nil else { return false }
            return inventory.value?.contains(share, revision: revision) == true
        }
        let users = share["valid users"].isEmpty ? tr("All users") : share["valid users"]
        return VStack(alignment: .leading, spacing: Spacing.compact) {
            grid.row {
                HStack(spacing: Spacing.compact) {
                    Glyph(name: share.machine ? "clock.arrow.circlepath" : share.hidden ? "lock" : "folder",
                          color: share.enabled ? (share.machine ? Palette.purple : Palette.accent) : Palette.muted)
                    VStack(alignment: .leading, spacing: Spacing.tight) {
                        Text(share.name).font(.rowTitle).help(share.name)
                        Text(share.path.isEmpty ? "—" : share.path)
                            .font(.detailText).foregroundStyle(Palette.muted).textSelection(.enabled).help(share.path)
                    }.truncationMode(.middle)
                }
                shareStatus(share)
                Text(share.readOnly ? tr("Read only") : tr("Read and write"))
                    .foregroundStyle(share.enabled ? Palette.text : Palette.muted)
                VStack(alignment: .leading, spacing: Spacing.tight) {
                    Text(users).help(users)
                    if !share.forcedIdentity.isEmpty {
                        Label(share.forcedIdentity, systemImage: "person.fill")
                            .font(.detailText).help(share.identityDetails).accessibilityLabel(share.identityDetails)
                    }
                }.foregroundStyle(Palette.muted).truncationMode(.middle)
            } commands: {
                HStack(spacing: Spacing.tight) {
                    IconButton(copied == share.name ? "checkmark" : "doc.on.doc", tr("Copy SMB address"),
                               subject: url?.absoluteString ?? share.name) {
                        guard current(), let url else { return }
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.writeObjects([url.absoluteString as NSString])
                        copied = share.name
                    }.disabled(url == nil)
                    IconButton("person.badge.shield.checkmark", tr("Check access"), subject: share.name) {
                        if current() { check(share) }
                    }.disabled(!share.directory)
                    IconButton("folder", tr("Open in Finder"), subject: share.name) {
                        if current() { open(url, disk) }
                    }.disabled(disk == nil && (!share.enabled || url == nil))
                    menu(share, url: url, disk: disk, current: current)
                }
            }
            if machine { TimeMachineUsage(share: share, info: info, connection: connection).id(info.revision) }
        }.recordInsets(machine ? .multiline : .detail)
        .task(id: copied) {
            if copied == share.name {
                try? await Task.sleep(for: .seconds(2))
                if !Task.isCancelled { copied = "" }
            }
        }
    }

    private func shareStatus(_ share: SambaShare) -> some View {
        VStack(alignment: .leading, spacing: Spacing.tight) {
            StateLabel(share.enabled ? .init(tr("Enabled"), .active) : .init(tr("Disabled"), .inactive))
            if share.hidden || share.guest || share.recycle || share.fruit {
                HStack(spacing: Spacing.small) {
                    if share.hidden { flag("eye.slash", tr("Hidden")) }
                    if share.guest { flag("person.crop.circle.badge.checkmark", tr("Guest access")) }
                    if share.recycle { flag("trash", tr("Recycle bin")) }
                    if share.fruit { flag("apple.logo", "vfs_fruit") }
                }.font(.detailText).foregroundStyle(Palette.muted)
            }
        }
    }

    private func flag(_ symbol: String, _ description: String) -> some View {
        Image(systemName: symbol).help(description).accessibilityLabel(description)
    }

    private func menu(_ item: SambaShare, url: URL?, disk: SMBVolume?,
                      current: @escaping @MainActor () -> Bool) -> some View {
        MoreMenu(subject: item.name, hint: item.editable ? nil : tr("Special, included or complex share. Configuration is read-only.")) {
            Button(tr("Check access")) { if current() { check(item) } }.disabled(!item.directory)
            Button(tr("Directory ACL")) { if current() { acl = item } }.disabled(!item.directory)
            Button(tr("Edit share")) { if current() { draft = SambaDraft(share: item) } }.disabled(!item.editable)
            Divider()
            if let disk {
                Button(tr("Disconnect network drive")) { if current() { eject = disk } }
            } else {
                Button(tr("Connect network drive")) { if current() { open(url, nil) } }.disabled(!item.enabled || url == nil)
            }
            Button(tr("Open in Files")) {
                guard current() else { return }
                model.files.remote.add(item.path)
                model.page = .files
            }.disabled(!item.directory)
            Divider()
            Button(item.enabled ? tr("Disable share") : tr("Enable share")) {
                model.propose {
                    try SambaRequest(action: "update", revision: info.revision, name: item.name, fields: ["available":item.enabled ? "no" : "yes"])
                        .change(item.enabled ? tr("Disable share?") : tr("Enable share?"), item.name + "\n" + item.path, destructive: item.enabled)
                        .requiring(current)
                }
            }.disabled(!item.editable)
            Button(tr("Remove share"), role: .destructive) {
                model.propose {
                    try SambaRequest(action: "remove", revision: info.revision, name: item.name)
                        .change(tr("Remove share?"), item.name + " · " + item.path + "\n" +
                                tr("The directory, its contents and recycled files will be kept. Scheduled cleanup for this share will stop."), destructive: true)
                        .requiring(current)
                }
            }.disabled(!item.editable)
        }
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
        PanelToolbar {
            Text(tr("Reported capacity")).foregroundStyle(Palette.muted)
            Text(share.limit.isEmpty || share.limit == "0" ? tr("Unlimited") : share.limit)
            if let error = usage.error { Text(error).lineLimit(1).foregroundStyle(Palette.amber).help(error) }
            if let bytes = usage.value { Text(tr("Used") + "  " + Format.bytes(Double(bytes))).monospacedDigit() }
            if usage.loading { ProgressView().controlSize(.small) }
        } trailing: {
            Button(tr("Mac backups")) { backups = true }.buttonStyle(ActionStyle())
                .sheet(isPresented: $backups) { MacBackupsView(connection: connection, share: share, info: info) }
            Button(tr("Calculate usage")) { measure.toggle() }.buttonStyle(ActionStyle()).disabled(usage.loading)
        }.padding(.leading, LayoutMetrics.rowIconWidth + Spacing.compact)
        .task(id: measure) {
            guard measure || usage.updated != nil || usage.error != nil else { return }
            await usage.measureUsage(on: connection, info: info, share: share)
        }
    }
}
