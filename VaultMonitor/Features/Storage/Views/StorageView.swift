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
                Picker(tr("Category"), selection: $vm.mounts) {
                    Text(tr("Disks and Partitions")).tag(0)
                    Text(tr("Mount Points")).tag(1)
                    Text("systemd").tag(2)
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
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
                let rows = vm.visibleDisks
                RecordList(rows: rows, error: vm.disks.error, loading: vm.disks.loading) { disk($0) }
                    .task(id: model.refreshID) {
                        await vm.loadDisks(on: connection, revision: model.refreshID)
                    }
            }
        }
        .task(id: model.refreshID) {
            await vm.loadUnits(on: connection, revision: model.refreshID)
        }
        .onChange(of: vm.mounts) { if vm.mounts != 2 || !vm.query.hasPrefix("/") { vm.query = "" }; model.inspection = nil }
        .sheet(item: $partition) { PartitionView(disk: $0, connection: connection) }
        .sheet(item: $selected) { SMARTView(disk: $0, connection: connection) }
    }

    private func disk(_ item: DiskRecord) -> some View {
        let path = "/dev/" + item.device
        let size = item.size.map(Format.bytes) ?? "—"
        let mounted = item.mounts.joined(separator: ", ")
        let managed = vm.units.value?.first { $0.configured && ($0.device == path || item.mounts.contains($0.location)) }
        return HStack(spacing: Spacing.control) {
            Button {
                model.inspect(.details(item.name, "internaldrive", { [(tr("Path"), path), (tr("Model"), item.model), (tr("Type"), Format.diskType(item.type)),
                    (tr("Size"), item.size.map(Format.bytes) ?? "—"), (tr("File system"), item.filesystem), (tr("Mounted at"), mounted)] }))
            } label: {
                HStack(spacing: Spacing.row) {
                    HStack(spacing: 9) {
                        if item.depth > 0 { Image(systemName: "arrow.turn.down.right").foregroundStyle(Palette.muted) }
                        Glyph(name: item.depth == 0 ? "internaldrive" : "rectangle.split.2x1", size: 31)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.name).fontWeight(.semibold)
                            Text(item.model.isEmpty ? path : item.model).foregroundStyle(Palette.muted)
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
                    Button("SMART") { selected = item }.buttonStyle(ActionStyle()).help(tr("Check disk health"))
                } else if let managed, item.type == "part" {
                    Button("systemd") { vm.query = managed.location; vm.mounts = 2 }.buttonStyle(ActionStyle()).help(managed.name)
                } else if item.type == "part" && !item.filesystem.isEmpty && item.filesystem != "swap" {
                    Button(item.mounts.isEmpty ? tr("Mount") : tr("Unmount")) { partition = item }.buttonStyle(ActionStyle())
                        .disabled(item.uuid.isEmpty || (!item.mounts.isEmpty && !item.mounts.contains(where: PartitionRequest.allowed)))
                } else { Color.clear.frame(height: 1) }
            }.frame(width: 116)
        }.padding(.horizontal, Spacing.row).padding(.vertical, 9).lineLimit(1)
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
                                Capsule().fill(ratio > 0.9 ? Palette.amber : Palette.blue).frame(width: area.size.width * ratio)
                            }
                        }.frame(height: 6)
                    }.frame(width: 205)
                } else { Text("—").frame(width: 205, alignment: .trailing) }
            }.lineLimit(1).padding(.horizontal, Spacing.row).padding(.vertical, 9).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
