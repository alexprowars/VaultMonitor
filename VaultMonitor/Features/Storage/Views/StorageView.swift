import SwiftUI

struct DiskUsage {
    let ratio: Double
    var isCritical: Bool { ratio > 0.9 }

    var tint: Color {
        if isCritical { return Palette.red }
        return ratio >= 0.7 ? Palette.yellow : Palette.green
    }

    init?(used: Double?, capacity: Double?) {
        guard let used, let capacity, capacity > 0 else { return nil }
        ratio = min(1, max(0, used / capacity))
    }
}

struct StorageView: View {
    let connection: SSHSession
    @Environment(Workspace.self) private var model
    @Bindable var vm: StorageViewModel
    @State private var selected: DiskRecord?
    @State private var partition: DiskRecord?

    var body: some View {
        VStack(spacing: Spacing.row) {
            PanelToolbar {
                PanelTabs(.primary, section: $vm.mounts, titles: [tr("Disks and Partitions"), tr("Mount Points"), "systemd"])
            } trailing: {
                SearchBox(query: $vm.query, hint: tr("Device, path or file system")).frame(minWidth: 220, maxWidth: 310)
            }
            if vm.mounts == 2 { MountUnitsView(feed: vm.units, query: vm.query, all: $vm.includeTransient) }
            else if vm.mounts == 1 {
                let rows = vm.visibleMounts
                let grid = RecordGrid(columns: [
                    .init(tr("Path"), weight: 64, minimum: 148),
                    .init(tr("File system"), weight: 12, minimum: 105),
                    .init(tr("Used") + " / " + tr("Capacity"), weight: 24, minimum: 212, numeric: true)
                ])
                RecordList(rows: rows, error: vm.filesystems.error, loading: vm.filesystems.loading,
                           filtered: !vm.query.isEmpty, selected: model.inspectorVisible ? model.inspection?.id : nil,
                           header: { grid.header }) { mount($0, grid: grid) }
                    .task(id: model.refreshID) {
                        await vm.loadMounts(on: connection, revision: model.refreshID)
                    }
            } else {
                DiskList(vm: vm, selected: $selected, partition: $partition).task(id: model.refreshID) {
                    await vm.loadDisks(on: connection, revision: model.refreshID)
                }
            }
        }
        .task(id: model.refreshID) {
            await vm.loadUnits(on: connection, revision: model.refreshID)
        }
        .onChange(of: vm.mounts) { vm.query = ""; model.inspection = nil }
        .sheet(item: $partition) { PartitionView(disk: $0, connection: connection, vm: vm) }
        .sheet(item: $selected) { SMARTView(disk: $0, connection: connection) }
    }

    private func mount(_ item: MountRecord, grid: RecordGrid) -> some View {
        let capacity = item.size.map(Format.bytes) ?? "—"
        let used = item.used.map(Format.bytes) ?? "—"
        return Button {
            model.inspect(.record(item, title: item.target, symbol: "externaldrive", in: vm.filesystems) { mount in
                [(tr("Source"), mount.source), (tr("File system"), mount.filesystem),
                 (tr("Size"), mount.size.map(Format.bytes) ?? "—"), (tr("Used"), mount.used.map(Format.bytes) ?? "—"),
                 (tr("Available"), mount.available.map(Format.bytes) ?? "—")]
            })
        } label: {
            grid.row {
                HStack(spacing: Spacing.small) {
                    Glyph(name: "externaldrive")
                    VStack(alignment: .leading, spacing: Spacing.tight) {
                        Text(item.target).font(.rowTitle).help(item.target)
                        Text(item.source).font(.detailText).foregroundStyle(Palette.muted).help(item.source)
                    }.truncationMode(.middle)
                }
                Text(item.filesystem)
                if let usage = DiskUsage(used: item.used, capacity: item.size) {
                    VStack(alignment: .leading, spacing: Spacing.tight) {
                        HStack(spacing: Spacing.tight) {
                            Text(used + " / " + capacity)
                            Spacer(minLength: 0)
                            if usage.isCritical {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(usage.tint).font(.detailLabel)
                                    .accessibilityLabel(tr("More than 90% of disk space is used."))
                                    .help(tr("More than 90% of disk space is used."))
                            }
                            Text(Format.percent(usage.ratio * 100)).monospacedDigit()
                        }
                        GeometryReader { area in
                            Capsule().fill(Palette.track).overlay(alignment: .leading) {
                                Capsule().fill(usage.tint).frame(width: area.size.width * usage.ratio)
                            }
                        }.frame(height: 6)
                    }
                } else { Text("—") }
            }.lineLimit(1).recordInsets(.detail).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

struct DiskList: View {
    let vm: StorageViewModel
    @Binding var selected: DiskRecord?
    @Binding var partition: DiskRecord?
    @Environment(Workspace.self) private var model

    static var grid: RecordGrid {
        RecordGrid(columns: [
            .init(tr("Name"), weight: 46, minimum: 154),
            .init(tr("Type"), weight: 9, minimum: 68),
            .init(tr("File system"), weight: 7, minimum: 67),
            .init(tr("Mount point"), weight: 38, minimum: 122),
            .init(tr("Size"), weight: 0, minimum: 83, numeric: true)
        ], actionsWidth: LayoutMetrics.rowActionSize)
    }

    var body: some View {
        let grid = Self.grid
        RecordList(groups: vm.visibleDiskGroups, error: vm.disks.error, loading: vm.disks.loading,
                   filtered: !vm.query.isEmpty, selected: model.inspectorVisible ? model.inspection?.id : nil,
                   rowStyle: .detail, header: { grid.header }) { item in
            disk(item, grid: grid)
        }
    }

    private func disk(_ item: DiskRecord, grid: RecordGrid) -> some View {
        let path = "/dev/" + item.device
        let detail = item.model.isEmpty ? path : item.model
        return grid.row(open: {
            model.inspect(.record(item, title: item.name, symbol: "internaldrive", in: vm.disks) { disk in
                [(tr("Path"), "/dev/" + disk.device), (tr("Model"), disk.model), (tr("Type"), Format.diskType(disk.type)),
                 (tr("Size"), disk.size.map(Format.bytes) ?? "—"), (tr("File system"), disk.filesystem),
                 (tr("Mounted at"), disk.mounts.joined(separator: ", "))]
            })
        }) {
            HStack(spacing: Spacing.small) {
                Glyph(name: item.depth == 0 ? "internaldrive" : "arrow.turn.down.right",
                      color: item.depth == 0 ? Palette.symbol : Palette.muted)
                VStack(alignment: .leading, spacing: Spacing.tight) {
                    Text(item.name).font(item.depth == 0 ? .groupHeading : .rowTitle).help(item.name)
                    Text(detail).font(.detailText).foregroundStyle(Palette.muted).truncationMode(.middle).help(detail)
                }
            }.padding(.leading, CGFloat(min(item.depth, 4)) * Spacing.row)
            Text(Format.diskType(item.type)).foregroundStyle(Palette.muted).help(Format.diskType(item.type))
            Text(item.filesystem.isEmpty ? "—" : item.filesystem)
            VStack(alignment: .leading, spacing: Spacing.tight) {
                Text(item.mounts.first ?? "—")
                if item.mounts.count > 1 {
                    let extra = item.mounts.count > 2 ? "  +\(item.mounts.count - 2)" : ""
                    Text(item.mounts[1] + extra).font(.detailText).foregroundStyle(Palette.muted)
                }
            }.truncationMode(.middle).help(item.mounts.joined(separator: "\n"))
            Text(item.size.map(Format.bytes) ?? "—")
        } commands: {
            if item.type == "disk" {
                if let plan = model.sections.inventory?.plan(for: .smart) {
                    InstallSoftwareButton(plan: plan, subject: item.name)
                } else {
                    IconButton("waveform.path.ecg", "SMART · " + tr("Check disk health"), subject: item.name) { selected = item }
                }
            } else if item.type == "part" && !item.filesystem.isEmpty && item.filesystem != "swap" {
                partitionControl(item).disabled(model.changing || (vm.units.value == nil && vm.units.error == nil))
            } else {
                Color.clear.frame(height: 1).accessibilityHidden(true)
            }
        }
    }

    @ViewBuilder private func partitionControl(_ item: DiskRecord) -> some View {
        let actions = vm.partitionActions(for: item)
        let title = item.mounts.isEmpty ? tr("Mount") : tr("Unmount")
        if actions.count > 1 {
            MoreMenu(subject: item.name, hint: title) {
                Section(title) {
                    ForEach(actions) { action in
                        Button(action.id) { model.propose { try vm.change(action, for: item) } }
                            .disabled(!action.available)
                    }
                }
            }.disabled(!actions.contains(where: \.available))
        } else if let action = actions.first {
            IconButton(item.mounts.isEmpty ? "externaldrive.badge.plus" : "eject", title,
                       subject: item.name + " · " + action.id) {
                model.propose { try vm.change(action, for: item) }
            }.disabled(!action.available)
        } else {
            IconButton("externaldrive.badge.plus", tr("Mount"), subject: item.name) { partition = item }
                .disabled(item.uuid.isEmpty)
        }
    }
}
