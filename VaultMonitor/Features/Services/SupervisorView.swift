import SwiftUI

struct SupervisorView: View {
    let connection: SSHSession
    @Bindable var vm: SupervisorViewModel
    @Environment(Workspace.self) private var model
    @State private var logs: SupervisorProcess?

    var body: some View {
        let rows = vm.visible
        VStack(spacing: Spacing.row) {
            HStack {
                SearchBox(query: $vm.query, hint: tr("Process, group, PID or status")).frame(maxWidth: 350)
                Spacer()
                if vm.records.loading || model.changing { ProgressView().controlSize(.small) }
                Text(tr("Processes · \(String(rows.count))")).foregroundStyle(Palette.muted)
                IconButton("arrow.clockwise", tr("Refresh")) { model.refreshID = UUID() }
                    .disabled(vm.records.loading || model.changing)
            }
            VStack(spacing: 0) {
                cells(nil)
                if let error = vm.records.error {
                    PanelMessage(message: error, failed: true)
                } else if rows.isEmpty {
                    PanelMessage(message: vm.records.loading ? tr("Loading…") :
                                    vm.query.isEmpty ? tr("No processes configured in Supervisor.") : tr("No matches"))
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(rows) { cells($0) }
                        }
                    }
                }
            }.padding(9).panel()
        }
        .task(id: model.refreshID) { await vm.load(on: connection, revision: model.refreshID) }
        .sheet(item: $logs) { SupervisorLogs(connection: connection, process: $0) }
    }

    private func cells(_ item: SupervisorProcess?) -> some View {
        GeometryReader { space in
            let remaining = max(0, space.size.width - 176)
            HStack(spacing: 0) {
                HStack(spacing: 0) {
                    Group {
                        if let item {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: item.name).fontWeight(.medium)
                                if let group = item.group {
                                    Text(verbatim: group).font(.caption).foregroundStyle(Palette.muted)
                                }
                            }.truncationMode(.middle).help(item.id)
                        } else { Text(tr("Process")) }
                    }.frame(width: remaining * 0.43, alignment: .leading)
                    Group {
                        if let item {
                            StateLabel(text: item.status,
                                       color: item.running ? Palette.green : item.failed ? Palette.red : Palette.muted)
                                .help(item.state + " · " + item.detail)
                        } else { Text(tr("Status")) }
                    }.frame(width: remaining * 0.23, alignment: .leading)
                    Text(item == nil ? "PID" : item?.pid.map(String.init) ?? "—")
                        .monospacedDigit().frame(width: remaining * 0.14, alignment: .leading)
                    Text(item == nil ? tr("Uptime") : item?.running == true ? item?.detail ?? "—" : "—")
                        .monospacedDigit().frame(width: remaining * 0.20, alignment: .leading)
                }
                .contentShape(Rectangle()).onTapGesture { if let item { inspect(item) } }
                HStack(spacing: 5) {
                    if let item {
                        IconButton("doc.text", tr("Logs") + " · " + item.id) { logs = item }
                            .disabled(!item.validName)
                        ServiceControls(name: item.id, supports: item.supports) { action in
                            model.propose { try item.change(action) }
                        }
                    } else { Text(tr("Actions")) }
                }.frame(width: 160, alignment: .leading)
            }
            .font(.system(size: 12, weight: item == nil ? .medium : .regular))
            .lineLimit(1).minimumScaleFactor(0.82)
            .padding(.horizontal, Spacing.compact).frame(maxHeight: .infinity)
        }.listRowSurface(header: item == nil, height: 45)
            .background(model.inspectorVisible && item != nil && model.inspection?.id == item?.id
                        ? Palette.accent.opacity(0.13) : Color.clear, in: RoundedRectangle(cornerRadius: 5))
    }

    private func inspect(_ item: SupervisorProcess) {
        model.inspect(.details(item.id, "square.3.layers.3d") { [weak vm] in
            guard let process = vm?.records.value?.first(where: { $0.id == item.id }) else {
                return [(tr("Status"), tr("The service is unavailable."))]
            }
            return [(tr("Run with"), "Supervisor"), (tr("Group"), process.group ?? "—"),
                    (tr("Status"), process.status + " · " + process.state), ("PID", process.pid.map(String.init) ?? "—"),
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
                Picker(tr("Logs"), selection: $channel) {
                    Text("stdout").tag("stdout")
                    Text("stderr").tag("stderr")
                }.panelTabStyle().fixedSize()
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
