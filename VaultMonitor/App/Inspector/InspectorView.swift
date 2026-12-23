import SwiftUI

struct InspectorView: View {
    let connection: SSHSession
    let latest: Reading?
    @Environment(Workspace.self) private var model

    var body: some View {
        ScrollView {
            InspectorContents(connection: connection, latest: latest)
                .id(model.inspection?.id).padding(Spacing.section)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .panel().clipShape(RoundedRectangle(cornerRadius: LayoutMetrics.panelRadius))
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
                let services = model.page == .dashboard ? model.sections.serviceSummary : model.sections.services
                let row = services.records.value?.first { $0.id == item.id }
                if row == nil && services.records.value != nil && services.records.error == nil {
                    title(item.name, item.symbol)
                    Notice(text: tr("The service is unavailable."))
                } else {
                    serviceInfo(row ?? vm.unit.value?.service ?? item, list: services)
                        .onChange(of: vm.unit.updated) {
                            if let unit = vm.unit.value?.service, unit.id == item.id { services.updateFromInspector(unit) }
                        }
                        .task(id: model.refreshID) {
                            await vm.monitor(item, on: connection)
                        }
                }
            case .container(let item):
                let containers = model.sections.docker.containers
                if let row = containers.value?.first(where: { $0.id == item.id }) {
                    containerInfo(row)
                } else if containers.loading && containers.value == nil {
                    ProgressView(tr("Loading…"))
                } else {
                    title(item.name, "cube")
                    Notice(text: containers.error ?? tr("The container no longer exists."))
                }
            case .process(let item):
                let row = vm.process.value ?? item
                title(row.name, "waveform.path.ecg", status: .init(row.state, .neutral))
                fields([("PID", String(row.id)), (tr("User"), row.user), ("CPU", Format.percent(row.cpu)),
                        (tr("Memory"), Format.bytes(row.memory))])
                if let error = vm.process.error { Notice(text: error) }
                if item.id > 1 {
                    Button(tr("Terminate Process")) {
                        model.propose {
                            try model.sections.processes.termination(of: item)
                                .requiring { [weak process = vm.process] in process != nil && process?.error == nil }
                        }
                    }.buttonStyle(ActionStyle(destructive: true))
                    .disabled(vm.process.error != nil || !model.sections.processes.canTerminate(item))
                    .task(id: model.refreshID) {
                        await vm.monitor(item, on: connection)
                    }
                }
            case .details(let name, let symbol, _, let status, let values):
                title(name, symbol, status: status?())
                fields(values())
            case nil:
                title(connection.server.name, "server.rack", status: .init(tr("Connected"), .active))
                fields([(tr("Address"), connection.server.address), (tr("OS"), latest?.os ?? "—"), (tr("Kernel"), latest?.kernel ?? "—"),
                        (tr("Uptime"), latest.map { Format.uptime($0.uptime) } ?? "—"), ("CPU", Format.percent(latest?.cpu)),
                        (tr("Memory"), Format.percent(latest?.memoryPercent)), (tr("Disk"), Format.percent(latest?.diskPercent))])
                Text(tr("Select a service, process, container or another item to view details."))
                    .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                RecentLogs(connection: connection, source: .journal(nil))
            }
        }.frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func title(_ text: String, _ icon: String, status: StatusPresentation? = nil,
                       health: StatusPresentation? = nil) -> some View {
        HStack(spacing: Spacing.compact) {
            Glyph(name: icon, color: Palette.symbol)
            VStack(alignment: .leading, spacing: Spacing.tight) {
                Text(text).font(.dialogTitle).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                if let status { StateLabel(status) }
                if let health { StateLabel(health).font(.detailText) }
            }
            Spacer(minLength: 0)
            IconButton("sidebar.right", tr("Hide Inspector")) { model.inspectorVisible = false }
        }
    }

    private func fields(_ values: [(String, String)]) -> some View {
        VStack(spacing: 0) {
            ForEach(values.indices, id: \.self) { i in
                let field = values[i]
                Hairline()
                HStack(alignment: .firstTextBaseline, spacing: Spacing.small) {
                    Text(field.0).foregroundStyle(Palette.muted).frame(width: 87, alignment: .leading)
                    Text(field.1.isEmpty ? "—" : field.1).textSelection(.enabled).monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.padding(.vertical, Spacing.small)
            }
        }
    }

    @ViewBuilder private func serviceInfo(_ item: ServiceRow, list: ServicesViewModel) -> some View {
        let f = vm.unit.value?.fields ?? [:]
        let ram = f["MemoryCurrent"].flatMap(Double.init).flatMap { $0 >= 0 && $0 < 1e19 ? Format.bytes($0) : nil }
        title(item.name, item.symbol, status: item.displayStatus)
        fields([(tr("Service"), item.id), (tr("Start at boot"), item.bootTitle),
                (tr("Time in state"), item.elapsed(at: latest?.uptime)), ("PID", f["MainPID"] ?? "—"), (tr("Memory"), ram ?? "—"),
                ("CPU · PID", Format.percent(f["CPU"].flatMap(Double.init)))])
        if let message = vm.unit.error { Notice(text: message) }
        HStack(spacing: Spacing.small) {
            ForEach(Debian.ServiceAction.allCases.filter { item.supports($0) }) { action in
                Button(action.label) {
                    model.propose { try vm.serviceChange(action, for: item, in: list) }
                }.buttonStyle(ActionStyle(primary: action != .stop)).disabled(!list.canRun(action, for: item))
            }
        }.disabled(model.changing || vm.unit.error != nil)
        RecentLogs(connection: connection, source: .journal(item.id))
    }

    @ViewBuilder private func containerInfo(_ item: ContainerRow) -> some View {
        let docker = model.sections.docker
        let current: @MainActor () -> Bool = { [weak docker] in docker?.isCurrent(item) == true }
        let samples = model.dockerHistory.samples(for: item.id)
        let running = item.state == "running"
        title(item.name, "cube", status: item.displayStatus, health: item.healthStatus)
        fields([(tr("Image"), item.image), (tr("Status"), item.runtimeTitle), (tr("Ports"), item.ports),
                (tr("Memory"), samples.last?.ram ?? "—"), (tr("Network"), samples.last?.network ?? "—"),
                (tr("Disk"), samples.last?.disk ?? "—")])
        if let message = docker.containers.error ?? model.dockerHistory.error { Notice(text: message) }
        if running { ResourceGraphs(samples: samples, height: 46) }
        HStack {
            ContainerControls(item: item, isAvailable: current)
            Spacer()
            Button(tr("Terminal")) {
                if current() { model.openShell(in: item) }
            }.buttonStyle(ActionStyle(primary: true)).disabled(!running)
        }.disabled(!current())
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
            Hairline()
            HStack {
                Text(tr("Recent Logs")).font(.groupHeading)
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
                    Hairline()
                }
            } else { ProgressView().controlSize(.small) }
        }.task(id: model.refreshID) {
            await vm.monitor(source, on: connection)
        }
    }
}
