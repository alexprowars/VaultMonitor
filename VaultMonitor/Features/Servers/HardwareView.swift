import SwiftUI

struct HardwareView: View {
    let connection: SSHSession
    @Environment(Workspace.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var info = Feed<HardwareInfo>()
    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.panel) {
            Label(tr("Hardware") + " · " + connection.server.name, systemImage: "cpu").font(.dialogTitle)
            if let plan = model.sections.inventory?.plan(for: .python) {
                InstallSoftwareButton(plan: plan, label: plan.title, beforeInstall: { model.utility = nil })
            } else if let data = info.value {
                ScrollView {
                    VStack(alignment: .leading, spacing: Spacing.row) {
                        pair(tr("Motherboard"), data.board)
                        pair("BIOS", data.bios)
                        pair("CPU", data.cpu)
                        pair(tr("Architecture"), data.architecture + " · " + tr("Logical CPUs") + " \(data.cpus)")
                        pair(tr("Memory"), Double(data.memory).map { Format.bytes($0) } ?? "")
                        Divider()
                        Text(tr("Memory modules")).font(.groupHeading)
                        if data.modules.isEmpty, let plan = model.sections.inventory?.plan(for: .dmi) {
                            InstallSoftwareButton(plan: plan, label: plan.title, beforeInstall: { model.utility = nil })
                        } else if data.modules.isEmpty {
                            Text(tr("DIMM data requires dmidecode, hardware support and sufficient privileges.")).foregroundStyle(Palette.muted)
                        } else {
                            ForEach(Array(data.modules.enumerated()), id: \.offset) { _, value in Text(value) }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(Spacing.panel).textSelection(.enabled)
                }.frame(height: 310).panel()
            } else if let error = info.error { Notice(text: error) }
            else { ProgressView() }
            HStack { Spacer(); Button(tr("Close")) { dismiss() }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction) }
        }.sheetBody(width: 590).task {
            if model.sections.inventory?.missing(.python) != true { await info.loadHardware(on: connection) }
        }
    }
    private func pair(_ name: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(name).foregroundStyle(Palette.muted).frame(width: 140, alignment: .leading)
            Text(value.isEmpty ? "—" : value)
        }
    }
}
