import SwiftUI

struct InspectorView: View {
    let connection: SSHSession
    let latest: Reading?
    @Environment(Workspace.self) private var model

    var body: some View {
        ScrollView {
            InspectorContents(connection: connection, latest: latest)
                .id(model.inspection?.id).padding(Spacing.panel)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .panel().clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

private struct InspectorContents: View {
    @State private var vm = InspectorViewModel()
    let connection: SSHSession
    let latest: Reading?
    @Environment(Workspace.self) private var model
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            switch model.inspection {
            case .guest(let id):
                VMInspector(connection: connection, id: id)
            case .service(let item):
                serviceInfo(vm.unit.value?.service ?? item)
                    .task(id: model.refreshID) {
                        await vm.monitor(item, on: connection)
                    }
            case .container(let item):
                containerInfo(vm.current.value ?? item)
                    .task(id: model.refreshID) {
                        await vm.monitor(item, on: connection)
                    }
            case .process(let item):
                let row = vm.process.value ?? item
                title(row.name, "waveform.path.ecg", status: row.state)
                fields([("PID", String(row.id)), (tr("User"), row.user), ("CPU", Format.percent(row.cpu)),
                        (tr("Memory"), Format.bytes(row.memory))])
                if let error = vm.process.error { Notice(text: error) }
                if item.id > 1 {
                    Button(tr("Terminate Process")) {
                        model.propose {
                            let check = try Debian.verifyProcess(item.id)
                            return RemoteChange(title: tr("Terminate \(item.name)?"), detail: "PID \(item.id) · SIGTERM",
                                                command: try Debian.terminate(item.id), destructive: true,
                                                processCheck: (check, item))
                        }
                    }.buttonStyle(ActionStyle(destructive: true)).disabled(vm.process.error != nil)
                    .task(id: model.refreshID) {
                        await vm.monitor(item, on: connection)
                    }
                }
            case .details(let name, let symbol, let values):
                title(name, symbol)
                fields(values())
            case nil:
                title(connection.server.name, "server.rack", status: tr("Connected"), active: true)
                fields([(tr("Address"), connection.server.address), (tr("OS"), latest?.os ?? "—"), (tr("Kernel"), latest?.kernel ?? "—"),
                        (tr("Uptime"), latest.map { Format.uptime($0.uptime) } ?? "—"), ("CPU", Format.percent(latest?.cpu)),
                        (tr("Memory"), Format.percent(latest?.memoryPercent)), (tr("Disk"), Format.percent(latest?.diskPercent))])
                Text(tr("Select a service, process, container or another item to view details."))
                    .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                RecentLogs(connection: connection, source: .journal(nil))
            }
        }.frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func title(_ text: String, _ icon: String, status: String? = nil, active: Bool = false) -> some View {
        HStack(spacing: 9) {
            Glyph(name: icon, color: Palette.symbol)
            VStack(alignment: .leading, spacing: Spacing.tight) {
                Text(text).font(.dialogTitle).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                if let status { StateLabel(text: status, color: active ? Palette.green : Palette.muted) }
            }
            Spacer(minLength: 0)
            IconButton("sidebar.right", tr("Hide Inspector")) { model.inspectorVisible = false }
        }
    }

    private func fields(_ values: [(String, String)]) -> some View {
        VStack(spacing: 0) {
            ForEach(values.indices, id: \.self) { i in
                let field = values[i]
                Palette.grid.frame(height: 1)
                HStack(alignment: .firstTextBaseline, spacing: Spacing.small) {
                    Text(field.0).foregroundStyle(Palette.muted).frame(width: 87, alignment: .leading)
                    Text(field.1.isEmpty ? "—" : field.1).textSelection(.enabled).monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.padding(.vertical, Spacing.small)
            }
        }
    }

    @ViewBuilder private func serviceInfo(_ item: ServiceRow) -> some View {
        let f = vm.unit.value?.fields ?? [:]
        let ram = f["MemoryCurrent"].flatMap(Double.init).flatMap { $0 >= 0 && $0 < 1e19 ? Format.bytes($0) : nil }
        let elapsed = item.changedAt.flatMap { start in latest.map { Format.elapsed($0.uptime - start) } }
        title(item.name, item.symbol, status: item.status, active: item.running)
        fields([(tr("Service"), item.id), (tr("Start at boot"), Format.unitState(f["UnitFileState"] ?? "—")),
                (tr("Time in state"), elapsed ?? "—"), ("PID", f["MainPID"] ?? "—"), (tr("Memory"), ram ?? "—"),
                ("CPU · PID", Format.percent(f["CPU"].flatMap(Double.init)))])
        if let message = vm.unit.error { Notice(text: message) }
        HStack(spacing: Spacing.small) {
            ForEach(Debian.ServiceAction.allCases.filter { item.supports($0) }) { action in
                Button(action.label) {
                    model.propose {
                        RemoteChange(title: "\(action.label) \(item.id)?", detail: tr("This may interrupt related applications."),
                                     command: try action.command(for: item.id), destructive: action != .start)
                    }
                }.buttonStyle(ActionStyle(primary: action != .stop))
            }
        }.disabled(model.changing || vm.unit.error != nil)
        RecentLogs(connection: connection, source: .journal(item.id))
    }

    @ViewBuilder private func containerInfo(_ item: ContainerRow) -> some View {
        let samples = model.dockerHistory.samples(for: item.id)
        let running = item.state == "running"
        title(item.name, "cube", status: item.stateTitle, active: running)
        fields([(tr("Image"), item.image), (tr("Status"), item.statusTitle), (tr("Ports"), item.ports),
                (tr("Memory"), samples.last?.ram ?? "—"), (tr("Network"), samples.last?.network ?? "—"),
                (tr("Disk"), samples.last?.disk ?? "—")])
        if let message = vm.current.error ?? model.dockerHistory.error { Notice(text: message) }
        if running { ResourceGraphs(samples: samples, height: 46) }
        HStack {
            ContainerControls(item: item)
            Spacer()
            Button(tr("Terminal")) { model.openShell(in: item) }.buttonStyle(ActionStyle(primary: true)).disabled(!running)
        }.disabled(vm.current.error != nil)
        RecentLogs(connection: connection, source: .container(id: item.id, name: item.name))
    }
}

private struct RecentLogs: View {
    let connection: SSHSession
    let source: LogSource
    @Environment(Workspace.self) private var model
    @State private var vm = RecentLogsViewModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Palette.grid.frame(height: 1)
            HStack {
                Text(tr("Recent Logs")).font(.headline)
                Spacer()
                Button(tr("View All →")) { model.openLogs(source) }.buttonStyle(.plain).foregroundStyle(Palette.accent)
            }
            if let error = vm.logs.error { Notice(text: error) }
            else if let rows = vm.logs.value {
                if rows.isEmpty { Text(tr("No events available")).foregroundStyle(Palette.muted) }
                ForEach(rows.reversed()) { row in
                    VStack(alignment: .leading, spacing: 3) {
                        if let date = row.date {
                            Text(date, format: .dateTime.hour().minute().second()).foregroundStyle(Palette.muted)
                        }
                        Text(row.message).lineLimit(4).textSelection(.enabled)
                            .foregroundStyle((row.priority ?? 7) <= 3 ? Palette.red : Palette.text)
                    }.font(.codeDetail)
                    Palette.grid.frame(height: 1)
                }
            } else { ProgressView().controlSize(.small) }
        }.task(id: model.refreshID) {
            await vm.monitor(source, on: connection)
        }
    }
}
