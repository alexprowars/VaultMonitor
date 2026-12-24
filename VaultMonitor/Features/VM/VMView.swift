import SwiftUI
import SwiftData

extension View {
    func vmToolbarPicker(maxWidth: CGFloat) -> some View {
        pickerStyle(.menu).labelsHidden().controlSize(.large).lineLimit(1)
            .fittedPicker(maxWidth: maxWidth, minHeight: LayoutMetrics.buttonHeight)
    }
}

struct VMView: View {
    let connection: SSHSession
    @Bindable var vm: VMViewModel
    @Environment(Workspace.self) var model
    @Environment(\.modelContext) var context
    @State private var previousInspector: String?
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
                .confirmDiscard(vm.navigation)
                .onChange(of: vm.section) { old, new in
                    model.sectionRequests.cancel()
                    if old == .machines { previousInspector = inspectedGuest }
                    model.inspection = nil
                    model.inspectorVisible = false
                    if new == .machines, old.guestTab != nil, let id = previousInspector,
                       vm.feed.value?.machines.contains(where: { $0.id == id }) == true {
                        model.inspect(.guest(id))
                    }
                }
                .onChange(of: vm.selected) {
                    if vm.section.guestTab != nil, inspectedGuest != nil, let guest = vm.current {
                        model.inspect(.guest(guest.id))
                    }
                }
                .sheet(item: $vm.editor) { draft in
                    VMEditor(connection: connection, draft: draft, resourceTab: draft.op == .edit ? vm.resourceTab : .hardware)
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
            if let tab = vm.section.guestTab {
                guestHeader(tab)
            } else {
                hostHeader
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
                if let tab = vm.section.guestTab {
                    if let guest = vm.current {
                        guestPage(tab, guest, data).id(guest.id)
                    } else if vm.section == .pci && vm.selected.isEmpty {
                        pciDevices(data)
                    } else {
                        EmptyMessage(icon: "desktopcomputer", title: tr("This VM is no longer available."),
                                     detail: tr("Select another virtual machine or return to Machines.")).panel()
                    }
                } else {
                    switch vm.section {
                    case .machines: machines(data)
                    case .images, .storage: storage(data)
                    case .templates: VMTemplatesView(vm: vm, data: data, blocked: blocked, submit: submit)
                    case .networks: networks(data)
                    case .backups: backups(data, guest: nil)
                    default: EmptyView()
                    }
                }
            } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
    }

    private var hostHeader: some View {
        PanelToolbar {
            PanelTabs(.primary, selection: Binding(get: { vm.section == .images ? .storage : vm.section },
                                                    set: { vm.navigate(to: $0) }),
                      values: VMSection.hostTabs) { $0.title }
                .fixedSize(horizontal: true, vertical: false)
        } trailing: {
            if model.changing { ProgressView().controlSize(.small) }
            if vm.section != .machines || vm.feed.value == nil || vm.feed.error != nil,
               let plan = software?.plan(for: .kvm) {
                InstallSoftwareButton(plan: plan, label: tr("VM tools")).fixedSize()
            }
            if vm.feed.value != nil, vm.feed.error == nil,
               [.machines, .storage, .images, .networks].contains(vm.section) {
                SearchBox(query: $vm.query, hint: tr("Search")).frame(minWidth: 180, maxWidth: 255)
            }
        }
    }

    var blocked: Bool { connection.profile.readOnly || model.changing || vm.diskBusy || vm.feed.value?.writable != true || vm.feed.error != nil }

    func submit(_ request: VMRequest) {
        model.propose { try vm.rowChange(request) }
    }

    func inspect(_ guest: VMGuest) {
        vm.selected = guest.id
        model.inspect(.guest(guest.id))
    }

    private var inspectedGuest: String? {
        guard model.inspectorVisible, case .guest(let id) = model.inspection else { return nil }
        return id
    }

    @ViewBuilder private func machines(_ data: VMInventory) -> some View {
        PanelToolbar {
            Text(tr("\(String(data.machines.filter(\.running).count)) of \(String(data.machines.count)) running"))
                .foregroundStyle(Palette.muted).monospacedDigit().fixedSize()
            if let plan = software?.plan(for: .kvm) {
                InstallSoftwareButton(plan: plan, label: tr("VM tools")).fixedSize()
            }
        } trailing: {
            Button {
                if let pool = data.availablePools.first(where: { $0.id == vm.poolID }) ?? data.availablePools.first {
                    vm.importDraft = VMImportDraft(pool: pool)
                }
            } label: { Label(tr("Import VM"), systemImage: "square.and.arrow.down") }
                .buttonStyle(ActionStyle()).fixedSize()
                .disabled(blocked || !data.kvm || data.availablePools.isEmpty)
                .help(data.availablePools.isEmpty ? tr("Choose an active directory pool in Storage.") :
                        "VMware · VirtualBox · Proxmox")
            CreateButton(tr("New VM")) { vm.open(.create) }.disabled(blocked || !data.kvm)
        }
        if data.machines.isEmpty && !vm.feed.loading {
            VStack(spacing: Spacing.control) {
                EmptyMessage(icon: "desktopcomputer", title: tr("No virtual machines"),
                             detail: tr("Choose a storage pool, upload an ISO or cloud image, then create your first VM."))
                HStack {
                    Button(tr("Storage")) { vm.navigate(to: .storage) }.buttonStyle(ActionStyle())
                    Button(tr("Images and disks")) { vm.navigate(to: .images) }.buttonStyle(ActionStyle())
                    Button("GPU / PCIe") { vm.navigate(to: .pci) }.buttonStyle(ActionStyle())
                }.padding(.bottom, Spacing.sheet)
            }.panel()
        } else {
            let grid = RecordGrid(columns: [
                .init(tr("Name"), weight: 50, minimum: 170),
                .init(tr("Status"), weight: 14, minimum: 100),
                .init(tr("Monitoring"), weight: 36, minimum: 146)
            ], actionsWidth: LayoutMetrics.rowActionsWidth(5) + 32)
            RecordList(rows: data.machines.filter { vm.matches($0.name + " " + $0.status) },
                       error: nil, loading: vm.feed.loading, filtered: !vm.query.isEmpty,
                       selected: inspectedGuest, rowStyle: .detail, position: vm.machinePosition,
                       header: { grid.header }) { guest in
                grid.row {
                    HStack(spacing: Spacing.small) {
                        Glyph(name: "desktopcomputer")
                        VStack(alignment: .leading, spacing: Spacing.tight) {
                            HStack(spacing: Spacing.tight) {
                                Text(guest.name).font(.rowTitle).help(guest.name)
                                Image(systemName: "chevron.right").font(.detailLabel).foregroundStyle(Palette.muted)
                            }
                            let allocation = guest.allocation + (guest.auto ? " · " + tr("Autostart") : "")
                            ViewThatFits(in: .horizontal) {
                                Text(allocation).fixedSize()
                                HStack(spacing: Spacing.tight) {
                                    Text(guest.allocation)
                                    if guest.auto { Image(systemName: "power.circle") }
                                }
                            }.font(.detailText).foregroundStyle(Palette.muted).help(allocation)
                        }
                    }
                    .recordLink { vm.navigate(to: .monitoring, guestID: guest.id) }
                    .accessibilityLabel(tr("Open VM") + " · " + guest.name)
                    StateLabel(guest.displayStatus)
                        .recordLink { inspect(guest) }
                        .help(tr("Show Inspector") + " · " + guest.name)
                    Group {
                        if guest.active {
                            VMPlots(points: vm.history[guest.id] ?? [], expanded: false).frame(maxWidth: 235)
                        } else { Text("—").foregroundStyle(Palette.muted) }
                    }
                    .recordLink { vm.navigate(to: .monitoring, guestID: guest.id) }
                    .help(tr("Monitoring") + " · " + guest.name)
                } commands: {
                    HStack(spacing: Spacing.tight) {
                        power(guest)
                        VMSSHButton(guest: guest, compactLabel: true)
                        IconButton("display", tr("Console"), subject: guest.name) {
                            vm.navigate(to: .console, guestID: guest.id)
                        }
                        IconButton("gearshape", tr("VM settings"), subject: guest.name) {
                            vm.navigate(to: .processor, guestID: guest.id)
                        }
                        guestMenu(guest)
                    }.frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
        }
    }
}

extension VMAction {
    var symbol: String {
        switch self {
        case .start, .resume: "play.fill"
        case .pause: "pause.fill"
        case .reboot: "arrow.triangle.2.circlepath"
        case .shutdown: "power"
        default: "ellipsis"
        }
    }
}

struct VMPlots: View {
    let points: [VMPoint]
    let expanded: Bool
    var body: some View {
        VStack(spacing: expanded ? Spacing.control : Spacing.tight) {
            if expanded {
                HStack(spacing: Spacing.row) {
                    plot("CPU", \.cpu, Format.percent(points.last?.cpu), color: Palette.Chart.cpu)
                    plot("RSS", \.memory, (points.last?.memory).map(Format.bytes) ?? "—", color: Palette.Chart.memory)
                }
                HStack(spacing: Spacing.row) {
                    plot(tr("Disk"), \.disk, Format.rate(points.last?.disk), color: Palette.Chart.disk)
                    plot(tr("Network"), \.net, Format.rate(points.last?.net), color: Palette.Chart.network)
                }
            } else {
                plot("CPU", \.cpu, Format.percent(points.last?.cpu), color: Palette.Chart.cpu)
                plot("RSS", \.memory, (points.last?.memory).map(Format.bytes) ?? "—", color: Palette.Chart.memory)
            }
        }.help(tr("CPU per allocated vCPU, host resident memory, combined read/write and network rates."))
    }

    private func plot(_ label: String, _ path: KeyPath<VMPoint, Double?>, _ value: String, color: Color) -> some View {
        let graph = Sparkline(values: points.compactMap { $0[keyPath: path] }, color: color,
                              minimumPeak: path == \.cpu ? 30 : 1)
        return VStack(spacing: Spacing.tight) {
            HStack(spacing: Spacing.small) {
                Text(label).foregroundStyle(Palette.muted)
                if expanded { Spacer(minLength: 0) }
                else { graph.frame(height: 14) }
                Text(value).monospacedDigit().frame(minWidth: expanded ? 0 : 56, alignment: .trailing)
            }.font(.detailText).lineLimit(1)
            if expanded {
                graph.frame(height: 36).overlay(alignment: .bottom) { Hairline() }
            }
        }
    }
}
