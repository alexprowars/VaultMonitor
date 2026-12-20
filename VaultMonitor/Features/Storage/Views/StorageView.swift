import SwiftUI

struct StorageView: View {
    let connection: SSHSession
    @Environment(Workspace.self) private var model
    @Bindable var vm: StorageViewModel
    @State private var selected: DiskRecord?
    @State private var partition: DiskRecord?

    var body: some View {
        VStack(spacing: Spacing.row) {
            HStack(spacing: Spacing.row) {
                PanelTabs(section: $vm.mounts, titles: [tr("Disks and Partitions"), tr("Mount Points"), "systemd"])
                Spacer()
                SearchBox(query: $vm.query, hint: tr("Device, path or file system")).frame(maxWidth: 310)
            }
            if vm.mounts == 2 { MountUnitsView(feed: vm.units, query: vm.query, all: $vm.includeTransient) }
            else if vm.mounts == 1 {
                let rows = vm.visibleMounts
                RecordList(rows: rows, error: vm.filesystems.error, loading: vm.filesystems.loading) { mount($0) }
                    .task(id: model.refreshID) {
                        await vm.loadMounts(on: connection, revision: model.refreshID)
                    }
            } else {
                VStack(spacing: 0) { diskList }.task(id: model.refreshID) {
                    await vm.loadDisks(on: connection, revision: model.refreshID)
                }
            }
        }
        .task(id: model.refreshID) {
            await vm.loadUnits(on: connection, revision: model.refreshID)
        }
        .onChange(of: vm.mounts) { vm.query = ""; model.inspection = nil }
        .sheet(item: $partition) { PartitionView(disk: $0, connection: connection) }
        .sheet(item: $selected) { SMARTView(disk: $0, connection: connection) }
    }

    @ViewBuilder private var diskList: some View {
        let groups = vm.visibleDiskGroups
        if let error = vm.disks.error {
            PanelMessage(message: error, failed: true).panel()
        } else if groups.isEmpty {
            if vm.disks.loading {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                PanelMessage(message: tr("No entries")).panel()
            }
        } else {
            ScrollView {
                LazyVStack(spacing: Spacing.row) {
                    ForEach(groups) { group in
                        VStack(spacing: 0) {
                            ForEach(group.rows) { item in
                                if item.id != group.rows.first?.id { Divider().padding(.horizontal, Spacing.row) }
                                disk(item)
                            }
                        }.panel()
                    }
                }
            }
        }
    }

    private func disk(_ item: DiskRecord) -> some View {
        let path = "/dev/" + item.device
        let size = item.size.map(Format.bytes) ?? "—"
        let mounted = item.mounts.joined(separator: ", ")
        return HStack(spacing: Spacing.control) {
            Button {
                model.inspect(.details(item.name, "internaldrive", { [(tr("Path"), path), (tr("Model"), item.model), (tr("Type"), Format.diskType(item.type)),
                    (tr("Size"), item.size.map(Format.bytes) ?? "—"), (tr("File system"), item.filesystem), (tr("Mounted at"), mounted)] }))
            } label: {
                HStack(spacing: Spacing.row) {
                    HStack(spacing: 9) {
                        Image(systemName: item.depth == 0 ? "internaldrive" : "arrow.turn.down.right")
                            .font(item.depth == 0 ? .title2 : .smallSymbol)
                            .foregroundStyle(item.depth == 0 ? Palette.symbol : Palette.muted).frame(width: 24)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.name).fontWeight(item.depth == 0 ? .semibold : .medium)
                            Text(item.model.isEmpty ? path : item.model).font(.detailText).foregroundStyle(Palette.muted)
                        }
                    }.padding(.leading, CGFloat(min(item.depth, 4)) * 14).frame(maxWidth: .infinity, alignment: .leading)
                    Text(Format.diskType(item.type)).foregroundStyle(Palette.muted).frame(width: 80, alignment: .leading)
                    Text(item.filesystem).frame(width: 70, alignment: .leading)
                    Text(mounted).truncationMode(.middle).help(mounted).frame(maxWidth: .infinity, alignment: .leading)
                    Text(size).monospacedDigit().frame(width: 92, alignment: .trailing)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            Group {
                if item.type == "disk" {
                    if let plan = model.sections.inventory?.plan(for: .smart) {
                        InstallSoftwareButton(plan: plan, label: "SMART")
                    } else {
                        Button("SMART") { selected = item }.buttonStyle(ActionStyle()).help(tr("Check disk health"))
                    }
                } else if item.type == "part" && !item.filesystem.isEmpty && item.filesystem != "swap" {
                    partitionControl(item).disabled(model.changing || (vm.units.value == nil && vm.units.error == nil))
                } else { Color.clear.frame(height: 1) }
            }.frame(width: 126)
        }.padding(.horizontal, Spacing.row).padding(.vertical, 9).lineLimit(1)
    }

    @ViewBuilder private func partitionControl(_ item: DiskRecord) -> some View {
        let actions = vm.partitionActions(for: item)
        if actions.count > 1 {
            let paths = ForEach(actions) { action in
                Button(action.id) { model.propose { try action.change() } }.disabled(!action.available)
            }
            Group {
                if item.mounts.isEmpty {
                    Menu(tr("Mount")) { paths }
                } else {
                    Menu { paths } label: {
                        HStack(spacing: Spacing.tight) {
                            Image(systemName: "eject").font(.itemLabel)
                            Image(systemName: "chevron.down").font(.caption2)
                        }
                        .padding(.horizontal, Spacing.compact)
                        .frame(height: LayoutMetrics.iconButtonSize).barControl()
                    }
                    .barMenu().fixedSize()
                    .accessibilityLabel(tr("Unmount"))
                    .help(tr("Unmount") + " · " + item.name)
                }
            }.disabled(!actions.contains(where: \.available))
        } else if let action = actions.first {
            switch action {
            case .unmount:
                IconButton("eject", tr("Unmount") + " · " + action.id) {
                    model.propose { try action.change() }
                }.barControl().disabled(!action.available)
            case .start:
                Button(tr("Mount")) { model.propose { try action.change() } }
                    .buttonStyle(ActionStyle()).disabled(!action.available).help(action.id)
            }
        } else {
            Button(tr("Mount")) { partition = item }.buttonStyle(ActionStyle()).disabled(item.uuid.isEmpty)
        }
    }

    private func mount(_ item: MountRecord) -> some View {
        let capacity = item.size.map(Format.bytes) ?? "—"
        let used = item.used.map(Format.bytes) ?? "—"
        return Button {
            model.inspect(.details(item.target, "externaldrive", { [(tr("Source"), item.source), (tr("File system"), item.filesystem),
                (tr("Size"), item.size.map(Format.bytes) ?? "—"), (tr("Used"), item.used.map(Format.bytes) ?? "—"),
                    (tr("Available"), item.available.map(Format.bytes) ?? "—")] }))
        } label: {
            HStack(spacing: Spacing.row) {
                Glyph(name: "externaldrive", size: 32)
                VStack(alignment: .leading, spacing: Spacing.tight) {
                    Text(item.target).fontWeight(.semibold).help(item.target)
                    Text(item.source).foregroundStyle(Palette.muted).help(item.source)
                }.truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                Text(item.filesystem).frame(width: 90, alignment: .leading)
                if let size = item.size, let busy = item.used, size > 0 {
                    let ratio = min(1, busy / size)
                    VStack(alignment: .leading, spacing: 5) {
                        HStack { Text(used + " / " + capacity); Spacer(); Text(Format.percent(ratio * 100)) }
                        GeometryReader { area in
                            Capsule().fill(Palette.track).overlay(alignment: .leading) {
                                Capsule().fill(ratio > 0.9 ? Palette.amber : Palette.accent).frame(width: area.size.width * ratio)
                            }
                        }.frame(height: 6)
                    }.frame(width: 205)
                } else { Text("—").frame(width: 205, alignment: .trailing) }
            }.lineLimit(1).padding(.horizontal, Spacing.row).padding(.vertical, 9).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
