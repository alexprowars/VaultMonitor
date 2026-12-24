import SwiftUI

struct HardwareView: View {
    let connection: SSHSession
    @Environment(Workspace.self) private var model
    @State private var section = HardwareSection.cpu
    @State private var info = Feed<[HardwareRow]>()
    @State private var hosts = Feed<VMInventory>()
    @State private var query = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.row) {
            PanelToolbar {
                PanelTabs(.primary, selection: $section, values: HardwareSection.allCases) { $0.title }
            } trailing: {
                SearchBox(query: $query, hint: tr("Search")).frame(minWidth: 112, maxWidth: 255)
                IconButton("arrow.clockwise", tr("Refresh")) { model.refreshID = UUID() }.barControl()
            }
            RequiresSoftware(.python) { inventory }
        }
        .onChange(of: section) { query = "" }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var inventory: some View {
        VStack(alignment: .leading, spacing: Spacing.row) {
            if let error = info.error, info.value != nil { Notice(text: error) }
            if let error = hosts.error { Notice(text: "libvirt · " + error) }
            if section == .memory, let rows = info.value, !rows.contains(where: { $0.title == "ECC" }) {
                Text(tr("DIMM data requires dmidecode, hardware support and sufficient privileges."))
                    .font(.detailText).foregroundStyle(Palette.muted)
                if let plan = model.sections.inventory?.plan(for: .dmi) {
                    InstallSoftwareButton(plan: plan, label: plan.title)
                }
            }
            if section == .gpu || section == .power || section == .sensors {
                Text(tr("Readings depend on the driver and SSH permissions. Power sources may overlap."))
                    .font(.detailText).foregroundStyle(Palette.muted)
            }
            let rows = info.value ?? []
            RecordList(rows: visibleRows(rows), error: info.value == nil ? info.error : nil, loading: info.loading,
                       filtered: !query.isEmpty && !rows.isEmpty, emptyMessage: tr("No readable hardware data.")) { entry in
                hardwareRow(entry.row)
                    .recordInsets(entry.row.detail.isEmpty ? .singleLine : .detail)
            }
            .id(section)
        }
        .task(id: "\(section.id)-\(model.refreshID)") {
            await info.loadHardware(section, on: connection)
        }
        .task(id: "\(section.id)-\(model.refreshID)-\(model.sections.inventory?.hasVMRuntime == true)") {
            hosts.reset()
            guard [.pci, .usb].contains(section), model.sections.inventory?.hasVMRuntime == true else { return }
            var req = VMRequest(.inventory)
            req.section = section.id
            await hosts.poll(every: 30) { try await req.send(connection, as: VMInventory.self) }
        }
    }

    // Sensor labels can repeat. Keep the original position when filtering a reading.
    private struct Entry: Identifiable {
        let id: Int
        let row: HardwareRow
    }

    private func visibleRows(_ rows: [HardwareRow]) -> [Entry] {
        rows.enumerated().compactMap { index, item in
            if !query.isEmpty {
                let owner = hosts.value?.assignment(item.title, section: section)?.owner ?? ""
                guard [item.label, item.contents, item.detail, owner].joined(separator: " ")
                    .localizedCaseInsensitiveContains(query) else { return nil }
            }
            return Entry(id: index, row: item)
        }
    }

    private func hardwareRow(_ item: HardwareRow) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.compact) {
            HStack(spacing: Spacing.small) {
                if item.depth > 0 { Image(systemName: "arrow.turn.down.right").foregroundStyle(Palette.muted) }
                Text(item.label).font(.rowTitle)
            }.padding(.leading, CGFloat(min(6, item.depth)) * Spacing.row)
                .frame(width: 170, alignment: .leading).textSelection(.enabled)
            VStack(alignment: .leading, spacing: Spacing.tight) {
                Text(item.contents.isEmpty ? "—" : item.contents).monospacedDigit()
                if !item.detail.isEmpty { Text(item.detail).font(.codeDetail).foregroundStyle(Palette.muted) }
            }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
            if let data = hosts.value, let assignment = data.assignment(item.title, section: section), !data.machines.isEmpty {
                Menu(assignment.owner.isEmpty ? tr("Assign to VM") : assignment.owner) {
                    ForEach(data.machines) { guest in
                        Button(guest.name) {
                            let vm = model.sections.vm
                            vm.navigate(to: section == .pci ? .pci : .usb, guestID: guest.id)
                            vm.query = assignment.filter
                            model.page = .vm
                        }
                    }
                }.fittedPicker(maxWidth: 150).disabled(hosts.error != nil)
            }
        }
    }
}
