import SwiftUI

struct ConnectedView: View {
    let connection: SSHSession
    @Environment(Workspace.self) private var model
    @AppStorage(Preferences.refreshKey) private var refreshSeconds = Preferences.defaultInterval
    private var needsStats: Bool {
        guard !model.sections.checkingSoftware, model.sections.inventory?.missing(.docker) != true else { return false }
        if model.page == .docker { return true }
        if case .container = model.inspection, model.inspectorVisible { return true }
        return false
    }

    var body: some View {
        let history = model.history
        TerminalSplit(connection: connection, latest: history.latest) {
            switch model.page {
            case .dashboard: DashboardView(connection: connection, vm: model.sections.dashboard)
            case .services: ServicesView(connection: connection, uptime: history.latest?.uptime, vm: model.sections.services)
            case .servers: ServersView(vm: model.servers)
            case .processes: ProcessesView(connection: connection, vm: model.sections.processes)
            case .terminal: EmptyView() // The shared terminal fills the workspace.
            case .packages: PackagesView(connection: connection, vm: model.sections.packages)
            case .docker: RequiresSoftware(.docker) { DockerView(connection: connection, docker: model.sections.docker) }
            case .users: UsersView(connection: connection, vm: model.sections.users)
            case .cron: CronView(connection: connection, vm: model.sections.cron)
            case .storage: StorageView(connection: connection, vm: model.sections.storage)
            case .samba: RequiresSoftware(.samba, .python) { SambaView(connection: connection, vm: model.sections.samba) }
            case .logs: LogsView(connection: connection, vm: model.sections.logs)
            case .files: FilesView(connection: connection)
            case .network: NetworkView(connection: connection, vm: model.sections.network)
            case .firewall: RequiresSoftware(.ufw) { FirewallView(connection: connection, vm: model.sections.firewall) }
            case .databases: DatabasesView(connection: connection, vm: model.sections.databases)
            case .web: WebServersView(connection: connection, vm: model.sections.web)
            case .ssl: RequiresSoftware(.certbot) { CertificatesView(connection: connection, vm: model.sections.certificates) }
            case .history: RequiresSoftware(.python) { ConfigHistoryView(connection: connection, vm: model.sections.versions) }
            case .security: SecurityView(connection: connection, vm: model.sections.security)
            }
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
        .sheet(item: Binding(get: { model.packageJob }, set: { newJob in
            // A UI lock detaches the sheet. Keep the PTY alive until the job actually finishes.
            if newJob == nil && !model.access.locked {
                model.packageJob?.shell.stop()
                model.packageJob = nil
                model.refreshID = UUID()
            }
        })) { job in
            PackageExecution(job: job, connection: connection)
        }
        .alert(model.pendingChange?.title ?? "", isPresented: .init(get: { model.pendingChange != nil },
            set: { if !$0 { model.pendingChange = nil } }), presenting: model.pendingChange) { change in
            Button(tr("Cancel"), role: .cancel) {}
            Button(tr("Confirm"), role: change.destructive ? .destructive : nil) { model.apply(change, on: connection) }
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
