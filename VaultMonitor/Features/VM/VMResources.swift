import SwiftUI

extension VMView {
    static var imageGrid: RecordGrid {
        RecordGrid(columns: [
            .init(tr("File name"), weight: 1),
            .init(tr("Size"), weight: 0, minimum: 166, numeric: true),
            .init(tr("Status"), weight: 0, minimum: 116)
        ], actionsWidth: LayoutMetrics.rowActionSize, spacing: Spacing.section * 2)
    }

    @ViewBuilder func storage(_ data: VMInventory) -> some View {
        let media = vm.section == .images
        let pool = data.availablePools.first { $0.id == vm.poolID }
        let files = data.files.filter { $0.pool == vm.poolID && vm.matches($0.name) }
        PanelToolbar {
            PanelTabs(selection: Binding(get: { vm.section }, set: { vm.navigate(to: $0) }),
                      values: VMSection.storageTabs, label: tr("Storage")) {
                $0 == .storage ? tr("Pools") : $0.title
            }
        } trailing: {
            if !media || pool == nil {
                if pool != nil {
                    CreateButton(tr("New disk"), primary: false) { vm.open(.newDisk) }.disabled(blocked)
                }
                CreateButton(tr("New storage pool")) { vm.open(.newPool) }.disabled(blocked)
            } else if let pool {
                CreateButton(tr("New disk"), primary: false) { vm.open(.newDisk) }.disabled(blocked)
                VMUpload(connection: connection, pool: pool).fixedSize().disabled(blocked)
                Button(tr("Download ISO")) { vm.isoPool = pool }
                    .buttonStyle(ActionStyle(primary: true)).fixedSize().disabled(blocked || vm.downloading)
            }
        }
        if !media {
            let poolGrid = RecordGrid(columns: [
                .init(tr("Pool"), weight: 55, minimum: 148),
                .init(tr("Status"), weight: 18, minimum: 122),
                .init(tr("Used") + " / " + tr("Capacity"), weight: 27, minimum: 155, numeric: true)
            ], actionsWidth: LayoutMetrics.rowActionSize)
            let pools = data.pools.filter { vm.matches($0.name + " " + $0.path) }
            RecordList(rows: pools, error: nil, loading: vm.feed.loading, filtered: !vm.query.isEmpty,
                       emptyMessage: tr("Choose an active directory pool in Storage."), selected: vm.poolID,
                       header: { poolGrid.header }) { item in
                poolGrid.row(open: {
                    if item.usable {
                        vm.poolID = item.id
                        vm.navigate(to: .images)
                    }
                }) {
                    HStack(spacing: Spacing.small) {
                        Glyph(name: "externaldrive", color: item.id == vm.poolID ? Palette.accent : Palette.muted)
                        VStack(alignment: .leading, spacing: Spacing.tight) {
                            Text(item.name).font(.rowTitle).help(item.name)
                            Text(item.path).font(.detailText).foregroundStyle(Palette.muted).truncationMode(.middle).help(item.path)
                        }
                        if item.usable { Image(systemName: "chevron.right").font(.detailLabel).foregroundStyle(Palette.muted) }
                    }
                    VStack(alignment: .leading, spacing: Spacing.tight) {
                        StateLabel(.running(item.active))
                        if item.auto { Text(tr("Autostart")).font(.detailText).foregroundStyle(Palette.muted) }
                    }
                    Text(item.active ? Format.capacity(item.capacity - item.available, item.capacity) : "—")
                } commands: {
                    MoreMenu(subject: item.name) {
                        ForEach(poolActions(item)) { action in
                            Button(action.title) {
                                var r = VMRequest(action, subject: item.name)
                                r.id = item.id
                                r.stamp = item.stamp
                                r.select(item)
                                submit(r)
                            }.disabled(action == .refreshPool && !item.usable)
                        }
                    }.disabled(blocked)
                }.recordInsets(.detail)
            }
        } else if let pool {
            HStack(spacing: Spacing.row) {
                Picker(tr("Storage"), selection: $vm.poolID) {
                    ForEach(data.availablePools) { Text($0.name).tag($0.id) }
                }.vmToolbarPicker(maxWidth: 180)
                Text(pool.path).foregroundStyle(Palette.muted).lineLimit(1).truncationMode(.middle)
                    .textSelection(.enabled).help(pool.path)
                Spacer(minLength: 0)
                Button(tr("Files")) {
                    model.files.remote.add(pool.path)
                    model.page = .files
                }.buttonStyle(.link).foregroundStyle(Palette.accent)
            }
            let grid = Self.imageGrid
            RecordList(rows: files, error: nil, loading: vm.feed.loading, filtered: !vm.query.isEmpty,
                       header: { grid.header }) { file in
                let owner = data.owner(of: file)
                let allocated = file.iso ? nil : file.allocated
                grid.row {
                    HStack(spacing: Spacing.compact) {
                        Glyph(name: file.iso ? "opticaldisc" : "internaldrive")
                        Text(file.name).font(.rowTitle).truncationMode(.middle)
                    }.help(file.id)
                    VStack(alignment: .trailing, spacing: Spacing.tight) {
                        Text(Format.bytes(file.bytes))
                        if let allocated {
                            Text(tr("On disk") + " " + Format.bytes(allocated))
                                .font(.detailText).foregroundStyle(Palette.muted)
                        }
                    }
                    if let owner {
                        StateLabel(.init(tr("Attached"), .neutral)).help(owner.name)
                    } else {
                        Text("—").foregroundStyle(Palette.muted)
                    }
                } commands: {
                    imageMenu(file, pool: pool, owner: owner, kvm: data.kvm)
                }.recordInsets(allocated == nil ? .singleLine : .detail)
            }
            if model.files.transfers.pending > 0 || !model.files.transfers.jobs.isEmpty {
                TransferBar(queue: model.files.transfers)
            }
        } else {
            EmptyMessage(icon: "externaldrive", title: tr("Choose an active directory pool in Storage."),
                         detail: tr("Use the system disk or a mounted volume under /mnt, /media or /srv.")).panel()
        }
    }

    private func imageMenu(_ file: VMFile, pool: VMPool, owner: VMGuest?, kvm: Bool) -> some View {
        let attached = owner != nil
        return MoreMenu(subject: file.name) {
            Button(tr("New VM")) {
                guard !blocked, vm.isCurrent(file, in: pool, owner: owner), vm.feed.value?.kvm == true else { return }
                vm.open(.create) { r in
                    r.select(file)
                    r.mode = file.iso ? "iso" : "import"
                }
            }.disabled((!file.iso && attached) || !kvm)
            if !file.iso {
                Button(tr("Disk tools")) {
                    guard !blocked, vm.isCurrent(file, in: pool, owner: owner) else { return }
                    let drive = owner?.disks.first { $0.path == file.id }
                    vm.diskTarget = VMDiskTarget(pool: pool, image: file.id, imageStamp: file.stamp,
                                                 guest: owner, device: drive?.device ?? "")
                }.disabled(attached && (owner?.off != true || owner?.persistent != true))
            }
            if !file.iso && !attached && file.name.lowercased().hasSuffix(".qcow2") {
                Button(tr("Expand disk")) {
                    guard !blocked, vm.isCurrent(file, in: pool, owner: nil) else { return }
                    vm.open(.grow) { $0.select(file) }
                }
            }
            Button(tr("Move to quarantine"), role: .destructive) {
                model.propose { try vm.quarantineChange(file, in: pool) }
            }.disabled(attached)
        }.disabled(blocked)
    }

    private func poolActions(_ pool: VMPool) -> [VMAction] {
        pool.active ? [.refreshPool, .poolAuto, .poolStop] : [.poolStart, .poolAuto, .poolRemove]
    }

    @ViewBuilder func networks(_ data: VMInventory) -> some View {
        HStack(spacing: Spacing.control) {
            Spacer()
            CreateButton(tr("New network")) { vm.open(.newNetwork) }.disabled(blocked)
        }
        let grid = RecordGrid.nameAndStatus(tr("Network"), actionsWidth: LayoutMetrics.rowActionsWidth(2))
        RecordList(rows: data.networks.filter { vm.matches($0.name + " " + $0.address + " " + $0.bridge) },
                   error: nil, loading: vm.feed.loading, filtered: !vm.query.isEmpty, header: { grid.header }) { network in
            grid.row {
                HStack(spacing: Spacing.small) {
                    Glyph(name: "network")
                    VStack(alignment: .leading, spacing: Spacing.tight) {
                        Text(network.name).font(.rowTitle).help(network.name)
                        Text([network.mode.uppercased(), network.bridge, network.address].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.detailText).lineLimit(nil)
                        if !network.dhcp.isEmpty {
                            Text("DHCP · " + network.dhcp).font(.detailText).foregroundStyle(Palette.muted).lineLimit(nil)
                        }
                    }.textSelection(.enabled)
                }
                VStack(alignment: .leading, spacing: Spacing.tight) {
                    StateLabel(.running(network.active))
                    if network.auto { Text(tr("Autostart")).font(.detailText).foregroundStyle(Palette.muted) }
                }
            } commands: {
                HStack(spacing: Spacing.tight) {
                    IconButton(network.active ? "stop.fill" : "play.fill", network.active ? tr("Stop") : tr("Start"),
                               subject: network.name) {
                        networkAction(network.active ? .netStop : .netStart, network)
                    }.disabled(blocked)
                    MoreMenu(subject: network.name) {
                        Button(network.auto ? tr("Disable autostart") : tr("Enable autostart")) { networkAction(.netAuto, network) }
                        Button(tr("Delete network"), role: .destructive) { networkAction(.netRemove, network) }.disabled(network.active)
                    }.disabled(blocked)
                }.frame(maxWidth: .infinity, alignment: .trailing)
            }.recordInsets(network.dhcp.isEmpty ? .detail : .multiline)
        }
    }

    private func networkAction(_ action: VMAction, _ network: VMNetwork) {
        var request = VMRequest(action, subject: network.name)
        request.id = network.id
        request.stamp = network.stamp
        submit(request)
    }

    @ViewBuilder func snapshots(_ data: VMInventory) -> some View {
        HStack(spacing: Spacing.control) {
            Text(tr("Snapshots")).font(.groupHeading)
            Spacer()
            CreateButton(tr("Take snapshot")) { vm.open(.snapshot, guest: vm.current) }
                .disabled(blocked || vm.current?.off != true || vm.current?.pciAssigned == true)
        }
        Text(vm.current?.pciAssigned == true ? tr("Detach PCIe devices before taking or reverting snapshots.") :
             tr("Internal snapshots require a powered-off VM with standalone qcow2 disks."))
            .foregroundStyle(Palette.muted).frame(maxWidth: .infinity, alignment: .leading)
        let grid = RecordGrid(columns: [
            .init(tr("Name"), weight: 74, minimum: 124),
            .init(tr("Created"), weight: 26, minimum: 95, numeric: true)
        ], actionsWidth: LayoutMetrics.rowActionsWidth(2))
        RecordList(rows: data.snapshotOwner == vm.selected ? data.snapshots : [], error: nil, loading: vm.feed.loading,
                   header: { grid.header }) { snapshot in
            grid.row {
                HStack(spacing: Spacing.small) {
                    Glyph(name: "clock.arrow.circlepath")
                    Text(snapshot.id).font(.rowTitle).help(snapshot.id)
                    if snapshot.current { StateLabel(.init(tr("Current"), .active)).fixedSize() }
                }
                Text(Date(timeIntervalSince1970: snapshot.date), style: .date).foregroundStyle(Palette.muted)
            } commands: {
                HStack(spacing: Spacing.tight) {
                    IconButton("clock.arrow.circlepath", tr("Revert to snapshot"), subject: snapshot.id) { snapshotAction(.revert, snapshot) }
                        .disabled(vm.current?.pciAssigned == true)
                    IconButton("trash", tr("Delete snapshot"), subject: snapshot.id) { snapshotAction(.deleteSnapshot, snapshot) }
                }.frame(maxWidth: .infinity, alignment: .trailing)
            }.recordInsets().disabled(blocked || !snapshot.internalSnapshot || vm.current?.off != true)
        }
    }

    private func snapshotAction(_ op: VMAction, _ item: VMSnapshot) {
        guard let guest = vm.current, vm.feed.value?.snapshotOwner == guest.id else { return }
        var r = VMRequest(op, guest)
        r.name = item.id
        r.token = item.stamp
        submit(r)
    }

    @ViewBuilder func backups(_ data: VMInventory, guest: VMGuest?) -> some View {
        let jobs = data.jobs(for: guest)
        PanelToolbar {
            if guest != nil {
                Button(tr("All backups")) { vm.navigate(to: .backups) }.buttonStyle(.link)
            } else {
                Text(tr("All backups")).font(.groupHeading)
            }
        } trailing: {
            if let guest {
                Button(tr("Daily backup")) { vm.open(.schedule, guest: guest) }
                    .buttonStyle(ActionStyle()).disabled(blocked || !data.root || !jobs.isEmpty)
                Button(tr("Back up now")) { vm.open(.backup, guest: guest) }
                    .buttonStyle(ActionStyle(primary: true)).disabled(blocked)
            } else {
                ForEach([VMAction.schedule, .backup]) { op in
                    Menu {
                        ForEach(data.machines) { machine in
                            Button(machine.name + " · " + machine.status) {
                                vm.open(op, guest: machine)
                            }.disabled(op == .schedule && jobs.contains { $0.id == machine.id })
                        }
                    } label: {
                        HStack { Text(op.title); Image(systemName: "chevron.down").font(.detailLabel) }
                            .font(.controlLabel).padding(.horizontal, Spacing.row)
                            .frame(height: LayoutMetrics.buttonHeight).barControl()
                    }.barMenu().fixedSize()
                        .disabled(blocked || data.machines.isEmpty || (op == .schedule && !data.root))
                }
            }
        }
        if !data.root { Text(tr("Daily timers require root and systemd.")).foregroundStyle(Palette.muted) }
        if !jobs.isEmpty {
            let jobsGrid = RecordGrid(columns: [
                .init(tr("Name"), weight: 38, minimum: 116),
                .init(tr("Time"), weight: 18, minimum: 118),
                .init(tr("Path"), weight: 44, minimum: 88)
            ], actionsWidth: LayoutMetrics.rowActionSize)
            RecordList(rows: jobs, error: nil, loading: false, header: { jobsGrid.header }) { job in
                jobsGrid.row {
                    HStack(spacing: Spacing.small) {
                        Glyph(name: "calendar")
                        Text(job.name).font(.rowTitle).help(job.name)
                    }
                    Text(tr("Daily") + String(format: " %02d:00", job.hour))
                    Text(job.mount).foregroundStyle(Palette.muted).truncationMode(.middle).help(job.mount)
                } commands: {
                    IconButton("trash", tr("Remove schedule"), subject: job.name) {
                        var r = VMRequest(.unschedule, subject: job.name)
                        r.id = job.id
                        r.stamp = job.stamp
                        submit(r)
                    }.disabled(blocked)
                }.recordInsets()
            }.frame(maxHeight: 120)
        }
        let grid = RecordGrid(columns: [
            .init(tr("Name"), weight: 60, minimum: 118),
            .init(tr("Created"), weight: 26, minimum: 135, numeric: true),
            .init(tr("Size"), weight: 14, minimum: 78, numeric: true)
        ], actionsWidth: LayoutMetrics.rowActionsWidth(2))
        RecordList(rows: data.backups(for: guest), error: nil, loading: vm.feed.loading, header: { grid.header }) { item in
            grid.row {
                HStack(spacing: Spacing.small) {
                    Glyph(name: "externaldrive.badge.timemachine")
                    VStack(alignment: .leading, spacing: Spacing.tight) {
                        Text(item.name).font(.rowTitle).help(item.name)
                        Text(item.path).font(.detailText).truncationMode(.middle).foregroundStyle(Palette.muted).help(item.path)
                    }.textSelection(.enabled)
                }
                Text(Date(timeIntervalSince1970: item.date), format: .dateTime.year().month().day().hour().minute())
                    .textSelection(.enabled)
                Text(Format.bytes(item.bytes))
            } commands: {
                HStack(spacing: Spacing.tight) {
                    IconButton("arrow.uturn.backward", tr("Restore as new VM"), subject: item.name) {
                        vm.open(.restore) { r in
                            r.use(item)
                            r.name = item.name + "-restored"
                        }
                    }
                    IconButton("trash", tr("Delete backup"), subject: item.name) {
                        var r = VMRequest(.deleteBackup)
                        r.use(item)
                        submit(r)
                    }
                }.frame(maxWidth: .infinity, alignment: .trailing)
            }.recordInsets(.detail).disabled(blocked)
        }
    }
}

private extension VMRequest {
    mutating func use(_ backup: VMBackup) {
        id = backup.id
        stamp = backup.stamp
        mount = backup.mount
        mountDevice = backup.device
        subject = backup.name + " · " + backup.path
    }
}

private struct VMUpload: View {
    let connection: SSHSession
    let pool: VMPool
    @Environment(Workspace.self) private var model
    @State private var transfer: TransferRequest?
    @State private var checking = false

    var body: some View {
        Button(tr("Upload image")) {
            let panel = NSOpenPanel()
            panel.canChooseDirectories = false
            guard panel.runModal() == .OK, let file = panel.url else { return }
            guard ["iso", "qcow2", "img", "raw"].contains(file.pathExtension.lowercased()),
                  let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size > 0 else {
                model.error = tr("Select an ISO, qcow2, IMG or RAW file.")
                return
            }
            transfer = TransferRequest(source: file.path, destination: FilePath.join(pool.path, file.lastPathComponent),
                                       fromServer: false, toServer: true, expectedFileSize: UInt64(size))
        }.buttonStyle(ActionStyle())
        .disabled(checking || model.files.transfers.pending > 0)
        .alert(tr("Upload image") + "?", isPresented: .init(get: { transfer != nil }, set: { if !$0 { transfer = nil } }),
               presenting: transfer) { request in
            Button(tr("Cancel"), role: .cancel) {}
            Button(tr("Upload image")) {
                guard !model.access.locked, model.session === connection else { return }
                checking = true
                Task {
                    defer { checking = false }
                    do {
                        let data = try await VMRequest(.inventory).send(connection, as: VMInventory.self)
                        guard !model.access.locked, model.session === connection else { return }
                        guard data.writable, model.files.transfers.pending == 0,
                              let verified = data.availablePools.first(where: { $0.id == pool.id && $0.stamp == pool.stamp }),
                              verified.path == FilePath.parent(request.destination) else {
                            throw Failure(tr("The volume or storage pool changed. Check its mount and refresh."))
                        }
                        guard verified.available >= Double(request.expectedFileSize ?? 0) else {
                            throw Failure(tr("Insufficient space in this storage pool."))
                        }
                        model.files.transfers.enqueue(request, session: connection) { [weak model = model] error in
                            guard let model, model.session === connection else { return }
                            if let error { model.error = error.localizedDescription }
                            model.refreshID = UUID()
                        }
                    } catch {
                        if model.session === connection { model.error = error.localizedDescription }
                    }
                }
            }
        } message: { item in Text(connection.server.name + "\n" + item.destination) }
    }
}
