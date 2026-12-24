import SwiftUI

struct ServicesView: View {
    let connection: SSHSession
    var uptime: Double? = nil
    @Environment(Workspace.self) private var model
    @Bindable var vm: ServicesViewModel
    var filter = DashboardFilter()
    @State private var target: ServiceRow?
    @State private var action: Debian.ServiceAction = .start

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.row) {
            if !vm.summary {
                toolbar
            }
            if vm.summary || vm.section == 0 {
                systemd
            } else {
                RequiresSoftware(.supervisor, .python) {
                    SupervisorView(connection: connection, vm: vm.supervisor)
                }
            }
        }
        .onChange(of: vm.section) { model.inspection = nil }
    }

    private var toolbar: some View {
        @Bindable var supervisor = vm.supervisor
        let systemd = vm.section == 0
        let loading = systemd ? vm.records.loading : vm.supervisor.records.loading
        return PanelToolbar {
            PanelTabs(.primary, section: $vm.section, titles: ["systemd", "Supervisor"])
        } trailing: {
            if loading || model.changing { ProgressView().controlSize(.small) }
            Text(systemd ? tr("Services · \(String(vm.visible.count))") : tr("Processes · \(String(vm.supervisor.visible.count))"))
                .monospacedDigit().foregroundStyle(Palette.muted).fixedSize()
            SearchBox(query: systemd ? $vm.query : $supervisor.query,
                      hint: systemd ? tr("Service name or status") : tr("Process, group, PID or status"))
                .frame(minWidth: 188, maxWidth: 290)
            IconButton("arrow.clockwise", tr("Refresh")) { model.refreshID = UUID() }
                .disabled(loading || model.changing)
        }
    }

    private var systemd: some View {
        let rows = vm.summary ? vm.visible.filter(filter.matches) : vm.visible
        let selected = model.inspectorVisible ? model.inspection?.id : nil
        let grid = RecordGrid(columns: [
            .init(tr("Service"), weight: 40, minimum: vm.summary ? 80 : 0),
            .init(tr("Status"), weight: 31, minimum: vm.summary ? 75 : 0),
            .init(tr("Since"), weight: 29, minimum: vm.summary ? 57 : 0, numeric: true)
        ], actionsWidth: vm.summary ? 99 : 140)
        return Group {
            if vm.summary {
                VStack(spacing: 0) {
                    PanelHeading(title: filter.title(tr("Services"))) { model.page = .services }
                    grid.header.font(.detailLabel).foregroundStyle(Palette.muted)
                        .padding(.horizontal, Spacing.compact)
                        .listRowSurface(header: true, height: LayoutMetrics.tableHeaderHeight)
                    if let error = vm.records.error {
                        PanelMessage(message: error, failed: true)
                    } else if rows.isEmpty {
                        PanelMessage(message: vm.records.loading ? tr("Loading…") : tr("No services found"))
                    } else {
                        SummaryRows(rows: rows, selected: selected) { service in
                            row(service, grid: grid)
                        }
                    }
                }.padding(Spacing.compact).panel()
            } else {
                RecordList(rows: rows, error: vm.records.error, loading: vm.records.loading,
                           filtered: !vm.query.isEmpty, emptyMessage: tr("No services found"),
                           selected: selected, rowStyle: .singleLine, header: { grid.header }) { service in
                    row(service, grid: grid)
                }
            }
        }
        .task(id: model.refreshID) {
            // Summary widgets share the dashboard's single session feed.
            if !vm.summary { await vm.load(on: connection, revision: model.refreshID) }
        }
        .alert("\(action.label) \(target?.id ?? "")?", isPresented: .init(get: { target != nil },
                                                                          set: { if !$0 { target = nil } }), presenting: target) { service in
            Button(tr("Cancel"), role: .cancel) {}
            Button(action.label, role: action == .start ? nil : .destructive) {
                vm.run(action, for: service, on: connection, workspace: model)
            }.disabled(model.changing || !vm.canRun(action, for: service))
        } message: { _ in
            Text(tr("Server \(connection.server.name) · \(connection.server.address). Changing the service state may interrupt related applications."))
        }
    }

    private func row(_ service: ServiceRow, grid: RecordGrid) -> some View {
        grid.row(open: { model.inspect(.service(service)) }) {
            Label {
                Text(service.name).font(.rowTitle).truncationMode(.middle).help(service.id)
            } icon: {
                Image(systemName: service.symbol).font(.panelSymbol).foregroundStyle(Palette.symbol)
                    .frame(width: LayoutMetrics.rowIconWidth)
            }
            StateLabel(service.displayStatus).help(service.status)
            ViewThatFits(in: .horizontal) {
                Text(service.elapsed(at: uptime)).fixedSize()
                Text(service.elapsed(at: uptime, compact: true))
            }
        } commands: {
            if vm.busy == service.id { ProgressView().controlSize(.small) }
            else { controls(service) }
        }
    }

    private func controls(_ service: ServiceRow) -> some View {
        HStack(spacing: Spacing.small) {
            if !vm.summary {
                IconButton(service.autoStart ? "power.circle.fill" : "power.circle", service.bootAction,
                           subject: service.name + " · " + service.bootTitle) {
                    model.propose { try vm.bootChange(for: service) }
                }.disabled(!service.configurable || model.changing)
                CommandDivider()
            }
            ServiceControls(name: service.name, supports: service.supports) { operation in
                action = operation
                target = service
            }
        }
    }
}

struct ServiceControls: View {
    let name: String
    let supports: (Debian.ServiceAction) -> Bool
    let perform: (Debian.ServiceAction) -> Void
    @Environment(Workspace.self) private var model

    var body: some View {
        ForEach(Debian.ServiceAction.allCases) { operation in
            IconButton(operation.symbol, operation.label, subject: name) { perform(operation) }
                .disabled(model.changing || !supports(operation))
        }
    }
}
