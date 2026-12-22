import SwiftUI

extension VMView {
    @ViewBuilder func storage(_ data: VMInventory) -> some View {
        let media = vm.section == .images
        let pool = data.availablePools.first { $0.id == vm.poolID }
        let files = data.files.filter { $0.pool == vm.poolID && vm.matches($0.name) }
        HStack(spacing: Spacing.control) {
            Button(tr("New storage pool")) { vm.open(.newPool) }
                .buttonStyle(ActionStyle(primary: !media)).disabled(blocked)
            if let pool {
                Picker(tr("Storage"), selection: $vm.poolID) {
                    ForEach(data.availablePools) { Text($0.name).tag($0.id) }
                }.vmToolbarPicker(maxWidth: 180)
                if media {
                    Spacer(minLength: 0)
                    VMUpload(connection: connection, pool: pool).disabled(blocked)
                    Button(tr("Download ISO")) { vm.isoPool = pool }
                        .buttonStyle(ActionStyle(primary: true)).disabled(blocked || vm.downloading)
                } else {
                    Button(tr("New disk")) { vm.open(.newDisk) }.buttonStyle(ActionStyle()).disabled(blocked)
                }
            }
            if !media || pool == nil {
                Spacer(minLength: 0)
                SearchBox(query: $vm.query, hint: tr("Search")).frame(maxWidth: 185)
            }
        }
        if !media && !data.pools.isEmpty {
            RecordList(rows: data.pools, error: nil, loading: false) { item in
                HStack {
                    Button {
                        if item.usable { vm.poolID = item.id }
                    } label: {
                        HStack(spacing: Spacing.row) {
                            Glyph(name: "externaldrive", color: item.id == vm.poolID ? Palette.accent : Palette.muted, size: 33)
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text(item.name).font(.headline)
                                    StateLabel(text: item.active ? tr("Running") : tr("Stopped"),
                                               color: item.active ? Palette.green : Palette.muted)
                                    if item.auto { Text(tr("Autostart")).foregroundStyle(Palette.muted) }
                                }
                                Text(item.path).foregroundStyle(Palette.muted).truncationMode(.middle).help(item.path)
                            }
                            Spacer()
                            if item.active { Text(Format.capacity(item.capacity - item.available, item.capacity)).monospacedDigit() }
                        }.lineLimit(1).contentShape(Rectangle())
                    }.buttonStyle(.plain)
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
                }.padding(Spacing.row).background(vm.poolID == item.id ? Palette.accent.opacity(0.1) : Color.clear)
            }.frame(maxHeight: 175)
        }
        if let pool {
            HStack {
                Text(pool.path).foregroundStyle(Palette.muted).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                Button(tr("Files")) {
                    model.files.remote.add(pool.path)
                    model.page = .files
                }.buttonStyle(.link)
                Spacer()
                if media { SearchBox(query: $vm.query, hint: tr("Search")).frame(maxWidth: 185) }
            }
            RecordList(rows: files, error: nil, loading: vm.feed.loading) { file in
                HStack(spacing: Spacing.row) {
                    Glyph(name: file.iso ? "opticaldisc" : "internaldrive", size: 32)
                    Text(file.name).font(.headline).lineLimit(1).truncationMode(.middle).help(file.id)
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(Format.bytes(file.bytes))
                        if !file.iso, let used = file.allocated {
                            Text(tr("On disk") + " " + Format.bytes(used)).font(.detailText).foregroundStyle(Palette.muted)
                        }
                    }.monospacedDigit().fixedSize()
                    let owner = data.machines.first { $0.disks.contains { $0.path == file.id } }
                    let attached = owner != nil
                    if attached { Text(tr("Attached")).foregroundStyle(Palette.muted) }
                    MoreMenu(subject: file.name) {
                        Button(tr("New VM")) {
                            vm.open(.create) { r in
                                r.select(file)
                                r.mode = file.iso ? "iso" : "import"
                            }
                        }.disabled((!file.iso && attached) || !data.kvm)
                        if !file.iso {
                            Button(tr("Disk tools")) {
                                let drive = owner?.disks.first { $0.path == file.id }
                                vm.diskTarget = VMDiskTarget(pool: pool, image: file.id, imageStamp: file.stamp,
                                                             guest: owner, device: drive?.device ?? "")
                            }.disabled(attached && (owner?.off != true || owner?.persistent != true))
                        }
                        if !file.iso && !attached && file.name.lowercased().hasSuffix(".qcow2") {
                            Button(tr("Expand disk")) { vm.open(.grow) { $0.select(file) } }
                        }
                        Button(tr("Move to quarantine"), role: .destructive) {
                            var r = VMRequest(.removeFile)
                            r.select(file)
                            r.select(pool)
                            submit(r)
                        }.disabled(attached)
                    }.disabled(blocked)
                }.padding(Spacing.row)
            }
            if model.files.transfers.pending > 0 || !model.files.transfers.jobs.isEmpty {
                TransferBar(queue: model.files.transfers)
            }
        } else {
            EmptyMessage(icon: "externaldrive", title: tr("Choose an active directory pool in Storage."),
                         detail: tr("Use the system disk or a mounted volume under /mnt, /media or /srv.")).panel()
        }
    }

    private func poolActions(_ pool: VMPool) -> [VMAction] {
        pool.active ? [.refreshPool, .poolAuto, .poolStop] : [.poolStart, .poolAuto, .poolRemove]
    }

    @ViewBuilder func networks(_ data: VMInventory) -> some View {
        HStack(spacing: Spacing.control) {
            Button(tr("New network")) { vm.open(.newNetwork) }.buttonStyle(ActionStyle(primary: true)).disabled(blocked)
            Spacer()
            SearchBox(query: $vm.query, hint: tr("Search")).frame(maxWidth: 225)
        }
        RecordList(rows: data.networks.filter { vm.matches($0.name + " " + $0.address + " " + $0.bridge) },
                   error: nil, loading: vm.feed.loading) { network in
            HStack(spacing: Spacing.row) {
                Glyph(name: "network")
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(network.name).font(.headline)
                        StateLabel(text: network.active ? tr("Running") : tr("Stopped"),
                                   color: network.active ? Palette.green : Palette.muted)
                        if network.auto { Text(tr("Autostart")).foregroundStyle(Palette.muted) }
                    }
                    Text([network.mode.uppercased(), network.bridge, network.address].filter { !$0.isEmpty }.joined(separator: " · "))
                    if !network.dhcp.isEmpty { Text("DHCP · " + network.dhcp).foregroundStyle(Palette.muted) }
                }.textSelection(.enabled)
                Spacer()
                Button(network.active ? tr("Stop") : tr("Start")) {
                    networkAction(network.active ? .netStop : .netStart, network)
                }.buttonStyle(ActionStyle()).disabled(blocked)
                MoreMenu(subject: network.name) {
                    Button(network.auto ? tr("Disable autostart") : tr("Enable autostart")) { networkAction(.netAuto, network) }
                    Button(tr("Delete network"), role: .destructive) { networkAction(.netRemove, network) }.disabled(network.active)
                }.disabled(blocked)
            }.padding(Spacing.row)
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
            guestPicker(data)
            Spacer()
            Button(tr("Take snapshot")) { vm.open(.snapshot, guest: vm.current) }
                .buttonStyle(ActionStyle(primary: true)).disabled(blocked || vm.current?.off != true || vm.current?.pciAssigned == true)
        }
        Text(vm.current?.pciAssigned == true ? tr("Detach PCIe devices before taking or reverting snapshots.") :
             tr("Internal snapshots require a powered-off VM with standalone qcow2 disks."))
            .foregroundStyle(Palette.muted).frame(maxWidth: .infinity, alignment: .leading)
        RecordList(rows: data.snapshotOwner == vm.selected ? data.snapshots : [], error: nil, loading: vm.feed.loading) { snapshot in
            HStack(spacing: Spacing.row) {
                Glyph(name: "clock.arrow.circlepath")
                VStack(alignment: .leading) {
                    HStack {
                        Text(snapshot.id).font(.headline)
                        if snapshot.current { StateLabel(text: tr("Current"), color: Palette.green) }
                    }
                    Text(Date(timeIntervalSince1970: snapshot.date), style: .date).foregroundStyle(Palette.muted)
                }
                Spacer()
                Button(tr("Revert to snapshot")) { snapshotAction(.revert, snapshot) }.buttonStyle(ActionStyle())
                    .disabled(vm.current?.pciAssigned == true)
                IconButton("trash", tr("Delete snapshot")) { snapshotAction(.deleteSnapshot, snapshot) }
            }.padding(Spacing.row).disabled(blocked || !snapshot.internalSnapshot || vm.current?.off != true)
        }
    }

    private func snapshotAction(_ op: VMAction, _ item: VMSnapshot) {
        guard let guest = vm.current, vm.feed.value?.snapshotOwner == guest.id else { return }
        var r = VMRequest(op, guest)
        r.name = item.id
        r.token = item.stamp
        submit(r)
    }

    @ViewBuilder func backups(_ data: VMInventory) -> some View {
        HStack(spacing: Spacing.control) {
            guestPicker(data)
            Spacer()
            Button(tr("Back up now")) { vm.open(.backup, guest: vm.current) }
                .buttonStyle(ActionStyle(primary: true)).disabled(blocked || vm.current == nil)
            Button(tr("Daily backup")) { vm.open(.schedule, guest: vm.current) }
                .buttonStyle(ActionStyle()).disabled(blocked || vm.current == nil || !data.root ||
                    data.jobs.contains(where: { $0.id == vm.selected }))
        }
        if !data.root { Text(tr("Daily timers require root and systemd.")).foregroundStyle(Palette.muted) }
        if !data.jobs.isEmpty {
            RecordList(rows: data.jobs, error: nil, loading: false) { job in
                HStack {
                    Glyph(name: "calendar", size: 30)
                    Text(job.name).bold()
                    Text(tr("Daily") + String(format: " %02d:00", job.hour))
                    Text(job.mount).foregroundStyle(Palette.muted)
                    Spacer()
                    Button(tr("Remove schedule")) {
                        var r = VMRequest(.unschedule, subject: job.name)
                        r.id = job.id
                        r.stamp = job.stamp
                        submit(r)
                    }.buttonStyle(ActionStyle(destructive: true)).disabled(blocked)
                }.padding(Spacing.row)
            }.frame(maxHeight: 120)
        }
        SectionLabel(tr("All backups")).frame(maxWidth: .infinity, alignment: .leading)
        RecordList(rows: data.backups, error: nil, loading: vm.feed.loading) { item in
            HStack(spacing: Spacing.row) {
                Glyph(name: "externaldrive.badge.timemachine")
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.name).font(.headline)
                    Text(Date(timeIntervalSince1970: item.date), format: .dateTime.year().month().day().hour().minute())
                    Text(item.path).lineLimit(1).truncationMode(.middle).foregroundStyle(Palette.muted).help(item.path)
                }.textSelection(.enabled)
                Spacer()
                Text(Format.bytes(item.bytes))
                Button(tr("Restore as new VM")) {
                    vm.open(.restore) { r in
                        r.use(item)
                        r.name = item.name + "-restored"
                    }
                }.buttonStyle(ActionStyle())
                IconButton("trash", tr("Delete backup")) {
                    var r = VMRequest(.deleteBackup)
                    r.use(item)
                    submit(r)
                }
            }.padding(Spacing.row).disabled(blocked)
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
