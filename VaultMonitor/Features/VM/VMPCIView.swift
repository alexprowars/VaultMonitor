import SwiftUI

extension VMView {
    @ViewBuilder func pciDevices(_ data: VMInventory) -> some View {
        if let info = data.pci {
            HStack(spacing: Spacing.control) {
                Text("GPU / PCIe").font(.groupHeading)
                if info.status.isEmpty {
                    StateLabel(.init("IOMMU · VFIO", .active)).font(.detailText).fixedSize()
                }
                Spacer(minLength: 0)
                SearchBox(query: $vm.query, hint: tr("Search PCIe devices")).frame(maxWidth: 216)
                IconButton("arrow.clockwise", tr("Refresh")) { model.refreshID = UUID() }
                    .barControl().disabled(vm.feed.loading)
            }
            if let message = info.message {
                HStack(spacing: Spacing.control) {
                    Text(message).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if info.status == "load" {
                        Button(tr("Load VFIO")) { model.propose { try VMPCIRequest.loadDriver() } }
                            .buttonStyle(ActionStyle()).fixedSize().disabled(blocked || !data.root)
                            .help(tr("Loading VFIO requires a root SSH session."))
                    }
                }
            }
            if let guest = vm.current {
                if !guest.off {
                    Text(tr("Shut down the VM before changing PCIe assignments.")).foregroundStyle(Palette.muted)
                } else if guest.pciGuest != true {
                    Notice(text: tr("PCIe passthrough requires a KVM guest."))
                } else if guest.auto {
                    HStack(spacing: Spacing.control) {
                        Text(tr("Disable autostart so VaultMonitor can check the devices before starting this VM."))
                            .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Button(tr("Disable autostart")) { submit(VMRequest(.auto, guest)) }
                            .buttonStyle(ActionStyle()).fixedSize().disabled(blocked || !guest.persistent)
                    }
                }
                let groups = info.ordered(for: guest).filter { vm.matches($0.searchText) }
                let grid = RecordGrid.nameAndStatus("PCIe", actionsWidth: LayoutMetrics.rowActionSize)
                RecordList(rows: groups, error: nil, loading: vm.feed.loading, filtered: !vm.query.isEmpty,
                           header: { grid.header }) { group in
                    VMPCIGroupRow(grid: grid, group: group, guest: guest, support: info, blocked: blocked) { operation in
                        model.propose {
                            try VMPCIRequest.change(operation, group: group, guest: guest, support: info)
                        }
                    }
                }
                Text(tr("An IOMMU group is assigned as a whole. Expand a row to inspect every device and host driver."))
                    .font(.detailText).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            } else {
                PanelMessage(message: tr("No virtual machines"))
            }
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct VMPCIGroupRow: View {
    let grid: RecordGrid
    let group: VMPCIGroup
    let guest: VMGuest
    let support: VMPCIInventory
    let blocked: Bool
    let action: (VMPCIRequest.Operation) -> Void
    @State private var expanded = false

    private var assigned: Bool { group.managed && group.owner == guest.id }
    private var available: Bool { group.canAssign(to: guest, support: support) }
    private var kind: StatusPresentation.Kind {
        if group.live && assigned { return .active }
        if !group.reason.isEmpty { return .warning }
        return assigned || available ? .informational : .inactive
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.control) {
            grid.row {
                Button { expanded.toggle() } label: {
                    HStack(spacing: Spacing.control) {
                        Image(systemName: expanded ? "chevron.down" : "chevron.right")
                            .font(.detailText).frame(width: 12).foregroundStyle(Palette.muted)
                        Glyph(name: group.gpu ? "display" : "cpu", color: kind.color)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(group.primary?.title ?? group.label).font(.rowTitle)
                                .help(group.primary?.title ?? group.label)
                            HStack(spacing: Spacing.small) {
                                Text(group.label)
                                if group.gpu { Text("· GPU") }
                                if let member = group.primary { Text("· " + member.slot).monospacedDigit() }
                                if group.members.count > 1 { Text("+\(group.members.count - 1)").foregroundStyle(Palette.accent) }
                            }.foregroundStyle(Palette.muted).font(.detailText)
                        }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                let status = !support.status.isEmpty && group.owner.isEmpty && group.reason.isEmpty ?
                    tr("Unavailable") : group.status(for: guest)
                StateLabel(.init(status, kind)).font(.detailText).lineLimit(1).help(status)
            } commands: {
                if assigned {
                    IconButton("minus.circle", tr("Detach group"), subject: group.label) { action(.detachPCI) }
                        .disabled(blocked || !group.canDetach(from: guest))
                } else if group.owner.isEmpty && group.reason.isEmpty {
                    IconButton("plus.circle", tr("Assign group"), subject: group.label) { action(.attachPCI) }
                        .disabled(blocked || !available)
                } else { Color.clear.frame(height: 1) }
            }
            if expanded {
                Divider()
                ForEach(group.members) { member in
                    VStack(alignment: .leading, spacing: Spacing.tight) {
                        Text(member.title).lineLimit(2).textSelection(.enabled)
                        Text(member.hardware).font(.codeText).foregroundStyle(Palette.muted).textSelection(.enabled)
                        if !member.reason.isEmpty {
                            Text(VMPCIGroup.reasonText(member.reason)).foregroundStyle(Palette.amber).font(.detailText)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 22)
                }
                if group.gpu {
                    Text(tr("VNC keeps the virtual display. Install the GPU driver inside the guest."))
                        .font(.detailText).foregroundStyle(Palette.muted).padding(.leading, 22)
                }
            }
        }.recordInsets(expanded ? .multiline : .detail)
    }
}
