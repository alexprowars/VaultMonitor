import SwiftUI

struct VMImportSheet: View {
    let connection: SSHSession
    let vm: VMViewModel
    @Bindable var draft: VMImportDraft
    @Environment(Workspace.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var uploads: [TransferRequest] = []
    @State private var confirmUpload = false
    @State private var confirmImport = false
    @State private var checking = false

    private var data: VMInventory? { vm.feed.value }
    private var pools: [VMPool] { data?.availablePools ?? [] }
    private var source: VMPool? { pools.first(where: draft.source.matches) }
    private var target: VMPool? { pools.first(where: draft.target.matches) }
    private var busy: Bool { draft.loading || checking || draft.transfers.pending > 0 }
    private var current: Bool {
        !model.access.locked && model.session === connection && !model.changing && !vm.diskBusy &&
        vm.feed.error == nil && data?.writable == true && data?.kvm == true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.control) {
            HStack(spacing: Spacing.row) {
                Glyph(name: "square.and.arrow.down")
                VStack(alignment: .leading, spacing: 3) {
                    Text(tr("Import VM")).font(.dialogTitle)
                    Text(draft.preview?.kind ?? "VMware · VirtualBox · Proxmox").foregroundStyle(Palette.muted)
                }
                Spacer()
                if draft.loading || checking { ProgressView().controlSize(.small) }
                Text(connection.server.name).foregroundStyle(Palette.muted).lineLimit(1).truncationMode(.middle)
            }
            Hairline()
            WizardSteps(titles: [tr("Source"), tr("Resources")], current: draft.preview == nil ? 0 : 1,
                        invalid: draft.error == nil ? nil : draft.preview == nil ? 0 : 1)
            Group {
                if let info = draft.preview {
                    configuration(info)
                } else {
                    browser
                }
            }.frame(maxHeight: .infinity, alignment: .top)
            status.frame(height: 46, alignment: .leading)
            HStack(spacing: Spacing.control) {
                DraftCancel(dirty: draft.dirty)
                    .disabled(draft.transfers.pending > 0)
                Spacer()
                if draft.preview != nil {
                    Button(tr("Back")) {
                        draft.preview = nil
                        draft.error = nil
                    }.buttonStyle(ActionStyle())
                    Button(tr("Import VM")) { review() }
                        .buttonStyle(ActionStyle(primary: true)).keyboardShortcut(.defaultAction)
                        .disabled(busy || !current || target == nil || source == nil)
                } else {
                    Button(tr("Inspect export")) { draft.revision = UUID() }
                        .buttonStyle(ActionStyle(primary: true)).keyboardShortcut(.defaultAction)
                        .disabled(busy || !current || draft.source.file.isEmpty || source == nil)
                }
            }
        }
        .frame(height: LayoutMetrics.editorHeight - 2 * Spacing.sheet)
        .sheetBody(width: 650)
        .interactiveDismissDisabled(draft.transfers.pending > 0 || draft.dirty)
        .task(id: draft.revision) {
            if draft.preview == nil { await draft.load(on: connection) }
        }
        .onDisappear { draft.transfers.shutdown() }
        .alert(tr("Upload export files?"), isPresented: $confirmUpload) {
            Button(tr("Cancel"), role: .cancel) {}
            Button(tr("Upload")) { upload() }
        } message: {
            Text(draft.source.directory + "\n" + Format.bytes(uploads.reduce(0) { $0 + Double($1.expectedFileSize ?? 0) })
                 + " · " + tr("Uploaded files stay on the server after import."))
        }
        .alert(tr("Import VM") + "?", isPresented: $confirmImport) {
            Button(tr("Cancel"), role: .cancel) {}
            Button(tr("Import VM")) {
                Task {
                    do { try await model.authorize(tr("Import VM"), on: connection); start() }
                    catch { draft.error = error.localizedDescription }
                }
            }
        } message: {
            Text(confirmation)
        }
    }

    private var confirmation: String {
        var lines = [draft.source.file + " → " + draft.name, draft.target.poolPath]
        if let info = draft.preview, let target {
            lines.append(Format.bytes(info.capacity) + " · " + Format.bytes(target.available) + " " + tr("available"))
            if target.available < info.capacity {
                lines.append(tr("Virtual capacity exceeds free space. Sparse images may fit. Allow extra space for unpacking."))
            }
        }
        lines.append(tr("The new VM will be powered off. Source files are kept. Snapshots, TPM state and hardware assignments are not transferred."))
        return lines.joined(separator: "\n\n")
    }

    private var browser: some View {
        VStack(alignment: .leading, spacing: Spacing.row) {
            HStack(spacing: Spacing.control) {
                Picker(tr("Source"), selection: Binding(get: { draft.source.pool }, set: { id in
                    guard let next = pools.first(where: { $0.id == id }) else { return }
                    draft.source = VMImportLocation(next)
                    draft.navigate(next.path)
                })) {
                    ForEach(pools) { Text($0.name).tag($0.id) }
                }.vmToolbarPicker(maxWidth: 250)
                Spacer()
                Button { choose() } label: { Label(tr("Upload from Mac"), systemImage: "arrow.up") }
                    .buttonStyle(ActionStyle()).disabled(source == nil || !current)
            }
            HStack(spacing: Spacing.small) {
                IconButton("arrow.up", tr("Parent folder")) {
                    draft.navigate(FilePath.parent(draft.source.directory))
                }.disabled(draft.source.directory == draft.source.poolPath)
                Text(draft.source.directory).font(.codeDetail).lineLimit(1).truncationMode(.middle)
                    .textSelection(.enabled).help(draft.source.directory)
                Spacer(minLength: 0)
                IconButton("arrow.clockwise", tr("Refresh")) { draft.navigate(draft.source.directory) }
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(draft.files) { file in
                        Button { draft.select(file) } label: {
                            HStack(spacing: Spacing.control) {
                                Image(systemName: file.directory ? "folder.fill" : "doc")
                                    .foregroundStyle(Palette.accent).frame(width: 20)
                                Text(file.name).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                if file.directory { Image(systemName: "chevron.right").foregroundStyle(Palette.muted) }
                                else { Text(Format.bytes(file.bytes)).monospacedDigit().foregroundStyle(Palette.muted) }
                                Image(systemName: "checkmark").foregroundStyle(Palette.accent)
                                    .opacity(file.name == draft.source.file ? 1 : 0)
                            }
                            .frame(height: 34).padding(.horizontal, Spacing.row)
                            .background(file.name == draft.source.file ? Palette.selection : Color.clear)
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay {
                if draft.files.isEmpty && !draft.loading {
                    Text(tr("No exports in this folder")).foregroundStyle(Palette.muted)
                }
            }.panel()
            VStack(alignment: .leading, spacing: 3) {
                Text("VMware · OVA, OVF, VMX, VMDK     /     VirtualBox · OVA, OVF, VBOX, VDI")
                Text("Proxmox · VMA, VMA.ZST, VMA.GZ, VMA.LZO, CONF + QCOW2 / RAW")
            }.font(.detailText).foregroundStyle(Palette.muted)
        }.disabled(busy)
    }

    private func configuration(_ info: VMImportPreview) -> some View {
        VStack(alignment: .leading, spacing: Spacing.row) {
            HStack(alignment: .top, spacing: Spacing.row) {
                Field(label: tr("VM name")) { TextField("VM", text: $draft.name).formField() }
                Field(label: "vCPU") { TextField("2", text: $draft.cpu).formField() }.frame(width: 86)
                Field(label: "RAM · MiB") { TextField("2048", text: $draft.memory).formField() }.frame(width: 126)
            }
            HStack(alignment: .top, spacing: Spacing.row) {
                Field(label: tr("Destination pool")) {
                    Picker(tr("Storage"), selection: Binding(get: { draft.target.pool }, set: { id in
                        if let pool = pools.first(where: { $0.id == id }) { draft.target = VMImportLocation(pool) }
                    })) {
                        ForEach(pools) { pool in
                            Text(pool.name + " · " + Format.bytes(pool.available) + " " + tr("available")).tag(pool.id)
                        }
                    }.labelsHidden().controlSize(.large).frame(maxWidth: .infinity, alignment: .leading)
                }
                Field(label: tr("Network")) {
                    Picker(tr("Network"), selection: $draft.network) {
                        Text(tr("Disconnected")).tag("")
                        ForEach(data?.networks.filter(\.active) ?? []) { Text($0.name).tag($0.id) }
                    }.labelsHidden().controlSize(.large).frame(maxWidth: .infinity, alignment: .leading)
                }.frame(width: 86 + Spacing.row + 126)
            }
            HStack(spacing: Spacing.panel) {
                Picker(tr("Firmware"), selection: $draft.efi) {
                    Text("BIOS").tag(false)
                    Text("UEFI").tag(true)
                }.labelsHidden().panelTabStyle().fixedSize()
                Picker(tr("Disk bus"), selection: $draft.bus) {
                    Text("SATA").tag("sata").disabled(info.disks.count > 5)
                    Text("VirtIO").tag("virtio")
                }.labelsHidden().panelTabStyle().fixedSize()
                Spacer()
                Toggle("Windows", isOn: $draft.windows)
            }
            HStack {
                SectionLabel(tr("Choose the boot disk"))
                Spacer()
                if let target, info.capacity > target.available {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(Palette.amber)
                        .help(tr("Virtual capacity exceeds free space. Sparse images may fit. Allow extra space for unpacking."))
                }
                Text(Format.bytes(info.capacity) + " → QCOW2").monospacedDigit().foregroundStyle(Palette.muted)
            }
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(info.disks.indices, id: \.self) { i in
                        let disk = info.disks[i]
                        Button { draft.boot = i } label: {
                            HStack(spacing: Spacing.control) {
                                Image(systemName: draft.boot == i ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(draft.boot == i ? Palette.accent : Palette.muted)
                                Text(disk.file).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Text(disk.format.uppercased()).foregroundStyle(Palette.muted)
                                Text(Format.bytes(disk.size)).monospacedDigit().frame(minWidth: 85, alignment: .trailing)
                            }
                            .padding(.horizontal, Spacing.row).frame(height: 34)
                            .background(draft.boot == i ? Palette.selection : Color.clear).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).panel()
            Text(draft.source.file + " → " + draft.target.poolPath)
                .font(.detailText).foregroundStyle(Palette.muted).lineLimit(1).truncationMode(.middle)
        }
    }

    @ViewBuilder private var status: some View {
        if let message = draft.error {
            Text(message).foregroundStyle(Palette.red).lineLimit(3).help(message)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else if source == nil || target == nil && draft.preview != nil {
            Text(tr("The volume or storage pool changed. Check its mount and refresh.")).foregroundStyle(Palette.red)
        } else if draft.preview == nil && !draft.transfers.jobs.isEmpty {
            TransferBar(queue: draft.transfers)
        } else {
            Text(draft.preview == nil ?
                 tr("Select an archive or a configuration file. Keep its disks in the same folder. Only import trusted exports from powered-off VMs.") :
                 tr("Keep the original BIOS or UEFI mode. Choose SATA if the guest has no VirtIO drivers. Import creates a new VM with VNC and leaves it powered off."))
                .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func choose() {
        let picker = NSOpenPanel()
        picker.canChooseDirectories = false
        picker.treatsFilePackagesAsDirectories = true
        picker.allowsMultipleSelection = true
        picker.message = tr("Select an archive or select the configuration together with all of its disks.")
        guard picker.runModal() == .OK, current else { return }
        do {
            uploads = try picker.urls.map { url in
                let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
                guard info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize, size > 0,
                      VMExportFile.canUpload(url.lastPathComponent) else { throw Failure(tr("Select supported export files.")) }
                return TransferRequest(source: url.path, destination: FilePath.join(draft.source.directory, url.lastPathComponent),
                                       fromServer: false, toServer: true, expectedFileSize: UInt64(size))
            }
            confirmUpload = !uploads.isEmpty
        } catch { draft.error = error.localizedDescription }
    }

    private func upload() {
        guard current, !busy, let source else { return }
        guard uploads.reduce(0, { $0 + Double($1.expectedFileSize ?? 0) }) <= source.available else {
            draft.error = tr("Insufficient space in this storage pool.")
            return
        }
        checking = true
        draft.error = nil
        Task { [draft] in
            defer { checking = false }
            do {
                let items: [VMExportFile] = try await draft.source.query("list", on: connection)
                guard current, vm.importDraft === draft else { return }
                let names = Set(items.map(\.name))
                guard !uploads.contains(where: { names.contains($0.name) }) else {
                    throw Failure(tr("An item with this name already exists in the destination folder."))
                }
                draft.transfers.clear()
                draft.transfers.onChange = { [weak draft] in
                    guard let draft, draft.transfers.pending == 0 else { return }
                    draft.navigate(draft.source.directory)
                }
                for upload in uploads { draft.transfers.enqueue(upload, session: connection) }
            } catch { draft.error = error.localizedDescription }
        }
    }

    private func review() {
        guard let data else { return }
        do {
            _ = try draft.request(data)
            draft.error = nil
            confirmImport = true
        } catch { draft.error = error.localizedDescription }
    }

    private func start() {
        guard current, let data, let info = draft.preview else { return }
        do {
            let request = try draft.request(data)
            vm.query = ""
            vm.importJob = VMImportJob(request, count: info.disks.count, on: connection) { [weak model] in
                guard let model, model.session === connection else { return }
                model.refreshID = UUID()
            }
            dismiss()
        } catch { draft.error = error.localizedDescription }
    }
}

struct VMImportBar: View {
    let job: VMImportJob
    let clear: () -> Void

    var body: some View {
        let stage = job.progress?.stage ?? .checking
        HStack(spacing: Spacing.row) {
            Glyph(name: "square.and.arrow.down", size: 32)
            VStack(alignment: .leading, spacing: Spacing.small) {
                HStack {
                    Text(job.request.name).font(.groupHeading).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    if let index = job.progress?.index, index > 0, job.count > 1 {
                        Text("\(index) / \(job.count)").monospacedDigit().foregroundStyle(Palette.muted)
                    }
                    if job.error == nil {
                        Text(job.cancelled ? tr("Import cancelled") : stage.title)
                            .foregroundStyle(job.running ? Palette.muted : job.cancelled ? Palette.amber : Palette.green)
                    }
                }
                if let error = job.error {
                    Text(error).foregroundStyle(Palette.red).fixedSize(horizontal: false, vertical: true)
                } else if job.running {
                    if [.unpacking, .writing, .comparing].contains(stage), let percent = job.progress?.percent {
                        ProgressView(value: Double(percent), total: 100)
                    } else { ProgressView().progressViewStyle(.linear) }
                } else {
                    Text(job.request.target.poolPath).lineLimit(1).truncationMode(.middle).foregroundStyle(Palette.muted)
                }
            }
            if job.running {
                Button(tr("Cancel")) { job.cancel() }.buttonStyle(ActionStyle()).disabled(!job.cancellable)
            } else {
                IconButton("xmark", tr("Clear completed"), action: clear)
            }
        }.padding(Spacing.row).panel()
    }
}
