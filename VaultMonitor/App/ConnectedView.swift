import SwiftUI

struct ConnectedView: View {
    let connection: SSHSession
    @Environment(Workspace.self) private var model
    @AppStorage(WidgetPublisher.key) private var publishWidgets = false
    @AppStorage(Preferences.refreshKey) private var refreshSeconds = Preferences.defaultInterval
    private var needsStats: Bool {
        guard !model.sections.checkingSoftware, model.sections.inventory?.missing(.docker) != true else { return false }
        if model.page == .docker { return true }
        if case .container = model.inspection, model.inspectorVisible { return true }
        return false
    }

    var body: some View {
        let history = model.history
        @Bindable var ssh = model.guestSSH
        TerminalSplit(connection: connection, latest: history.latest) {
            switch model.page {
            case .dashboard: DashboardView(connection: connection, vm: model.sections.dashboard)
            case .services: ServicesView(connection: connection, uptime: history.latest?.uptime, vm: model.sections.services)
            case .hardware: HardwareView(connection: connection)
            case .problems: ProblemCenter(connection: connection)
            case .servers: ServersView(vm: model.servers)
            case .processes: ProcessesView(connection: connection, vm: model.sections.processes)
            case .terminal:
                if connection.profile.readOnly { Text(tr("This connection is read only.")) }
            case .packages: PackagesView(connection: connection, vm: model.sections.packages)
            case .docker: RequiresSoftware(.docker) { DockerView(connection: connection, docker: model.sections.docker) }
            case .vm: VMView(connection: connection, vm: model.sections.vm)
            case .users: UsersView(connection: connection, vm: model.sections.users)
            case .cron: CronView(connection: connection, vm: model.sections.cron)
            case .storage: StorageView(connection: connection, vm: model.sections.storage)
            case .samba: RequiresSoftware(.samba, .python) { SambaView(connection: connection, vm: model.sections.samba) }
            case .logs: LogsView(connection: connection, vm: model.sections.logs)
            case .files: FilesView(connection: connection)
            case .network: NetworkView(connection: connection, vm: model.sections.network)
            case .databases: DatabasesView(connection: connection, vm: model.sections.databases)
            case .web: WebServersView(connection: connection, vm: model.sections.web)
            case .history: RequiresSoftware(.python) { ConfigHistoryView(connection: connection, vm: model.sections.versions) }
            case .security: SecurityView(connection: connection, vm: model.sections.security)
            }
        }
        .sheet(item: $ssh.editor) { editor in
            VMSSHSettingsView(editor: editor, connection: connection)
        }
        .sheet(item: Binding(get: { model.files.editor }, set: { draft in
            if !model.access.locked { model.files.editor = draft }
        })) { draft in
            DocumentEditor(edit: draft, connection: connection) {
                guard model.files.editor === draft else { return }
                model.files.editor = nil
                model.files.refresh()
                if draft.check != nil { model.refreshID = UUID() }
            }
        }
        .onChange(of: publishWidgets ? history.latest?.date : nil, initial: true) {
            guard !model.windowClosed, model.session === connection else { return }
            if publishWidgets, !model.access.locked, let reading = history.latest {
                model.widgets.publish(ServerSnapshot(server: connection.server.name, sample: reading), readings: history.value ?? [])
            } else { model.widgets.clear() }
        }
        .modifier(PackageExecutionSheet(connection: connection))
        .onChange(of: model.pendingChange?.isAvailable()) {
            // A native alert can keep the button state it had at presentation.
            if model.pendingChange?.isAvailable() == false {
                model.pendingChange = nil
                model.error = tr("Unavailable")
            }
        }
        .alert(model.pendingChange?.title ?? "", isPresented: .init(get: { model.pendingChange != nil },
            set: { if !$0 { model.pendingChange = nil } }), presenting: model.pendingChange) { change in
            Button(tr("Cancel"), role: .cancel) {}
            Button(tr("Confirm"), role: change.destructive ? .destructive : nil) { model.apply(change, on: connection) }
                .disabled(!change.isAvailable())
        } message: { change in
            Text("\(connection.server.name) · \(connection.server.address)\n\(change.detail)")
        }
        .task(id: model.refreshID) {
            await model.sections.software.poll(revision: model.refreshID, freshFor: 60) {
                try await ServerSoftware(connection.read(ServerSoftware.command, cacheFor: 60))
            }
        }
        .task(id: needsStats) {
            if needsStats { await model.dockerHistory.update(on: connection) }
        }
        .task(id: "\(model.refreshID)-\(refreshSeconds)") {
            await history.monitor(on: connection, every: Preferences.interval(refreshSeconds))
        }
    }
}
