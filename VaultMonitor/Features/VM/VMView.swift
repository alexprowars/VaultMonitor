import SwiftUI
import SwiftData

extension View {
    /// Keep a short menu against the same leading edge as its neighbouring rows.
    func vmToolbarPicker(maxWidth: CGFloat) -> some View {
        pickerStyle(.menu).labelsHidden().controlSize(.large).lineLimit(1)
            .frame(maxWidth: maxWidth, minHeight: LayoutMetrics.buttonHeight, alignment: .leading)
            .fixedSize(horizontal: true, vertical: false)
    }
}

struct VMView: View {
    let connection: SSHSession
    @Bindable var vm: VMViewModel
    @Environment(Workspace.self) var model
    @Environment(\.modelContext) private var context
    private var software: ServerSoftware? { model.sections.inventory }
    private var pollID: String {
        vm.section.rawValue + (vm.section == .snapshots ? vm.selected : "") + model.refreshID.uuidString
    }

    var body: some View {
        if model.sections.checkingSoftware {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let software, !software.hasVMRuntime, !software.supportsKVM {
            EmptyMessage(icon: "cpu", title: tr("KVM is unavailable"),
                         detail: tr("Automatic installation requires an x86-64 host with Intel VT-x or AMD-V. Check the firmware or nested virtualization settings.")).panel()
        } else if let software, !software.hasVMRuntime, let plan = software.plan(for: .kvm) {
            SoftwareOffer(plan: plan)
        } else {
            panel
                .task(id: pollID) { await vm.poll(connection, revision: model.refreshID) }
                .onChange(of: vm.section) {
                    model.sectionRequests.cancel()
                    model.inspection = nil
                    model.inspectorVisible = false
                    vm.query = ""
                }
                .sheet(item: $vm.editor) { draft in
                    VMEditor(connection: connection, draft: draft)
                }
                .sheet(item: $vm.console) { machine in
                    VMConsoleSheet(machine: machine, connection: connection)
                }
                .sheet(item: $vm.isoPool) { pool in
                    if vm.section == .agent {
                        ISOChooser(connection: connection, vm: vm, pool: pool, source: .url,
                                   link: VMGuestAgentInfo.virtioISO, customName: "virtio-win.iso")
                    } else {
                        ISOChooser(connection: connection, vm: vm, pool: pool)
                    }
                }
                .sheet(item: $vm.diskTarget) { target in
                    VMDiskTools(connection: connection, vm: vm, target: target)
                }
                .sheet(item: $vm.importDraft) { draft in
                    VMImportSheet(connection: connection, vm: vm, draft: draft)
                }
                .sheet(item: $vm.shareEditor) { draft in
                    VMShareEditor(connection: connection, draft: draft)
                }
        }
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: Spacing.row) {
            HStack(spacing: Spacing.control) {
                ViewThatFits(in: .horizontal) {
                    picker.panelTabStyle().fixedSize()
                    picker.vmToolbarPicker(maxWidth: 200)
                }
                Spacer(minLength: 0)
                if model.changing { ProgressView().controlSize(.small) }
                if let plan = software?.plan(for: .kvm) {
                    InstallSoftwareButton(plan: plan, label: tr("VM tools"))
                }
            }
            if [.images, .storage, .agent].contains(vm.section), let download = vm.isoDownload {
                ISODownloadBar(download: download) { vm.isoDownload = nil }
            }
            if let job = vm.diskJob {
                VMDiskJobBar(job: job) { vm.diskJob = nil }
            }
            if let job = vm.importJob {
                VMImportBar(job: job) { vm.importJob = nil }
            }
            if let error = vm.feed.error {
                Notice(text: error)
                Button(tr("Refresh")) { model.refreshID = UUID() }.buttonStyle(ActionStyle())
                Spacer()
            } else if let data = vm.feed.value {
                if !data.writable { Notice(text: tr("Read-only libvirt connection. Check SSH account permissions to manage VMs.")) }
                if !data.kvm { Notice(text: tr("KVM acceleration was not detected. Check /dev/kvm and the QEMU driver.")) }
                switch vm.section {
                case .machines: machines(data)
                case .monitoring:
                    HStack { guestPicker(data); Spacer() }
                    if let guest = vm.current {
                        GuestMonitoring(connection: connection, guest: guest, points: vm.history[guest.id] ?? [])
                            .id(guest.id)
                    } else { PanelMessage(message: tr("No virtual machines")) }
                case .images, .storage: storage(data)
                case .shares: sharedFolders(data)
                case .usb: usbDevices(data)
                case .pci: pciDevices(data)
                case .agent:
                    HStack(spacing: Spacing.control) {
                        guestPicker(data)
                        Spacer()
                        if let guest = vm.current { power(guest) }
                        IconButton("arrow.clockwise", tr("Refresh")) { model.refreshID = UUID() }
                            .barControl().disabled(vm.feed.loading)
                    }
                    if let guest = vm.current {
                        VMGuestAgentView(connection: connection, vm: vm, data: data, guest: guest, blocked: blocked)
                            .id(guest.id)
                    } else { PanelMessage(message: tr("No virtual machines")) }
                case .templates: templates(data)
                case .networks: networks(data)
                case .snapshots: snapshots(data)
                case .backups: backups(data)
                case .console: console(data)
                }
            } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
    }

    private var picker: some View {
        Picker(tr("Category"), selection: $vm.section) {
            ForEach(VMSection.allCases) { Text($0.title).tag($0) }
        }
    }

    var blocked: Bool { model.changing || vm.diskBusy || vm.feed.value?.writable != true || vm.feed.error != nil }

    func submit(_ request: VMRequest) {
        model.propose { try request.change() }
    }

    func guestPicker(_ data: VMInventory) -> some View {
        Picker(tr("Virtual machine"), selection: $vm.selected) {
            if data.machines.isEmpty { Text(tr("No entries")).tag("") }
            ForEach(data.machines) { Text($0.name + " · " + $0.status).tag($0.id) }
        }.vmToolbarPicker(maxWidth: 250)
    }

    @ViewBuilder private func machines(_ data: VMInventory) -> some View {
        HStack(spacing: Spacing.control) {
            Button { vm.open(.create) } label: { Label(tr("New VM"), systemImage: "plus") }
                .buttonStyle(ActionStyle(primary: true)).disabled(blocked || !data.kvm)
            Button {
                if let pool = data.availablePools.first(where: { $0.id == vm.poolID }) ?? data.availablePools.first {
                    vm.importDraft = VMImportDraft(pool: pool)
                }
            } label: { Label(tr("Import VM"), systemImage: "square.and.arrow.down") }
                .buttonStyle(ActionStyle()).fixedSize()
                .disabled(blocked || !data.kvm || data.availablePools.isEmpty)
                .help(data.availablePools.isEmpty ? tr("Choose an active directory pool in Storage.") :
                        "VMware · VirtualBox · Proxmox")
            SearchBox(query: $vm.query, hint: tr("Search")).frame(maxWidth: 255)
            Spacer()
            Text(tr("\(String(data.machines.filter(\.running).count)) of \(String(data.machines.count)) running"))
                .foregroundStyle(Palette.muted).monospacedDigit()
        }
        if data.machines.isEmpty && !vm.feed.loading {
            VStack(spacing: Spacing.control) {
                EmptyMessage(icon: "desktopcomputer", title: tr("No virtual machines"),
                             detail: tr("Choose a storage pool, upload an ISO or cloud image, then create your first VM."))
                HStack {
                    Button(tr("Storage")) { vm.section = .storage }.buttonStyle(ActionStyle())
                    Button(tr("Images")) { vm.section = .images }.buttonStyle(ActionStyle())
                }.padding(.bottom, Spacing.sheet)
            }.panel()
        } else {
            RecordList(rows: data.machines.filter { vm.matches($0.name + " " + $0.status) },
                       error: nil, loading: vm.feed.loading) { guest in
                HStack(spacing: Spacing.control) {
                    Button {
                        vm.selected = guest.id
                        model.inspect(.guest(guest.id))
                    } label: {
                        HStack(spacing: Spacing.row) {
                            Glyph(name: "desktopcomputer", size: 35)
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text(guest.name).font(.headline).help(guest.name)
                                    StateLabel(text: guest.status, color: guest.running ? Palette.green :
                                                guest.active ? Palette.amber : Palette.muted).font(.detailText)
                                }
                                Text(guest.allocation + (guest.auto ? " · " + tr("Autostart") : ""))
                                    .foregroundStyle(Palette.muted)
                            }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                            if guest.active {
                                VMPlots(points: vm.history[guest.id] ?? [], expanded: false)
                                    .frame(minWidth: 140, idealWidth: 190, maxWidth: 235)
                            }
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    power(guest)
                    VMSSHButton(guest: guest)
                    IconButton("chart.xyaxis.line", tr("Monitoring")) { vm.selected = guest.id; vm.section = .monitoring }
                    IconButton("display", tr("Console")) { vm.selected = guest.id; vm.section = .console }
                    MoreMenu(subject: guest.name) { guestMenu(guest) }.disabled(blocked || !guest.persistent)
                }
                .padding(Spacing.row)
                .background(model.inspectorVisible && model.inspection?.id == "vm-" + guest.id ?
                            Palette.accent.opacity(0.13) : Color.clear)
            }
        }
    }

    private func power(_ guest: VMGuest) -> some View {
        HStack(spacing: 1) {
            ForEach(guest.power) { op in
                IconButton(op.symbol, op.title) { submit(VMRequest(op, guest)) }
            }
        }.disabled(blocked)
    }

    @ViewBuilder private func guestMenu(_ guest: VMGuest) -> some View {
        Button(guest.auto ? tr("Disable autostart") : tr("Enable autostart")) { submit(VMRequest(.auto, guest)) }
            .disabled(!guest.auto && guest.pciManaged == true)
        Button(tr("VM resources")) { vm.open(.edit, guest: guest) }.disabled(!guest.persistent)
        Button(tr("Shared folders")) { vm.selected = guest.id; vm.section = .shares }
        Button(tr("USB devices")) { vm.selected = guest.id; vm.section = .usb }
        Button("GPU / PCIe") { vm.selected = guest.id; vm.section = .pci }
        Button("QEMU Guest Agent") { vm.selected = guest.id; vm.section = .agent }
        Button(tr("Guest SSH settings")) { model.guestSSH.edit(guest, in: model) }
            .disabled(model.guestSSH.connecting != nil)
        Button(tr("Network adapter")) { vm.open(.adapter, guest: guest) }.disabled(!guest.off || guest.networks.count > 1)
        if let enabled = guest.vncClipboard, vm.feed.value?.supportsClipboard == true {
            Button(enabled ? tr("Disable VNC clipboard") : tr("Enable VNC clipboard")) {
                submit(VMRequest(.clipboard, guest))
            }.disabled(!guest.off)
        }
        Button(tr("Clone VM")) { vm.open(.clone, guest: guest) }.disabled(!guest.off)
        Button(tr("Save VM as template")) { vm.open(.captureTemplate, guest: guest) }.disabled(!guest.off)
        if guest.running {
            Button(tr("Reclaim space with TRIM")) { submit(VMRequest(.trim, guest)) }
        }
        Menu(tr("Disks")) {
            Button(tr("Attach disk")) { vm.open(.attach, guest: guest) }
            ForEach(guest.disks) { drive in
                Menu(drive.device + " · " + (drive.path as NSString).lastPathComponent) {
                    if drive.kind == "cdrom" {
                        Button(tr("Change CD/DVD")) { vm.open(.media, guest: guest) { $0.device = drive.device } }
                    } else if drive.kind == "disk" {
                        if let enabled = drive.discard {
                            Button(tr("Disk tools")) {
                                let parent = (drive.path as NSString).deletingLastPathComponent
                                guard let pool = vm.feed.value?.availablePools.first(where: { $0.path == parent }) else {
                                    model.error = tr("This disk must be in an active directory pool.")
                                    return
                                }
                                vm.diskTarget = VMDiskTarget(pool: pool, image: drive.path, guest: guest, device: drive.device)
                            }
                            Button(enabled ? tr("Disable TRIM") : tr("Enable TRIM")) {
                                var r = VMRequest(.discard, guest)
                                r.device = drive.device
                                r.image = drive.path
                                r.mode = enabled ? "ignore" : "unmap"
                                submit(r)
                            }
                        }
                        Button(tr("Expand disk")) {
                            vm.open(.resize, guest: guest) { $0.device = drive.device; $0.image = drive.path }
                        }
                        Button(tr("Detach disk")) {
                            var r = VMRequest(.detach, guest)
                            r.device = drive.device
                            r.image = drive.path
                            submit(r)
                        }.disabled(guest.disks.filter { $0.kind == "disk" }.count < 2)
                    }
                }
            }
        }.disabled(!guest.off)
        Button(tr("Snapshots")) { vm.selected = guest.id; vm.section = .snapshots }
        Button(tr("Backups")) { vm.selected = guest.id; vm.section = .backups }
        Button(tr("Live migration")) { vm.open(.migrate, guest: guest) }
            .disabled(!guest.running || guest.auto || guest.shares?.isEmpty == false || guest.usesUSB || guest.pciAssigned == true)
        Divider()
        if guest.active {
            Button(tr("Force power off"), role: .destructive) { submit(VMRequest(.forceOff, guest)) }
        } else {
            Button(tr("Remove VM definition"), role: .destructive) { submit(VMRequest(.undefine, guest)) }
        }
    }

    @ViewBuilder private func console(_ data: VMInventory) -> some View {
        HStack(spacing: Spacing.control) { guestPicker(data); Spacer() }
        if let guest = vm.current {
            ScrollView {
                consolePanel(guest, data: data)
            }
        } else { PanelMessage(message: tr("No virtual machines")) }
    }

    private func consolePanel(_ guest: VMGuest, data: VMInventory) -> some View {
        VStack(alignment: .leading, spacing: Spacing.panel) {
            HStack {
                Glyph(name: "desktopcomputer")
                Text(guest.name).font(.dialogTitle)
                StateLabel(text: guest.status, color: guest.running ? Palette.green : Palette.muted)
                Spacer()
                power(guest)
            }
            Divider()
            VMSSHRow(guest: guest, connection: connection)
            Divider()
            HStack {
                Glyph(name: "cable.connector")
                VStack(alignment: .leading) {
                    Text(tr("Serial console")).font(.headline)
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
                    Text(tr("Graphical console")).font(.headline)
                    Text(guest.display.map { $0.kind.uppercased() + " · SSH" } ??
                         tr("No local VNC or SPICE display is available.")).foregroundStyle(Palette.muted)
                }
                Spacer()
                Button(tr("Open tunnel")) { vm.console = guest }
                    .buttonStyle(ActionStyle(primary: guest.display?.kind != "vnc"))
                    .disabled(guest.display == nil || blocked)
                if guest.display?.kind == "vnc" {
                    Button(tr("Open VNC")) {
                        guard !model.access.locked, model.session === connection else { return }
                        vm.openVNC(guest, on: connection, files: .init(ssh: model.guestSSH, container: context.container))
                    }.buttonStyle(ActionStyle(primary: true)).disabled(!guest.active || blocked)
                }
            }
            if let video = guest.videoModel {
                Divider()
                HStack {
                    Glyph(name: "rectangle.connected.to.line.below")
                    VStack(alignment: .leading) {
                        Text(video == "virtio" ? "VirtIO-GPU" : "VGA").font(.headline)
                        Text(video == "virtio" ? tr("Dynamic resolution requires support from QEMU and the guest graphics driver.") :
                             guest.off ? tr("For dynamic resolution, choose VirtIO-GPU and install a compatible driver in the VM.") :
                             tr("Shut down the VM to switch to VirtIO-GPU for dynamic resolution."))
                            .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Button(video == "virtio" ? tr("Use VGA") : tr("Use VirtIO-GPU")) {
                        submit(VMRequest(.video, guest))
                    }.buttonStyle(ActionStyle()).disabled(!guest.off || !guest.persistent || blocked)
                }
            }
            if let enabled = guest.vncClipboard, data.supportsClipboard == true {
                Divider()
                HStack {
                    Glyph(name: "clipboard")
                    VStack(alignment: .leading) {
                        Text(tr("VNC clipboard")).font(.headline)
                        Text(!guest.off && !enabled ? tr("Shut down the VM to enable clipboard sharing.") :
                             tr("Requires a guest desktop with the SPICE agent. On Debian or Ubuntu, install spice-vdagent inside the VM."))
                            .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Button(enabled ? tr("Disable") : tr("Enable")) {
                        submit(VMRequest(.clipboard, guest))
                    }.buttonStyle(ActionStyle()).disabled(!guest.off || !guest.persistent || blocked)
                }
            }
        }.padding(Spacing.section).panel()
    }
}

extension VMAction {
    var symbol: String {
        switch self {
        case .start, .resume: "play.fill"
        case .pause: "pause.fill"
        case .reboot: "arrow.clockwise"
        case .shutdown: "power"
        default: "ellipsis"
        }
    }
}

struct VMPlots: View {
    let points: [VMPoint]
    let expanded: Bool
    var body: some View {
        VStack(spacing: Spacing.control) {
            HStack(spacing: Spacing.row) {
                plot("CPU", \.cpu, Format.percent(points.last?.cpu))
                plot("RSS", \.memory, (points.last?.memory).map(Format.bytes) ?? "—")
            }
            if expanded {
                HStack(spacing: Spacing.row) {
                    plot(tr("Disk"), \.disk, Format.rate(points.last?.disk))
                    plot(tr("Network"), \.net, Format.rate(points.last?.net))
                }
            }
        }.help(tr("CPU per allocated vCPU, host resident memory, combined read/write and network rates."))
    }

    private func plot(_ label: String, _ path: KeyPath<VMPoint, Double?>, _ value: String) -> some View {
        VStack(spacing: 4) {
            HStack(spacing: 3) {
                Text(label).foregroundStyle(Palette.muted)
                Spacer(minLength: 0)
                Text(value).monospacedDigit()
            }.font(.detailText).lineLimit(1)
            Sparkline(values: points.compactMap { $0[keyPath: path] }, cpu: label == "CPU")
                .frame(height: expanded ? 36 : 24)
                .overlay(alignment: .bottom) { Palette.grid.frame(height: 1) }
        }
    }
}
