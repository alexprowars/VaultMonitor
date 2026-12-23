import SwiftUI

struct SupervisorView: View {
    let connection: SSHSession
    @Bindable var vm: SupervisorViewModel
    @Environment(Workspace.self) private var model
    @State private var logs: SupervisorProcess?

    var body: some View {
        let grid = RecordGrid(columns: [
            .init(tr("Process"), weight: 39),
            .init(tr("Status"), weight: 25),
            .init("PID", weight: 14, numeric: true),
            .init(tr("Uptime"), weight: 22, numeric: true)
        ], actionsWidth: 140)
        RecordList(rows: vm.visible, error: vm.records.error, loading: vm.records.loading,
                   filtered: !vm.query.isEmpty, emptyMessage: tr("No processes configured in Supervisor."),
                   selected: model.inspectorVisible ? model.inspection?.id : nil, header: { grid.header }) { item in
            grid.row(open: { inspect(item) }) {
                VStack(alignment: .leading, spacing: Spacing.tight) {
                    Text(verbatim: item.name).font(.rowTitle)
                    if let group = item.group {
                        Text(verbatim: group).font(.detailText).foregroundStyle(Palette.muted)
                    }
                }.truncationMode(.middle).help(item.id)
                StateLabel(item.displayStatus).help(item.state + " · " + item.detail)
                Text(item.pid.map(String.init) ?? "—")
                Text(item.running ? item.detail : "—").help(item.detail)
            } commands: {
                HStack(spacing: Spacing.small) {
                    IconButton("doc.text", tr("Logs"), subject: item.id) { logs = item }
                        .disabled(!item.validName)
                    CommandDivider()
                    ServiceControls(name: item.id, supports: item.supports) { action in
                        model.propose { try vm.change(action, for: item) }
                    }
                }
            }.recordInsets(.detail)
        }
        .task(id: model.refreshID) { await vm.load(on: connection, revision: model.refreshID) }
        .sheet(item: $logs) { SupervisorLogs(connection: connection, process: $0) }
    }

    private func inspect(_ item: SupervisorProcess) {
        model.inspect(.details(item.id, "square.3.layers.3d", recordID: item.id, status: { [weak vm] in
            guard vm?.records.error == nil else { return nil }
            return vm?.records.value?.first(where: { $0.id == item.id })?.displayStatus
        }) { [weak vm] in
            if let error = vm?.records.error { return [(tr("Status"), error)] }
            guard let process = vm?.records.value?.first(where: { $0.id == item.id }) else {
                return [(tr("Status"), tr("The service is unavailable."))]
            }
            return [(tr("Run with"), "Supervisor"), (tr("Group"), process.group ?? "—"),
                    (tr("Status"), process.state), ("PID", process.pid.map(String.init) ?? "—"),
                    (process.running ? tr("Uptime") : tr("Details"), process.detail)]
        })
    }
}

private struct SupervisorLogs: View {
    let connection: SSHSession
    let process: SupervisorProcess
    @Environment(\.dismiss) private var dismiss
    @State private var channel = "stdout"
    @State private var logs = Feed<String>()
    @State private var revision = UUID()

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.panel) {
            Text(verbatim: process.id).font(.dialogTitle).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
            HStack {
                PanelTabs(selection: $channel, values: ["stdout", "stderr"], label: tr("Logs")) { $0 }
                Spacer()
                if logs.loading { ProgressView().controlSize(.small) }
                Button(tr("Refresh")) { revision = UUID() }.buttonStyle(ActionStyle()).disabled(logs.loading)
                Button(tr("Done")) { dismiss() }.buttonStyle(ActionStyle(primary: true)).keyboardShortcut(.cancelAction)
            }
            Group {
                if let error = logs.error { PanelMessage(message: error, failed: true) }
                else if let output = logs.value, !output.isEmpty {
                    ScrollView([.horizontal, .vertical]) {
                        Text(verbatim: output).font(.codeText).textSelection(.enabled).fixedSize().padding(Spacing.row)
                    }.defaultScrollAnchor(.bottomLeading)
                } else { PanelMessage(message: logs.loading ? tr("Loading…") : tr("No log entries.")) }
            }.frame(maxWidth: .infinity, minHeight: 340, maxHeight: 340).panel(Palette.field)
        }
        .sheetBody(width: 700)
        .task(id: channel + revision.uuidString) {
            logs.reset()
            await logs.poll {
                try await SupervisorRequest(action: "logs", id: process.id, channel: channel).read(String.self, on: connection)
            }
        }
    }
}
