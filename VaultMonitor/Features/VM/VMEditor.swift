import SwiftUI

struct VMEditor: View {
    let connection: SSHSession
    @State var draft: VMRequest
    @State var inventory = Feed<VMInventory>()
    @State private var action: RemoteChange?
    @State private var submitted: VMAction?
    @State private var browsing: VMMount?
    @State private var error: String?
    @State private var warnings: [String] = []
    @State var step = 0
    @State private var resourceTab = VMResourceTab.hardware
    @Environment(Workspace.self) private var model
    @Environment(\.dismiss) private var dismiss
    private var creating: Bool { draft.usesWizard }
    private var steps: [String] { [tr("Source"), tr("Resources"), tr("Network and boot")] }
    private var data: VMInventory? { inventory.value }
    private var inspecting: Bool { draft.op == .edit && data?.resourceInfo?.editable == false }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.panel) {
            HStack(spacing: Spacing.row) {
                Glyph(name: draft.configuringTemplate || draft.op == .captureTemplate ? "square.stack.3d.up" :
                        creating ? "desktopcomputer" : "slider.horizontal.3")
                VStack(alignment: .leading, spacing: 3) {
                    Text(draft.op.title).font(.dialogTitle)
                    Text([connection.server.name, draft.subject].filter { !$0.isEmpty }.joined(separator: " · "))
                        .foregroundStyle(Palette.muted).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                if draft.op == .create, step == 0, let data { templatePicker(data) }
                if inventory.loading { ProgressView().controlSize(.small) }
            }
            if creating {
                HStack(spacing: 8) {
                    ForEach(steps.indices, id: \.self) { i in
                        Text("\(i + 1)  " + steps[i]).font(.controlLabel)
                            .foregroundStyle(step == i ? Palette.accent : Palette.muted)
                        if i < 2 { Image(systemName: "chevron.right").font(.caption).foregroundStyle(Palette.muted) }
                    }
                }
            }
            Divider()
            if let data {
                if inspecting { Notice(text: tr("Shut down the VM completely and check for a managed save image.")) }
                ScrollView {
                    VStack(alignment: .leading, spacing: Spacing.row) {
                        if step == 0 && !warnings.isEmpty { Notice(text: warnings.joined(separator: "\n")) }
                        controls(data)
                        if let warning = draft.op.warning { Notice(text: warning) }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(2)
                }.frame(height: creating ? 354 : draft.op == .edit ? 392 : 300)
                if let error { Notice(text: error) }
            } else if let error = inventory.error { Notice(text: error) }
            HStack {
                Button(inspecting ? tr("Close") : tr("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(ActionStyle())
                Spacer()
                if step == 2, draft.op == .create, !draft.diskTemplate {
                    Button(tr("Save as template")) { proceed(saveAsTemplate: true) }
                        .buttonStyle(ActionStyle()).disabled(model.changing || data?.writable != true)
                }
                if step > 0 {
                    Button(tr("Back")) { error = nil; step -= 1 }.buttonStyle(ActionStyle())
                }
                if !inspecting {
                    Button(creating && step < 2 ? tr("Next") : draft.configuringTemplate || draft.op == .edit ? tr("Save") : draft.op.title) {
                        proceed()
                    }.buttonStyle(ActionStyle(primary: true)).keyboardShortcut(.defaultAction)
                        .disabled(model.changing || data?.writable != true)
                }
            }
        }.sheetBody(width: 580)
        .modifier(ConfirmSheetAction(action: $action, connection: connection) { output in
            if draft.op == .newPool, let result = try? JSONDecoder().decode([String: String].self, from: Data(output.utf8)),
               let id = result["pool"] { model.sections.vm.poolID = id }
            if model.page == .vm && !model.access.locked {
                if submitted == .newTemplate || submitted == .editTemplate || submitted == .captureTemplate {
                    model.sections.vm.section = .templates
                    model.sections.vm.query = ""
                } else if submitted == .create && model.sections.vm.section == .templates {
                    model.sections.vm.section = .machines
                }
            }
        })
        .sheet(item: $browsing) { location in
            RemoteFolderPicker(connection: connection, folder: FolderTab(location.id), root: location.id,
                               canChoose: { location.poolDirectory($0) != nil },
                               canCreateIn: { data?.writable == true && location.canCreateFolder(in: $0) },
                               createFolder: { path in
                guard model.session === connection, !model.access.locked, data?.writable == true else {
                    throw Failure(tr("Check permissions for libvirt and the selected files."))
                }
                guard location.poolDirectory(path) == path else { throw Failure(location.pathHint) }
                guard !model.changing else { throw Failure(tr("Wait for the previous operation to finish.")) }
                var request = VMRequest(.newFolder)
                request.selectMount(location)
                request.poolPath = path
                let result = try await request.send(connection, as: [String: String].self)
                guard result["path"] == path else { throw Failure(location.pathHint) }
            }) { path in
                draft.poolPath = path
                error = nil
            }
        }
        .task {
            await inventory.poll {
                var query = VMRequest(.inventory)
                if creating { query.section = "provision" }
                else if draft.op == .edit {
                    query.section = "resources"
                    query.id = draft.id
                    query.stamp = draft.stamp
                } else if [.captureTemplate, .attach, .media, .resize, .grow].contains(draft.op) { query.section = "wizard" }
                let result = try await query.send(connection, as: VMInventory.self)
                if creating || [.captureTemplate, .restore, .clone, .newDisk, .grow].contains(draft.op) {
                    if draft.pool.isEmpty, let pool = result.availablePools.first { draft.select(pool) }
                    if !draft.pool.isEmpty && !result.availablePools.contains(where: { $0.id == draft.pool && $0.stamp == draft.poolStamp }) {
                        throw Failure(tr("The volume or storage pool changed. Check its mount and refresh."))
                    }
                }
                if creating, draft.template != nil || !draft.subject.isEmpty {
                    warnings = try draft.resolveTemplate(in: result)
                }
                if creating || draft.op == .edit {
                    guard let report = result.resourceInfo else { throw Failure(tr("The VM changed. Refresh and retry.")) }
                    draft.setResources(report)
                }
                return result
            }
        }
    }

    private func proceed(saveAsTemplate: Bool = false) {
        guard let data else { return }
        do {
            if draft.configuringTemplate || draft.op == .captureTemplate { try VMTemplate.validateName(draft.name) }
            if draft.op == .create && step == 0 {
                if draft.name.isEmpty || (!draft.diskTemplate && draft.image.isEmpty) {
                    throw Failure(draft.diskTemplate ? tr("Enter a VM name.") : tr("Enter a VM name and choose an image."))
                }
                if data.machines.contains(where: { $0.name == draft.name }) {
                    throw Failure(tr("A VM with this name already exists."))
                }
            }
            if draft.op == .edit || (creating && step > 0) {
                guard let report = data.resourceInfo else { throw Failure(tr("The VM changed. Refresh and retry.")) }
                try draft.verifyResources(report, includeNetwork: !creating || step == 2)
            }
            if creating && step < 2 { error = nil; step += 1; return }
            if creating || [.captureTemplate, .clone, .restore, .newDisk, .grow].contains(draft.op),
               let pool = data.availablePools.first(where: { $0.id == draft.pool }) { draft.select(pool) }
            if creating || [.attach, .media, .resize, .grow].contains(draft.op), !draft.image.isEmpty {
                guard let file = data.files.first(where: { $0.id == draft.image }),
                      draft.imageStamp.isEmpty || file.stamp == draft.imageStamp else {
                    throw Failure(tr("Choose an image or disk."))
                }
                draft.select(file)
            }
            if draft.op == .newPool, let location = data.mounts.first(where: { $0.id == draft.mount }),
               let path = location.poolDirectory(draft.poolPath) {
                guard !data.pools.contains(where: { $0.path == path }) else {
                    throw Failure(tr("A storage pool already uses this directory."))
                }
                guard !data.mounts.contains(where: { $0.id != location.id && $0.id != "/" &&
                    $0.id.hasPrefix(location.id == "/" ? "/" : location.id + "/") &&
                    (path == $0.id || path.hasPrefix($0.id + "/")) }) else {
                    throw Failure(tr("Choose a subfolder on the selected filesystem."))
                }
            }
            if draft.op == .migrate && draft.address.isEmpty { throw Failure(tr("Enter a destination host.")) }
            let network = data.networks.first { $0.id == draft.network && $0.active }
            if !draft.network.isEmpty && network == nil { throw Failure(tr("The VM changed. Refresh and retry.")) }
            let request = saveAsTemplate ? draft.settingsTemplate() : draft
            if request.configuringTemplate || request.op == .captureTemplate {
                guard !data.templates.contains(where: {
                    $0.pool == request.pool && $0.name.caseInsensitiveCompare(request.name) == .orderedSame &&
                        $0.reference != request.template
                }) else { throw Failure(tr("A template with this name already exists in the selected pool.")) }
            }
            action = try request.change(networkName: network?.name)
            submitted = request.op
        } catch { self.error = error.localizedDescription }
    }

    @ViewBuilder private func controls(_ data: VMInventory) -> some View {
        switch draft.op {
        case .create, .newTemplate, .editTemplate:
            if step == 0 {
                nameField
                source(data)
            } else if step == 1, let report = data.resourceInfo {
                let drives = draft.diskTemplate ? data.templates.first { $0.reference == draft.template }?.targets ?? [] :
                    [draft.windows ? "sda" : "vda"]
                VMTuningEditor(draft: $draft, tab: $resourceTab, report: report, targets: drives)
                if resourceTab == .hardware {
                    pool(data).disabled(draft.op == .editTemplate)
                    if draft.mode == "iso" { diskSize }
                    if !draft.windows { Toggle("UEFI", isOn: $draft.efi).disabled(draft.diskTemplate) }
                }
            } else {
                network(data)
                Text(draft.name + " · \(draft.cpu) vCPU · \(draft.memory) MiB").font(.headline)
                if !draft.image.isEmpty { Text(draft.image).textSelection(.enabled).lineLimit(2) }
                Text(draft.poolPath).foregroundStyle(Palette.muted)
            }
        case .captureTemplate:
            nameField
            pool(data)
            Text(tr("The source VM stays unchanged. New VMs will start with the network disconnected unless you select an adapter."))
                .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        case .edit:
            if let report = data.resourceInfo {
                VMTuningEditor(draft: $draft, tab: $resourceTab, report: report, targets: report.disks)
            }
        case .adapter: adapter(data)
        case .attach: media(data, iso: false)
        case .media: media(data, iso: true)
        case .clone, .restore:
            nameField
            pool(data)
            network(data)
        case .migrate:
            Field(label: tr("Destination SSH host")) { TextField("user@host", text: $draft.address).formField() }
        case .newPool:
            nameField
            mount(data)
            Text(tr("Missing folders will be created. The pool will start automatically. Existing files are kept."))
                .foregroundStyle(Palette.muted)
        case .newDisk: nameField; pool(data); diskSize
        case .grow, .resize:
            Text(draft.image).textSelection(.enabled)
            diskSize
        case .newNetwork:
            nameField
            Picker(tr("Mode"), selection: $draft.mode) {
                Text("NAT").tag("nat")
                Text(tr("Isolated")).tag("isolated")
                Text("Bridge").tag("bridge")
            }.pickerStyle(.segmented).onChange(of: draft.mode) {
                draft.address = draft.mode == "bridge" ? data.bridges.first ?? "" : "192.168.150.0/24"
            }
            if draft.mode == "bridge" {
                Picker(tr("Existing bridge"), selection: $draft.address) {
                    if data.bridges.isEmpty { Text(tr("No entries")).tag("") }
                    ForEach(data.bridges, id: \.self) { Text($0).tag($0) }
                }
                Text(tr("Choose a trusted Linux bridge. Host interfaces will stay unchanged."))
            } else {
                Field(label: tr("Private IPv4 subnet")) { TextField("192.168.150.0/24", text: $draft.address).formField() }
                Toggle(tr("Enable DHCP"), isOn: $draft.dhcp)
                Text(tr("Choose an unused /16–/29 subnet. The first host address is the gateway."))
            }
        case .snapshot: nameField
        case .backup, .schedule:
            mount(data)
            if draft.op == .schedule {
                Stepper(tr("Server time") + String(format: " · %02d:00", draft.hour), value: $draft.hour, in: 0...23)
                Text(VMAction.backup.warning ?? "").foregroundStyle(Palette.muted)
            }
        default: EmptyView()
        }
    }

    private func templatePicker(_ data: VMInventory) -> some View {
        Menu(tr("Templates")) {
            Button(tr("No template")) { apply(nil, data) }
            if !data.templates.isEmpty {
                Section(tr("Saved on server")) {
                    ForEach(data.templates) { item in
                        let location = data.availablePools.first { $0.id == item.pool }?.name ?? ""
                        Button(item.name + " · " + location) { apply(item, data) }
                    }
                }
            }
            Section(tr("Built-in presets")) {
                ForEach(VMTemplate.builtins) { item in Button(item.name) { apply(item, data) } }
            }
        }.fixedSize().controlSize(.large)
    }

    private func apply(_ item: VMTemplate?, _ data: VMInventory) {
        do {
            var next = item?.draft(.create, inventory: data, preferredPool: draft.pool) ?? VMRequest(.create)
            if item == nil {
                if let pool = data.availablePools.first(where: { $0.id == draft.pool }) { next.select(pool) }
                next.network = data.networks.first { $0.active && $0.name == "default" }?.id ?? ""
            }
            next.name = draft.name
            warnings = try next.resolveTemplate(in: data)
            if let report = data.resourceInfo { next.setResources(report) }
            resourceTab = .hardware
            draft = next
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    @ViewBuilder private func source(_ data: VMInventory) -> some View {
        if draft.diskTemplate {
            if let item = data.templates.first(where: { $0.reference == draft.template }) {
                HStack(spacing: Spacing.row) {
                    Glyph(name: "externaldrive.fill", color: Palette.purple)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(item.name).font(.headline)
                        Text(item.source + " · " + Format.bytes(item.bytes) + " · " + (item.windows ? "Windows" : "Linux"))
                            .foregroundStyle(Palette.muted)
                    }
                    Spacer()
                }.padding(Spacing.row).panel()
            }
            if draft.op == .create { Notice(text: VMTemplate.identityWarning) }
            else { Text(tr("Only the template settings will change.")).foregroundStyle(Palette.muted) }
        } else {
            choice(tr("Source")) {
                Picker(tr("Source"), selection: Binding(get: { draft.mode }, set: { mode in
                    guard mode != draft.mode else { return }
                    draft.mode = mode
                    draft.installGuestAgent = false
                    draft.clearImage()
                    draft.key = ""
                    if mode == "cloud" { draft.windows = false }
                })) {
                    Text(tr("Installer ISO")).tag("iso")
                    Text(tr("Import disk")).tag("import")
                    Text("Cloud-init").tag("cloud")
                }.pickerStyle(.segmented)
            }
            media(data, iso: draft.mode == "iso")
            if draft.mode == "cloud" {
                Field(label: tr("Linux user")) { TextField("debian", text: $draft.user).formField() }
                Toggle(tr("Install QEMU Guest Agent on first boot"), isOn: $draft.installGuestAgent)
                    .help(tr("Requires internet access to the guest distribution’s package repositories."))
                if draft.configuringTemplate {
                    Text(tr("Enter an SSH public key each time you create a VM.")).foregroundStyle(Palette.muted)
                } else {
                    Field(label: tr("SSH public key")) { TextField("ssh-ed25519 …", text: $draft.key).formField() }
                    Text(tr("Use a trusted cloud image. The new user gets passwordless sudo.")).foregroundStyle(Palette.muted)
                }
            } else {
                choice(tr("Guest OS")) {
                    Picker(tr("Guest OS"), selection: Binding(get: { draft.windows }, set: { windows in
                        draft.windows = windows
                        if windows {
                            draft.memory = max(4096, draft.memory)
                            draft.size = max(64, draft.size)
                        }
                    })) {
                        Text("Linux").tag(false)
                        Text("Windows · UEFI + TPM 2.0").tag(true)
                    }
                }
            }
            if draft.configuringTemplate {
                Text(tr("The template stores a reference to the selected image. You can also choose the image when creating a VM."))
                    .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            } else if draft.mode != "cloud" {
                Text(tr("Only use trusted images. Imported disks are copied into a new qcow2 file.")).foregroundStyle(Palette.muted)
            }
        }
    }

    private var nameField: some View {
        let label = draft.configuringTemplate || draft.op == .captureTemplate ? tr("Template name") : tr("Name")
        return Field(label: label) { TextField(label, text: $draft.name).formField() }
    }

    private var diskSize: some View {
        Field(label: tr("Disk capacity") + " · GiB") { TextField("32", value: $draft.size, format: .number.grouping(.never)).formField() }
    }

    @ViewBuilder private func mount(_ data: VMInventory) -> some View {
        Picker(tr("Filesystem"), selection: Binding(get: { draft.mount }, set: { id in
            draft.selectMount(data.mounts.first { $0.id == id })
            error = nil
        })) {
            Text(tr("Choose a mounted filesystem.")).tag("")
            ForEach(data.mounts) { location in
                Text(location.id + " · " + Format.bytes(location.available) + " " + tr("available")).tag(location.id)
            }
        }
        if let location = data.mounts.first(where: { $0.id == draft.mount }) {
            if draft.op == .newPool {
                HStack(alignment: .bottom, spacing: Spacing.control) {
                    Field(label: tr("Server directory")) {
                        TextField(location.imageDir, text: $draft.poolPath).formField()
                            .onChange(of: draft.poolPath) { error = nil }
                    }
                    IconButton("folder", tr("Choose directory")) { browsing = location }.barControl()
                    IconButton("arrow.counterclockwise", tr("Use default path")) {
                        draft.poolPath = location.imageDir
                    }.barControl().disabled(draft.poolPath == location.imageDir)
                }
                if location.id == "/" || location.poolDirectory(draft.poolPath) == nil {
                    Text(location.pathHint).foregroundStyle(Palette.muted)
                } else if let path = location.poolDirectory(draft.poolPath), path != draft.poolPath {
                    Text(path).textSelection(.enabled).font(.codeText)
                }
            } else {
                Text(location.backupDir).textSelection(.enabled).font(.codeText)
            }
        }
    }

    private func choice<Content: View>(_ label: String, width: CGFloat = 88,
                                       @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: Spacing.control) {
            Text(label).font(.controlLabel).foregroundStyle(Palette.muted)
                .frame(width: width, alignment: .leading)
            content().labelsHidden().controlSize(.large).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private func pool(_ data: VMInventory) -> some View {
        if data.availablePools.isEmpty { Notice(text: tr("Choose an active directory pool in Storage.")) }
        else {
            choice(tr("Storage")) {
                Picker(tr("Storage"), selection: $draft.pool) {
                    ForEach(data.availablePools) { p in
                        Text(p.name + " · " + p.path + " · " + Format.bytes(p.available)).tag(p.id)
                    }
                }.onChange(of: draft.pool) { if let p = data.availablePools.first(where: { $0.id == draft.pool }) { draft.select(p) } }
            }
        }
    }

    @ViewBuilder private func media(_ data: VMInventory, iso: Bool) -> some View {
        let options = data.files.filter { file in
            file.iso == iso && (iso || !data.machines.contains { $0.disks.contains { $0.path == file.id } })
        }
        let label = iso ? "ISO" : "qcow2 / RAW"
        choice(label) {
            Picker(label, selection: Binding(get: { draft.image }, set: { id in
                if let file = options.first(where: { $0.id == id }) { draft.select(file) }
                else { draft.clearImage() }
            })) {
                Text(draft.op == .media ? tr("Eject") : draft.configuringTemplate ? tr("Choose when creating the VM") : tr("Choose an image or disk.")).tag("")
                ForEach(options) { file in Text(file.id).tag(file.id) }
            }.truncationMode(.middle).help(draft.image)
        }
        if options.isEmpty && draft.op != .media && !draft.configuringTemplate { Notice(text: tr("Upload a compatible file in Images first.")) }
    }

    private func adapter(_ data: VMInventory) -> some View {
        choice(tr("Network"), width: 140) {
            Picker(tr("Network"), selection: $draft.network) {
                Text(tr("No network adapter")).tag("")
                ForEach(data.networks.filter(\.active)) { n in Text(n.name + " · " + n.mode.uppercased()).tag(n.id) }
            }
        }
    }

    @ViewBuilder private func network(_ data: VMInventory) -> some View {
        adapter(data)
        if creating, let report = data.resourceInfo, let adapter = data.networks.first(where: { $0.id == draft.network }) {
            VMNetworkLimits(values: $draft.tuning.nics, names: [adapter.name], report: report)
        }
        choice(tr("Graphical console"), width: 140) {
            Picker(tr("Graphical console"), selection: $draft.graphics) {
                Text("VNC").tag("vnc")
                Text("SPICE").tag("spice")
            }
        }
        if creating {
            Toggle("VirtIO-GPU", isOn: $draft.virtioVideo)
            if draft.virtioVideo {
                Text(tr("Dynamic resolution requires support from QEMU and the guest graphics driver."))
                    .foregroundStyle(Palette.muted)
            }
        }
        if draft.graphics == "vnc", data.supportsClipboard == true {
            Toggle(tr("VNC clipboard"), isOn: $draft.vncClipboard)
            if draft.vncClipboard {
                Text(tr("Requires a guest desktop with the SPICE agent. On Debian or Ubuntu, install spice-vdagent inside the VM."))
                    .foregroundStyle(Palette.muted)
            }
        }
        if !draft.configuringTemplate { Toggle(tr("Start after creation"), isOn: $draft.start) }
        Text(tr("Graphics listen on the server loopback interface. Local server users may reach the console."))
            .foregroundStyle(Palette.muted)
    }
}
