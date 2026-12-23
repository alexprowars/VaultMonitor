import SwiftUI

struct SiteActions: View {
    let connection: SSHSession
    let vm: SiteDetailsModel
    let data: SiteReport
    @Environment(Workspace.self) private var model
    @State private var dump: DumpTarget?
    @State private var linking = false
    @State private var navigation = DraftNavigation()
    private var web: WebServersViewModel { model.sections.web }
    private var root: String? { data.summary?.webRoot }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.panel) {
            switch vm.tab {
            case .settings: settings
            case .ssl: ssl
            case .databases: databases
            case .files: files
            case .backups: backups
            case .deploy: deployment
            default: EmptyView()
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
        .confirmDiscard(navigation)
            .padding(Spacing.panel).panel()
            .disabled(model.changing || web.nginx.busy)
            .sheet(item: $dump) { DatabaseDumps(target: $0, connection: connection) }
            .sheet(isPresented: $linking) { SiteDatabasePicker(connection: connection, vm: vm, data: data) }
    }

    @ViewBuilder private var settings: some View {
        Text("Nginx").font(.groupHeading)
        Text(vm.site.path).font(.codeText).textSelection(.enabled)
        if vm.site.enabled {
            Label(vm.site.linkPath, systemImage: "link").font(.codeDetail).textSelection(.enabled)
        }
        HStack {
            Button(tr("Edit configuration")) { web.nginx.open(vm.site, on: connection, workspace: model) }
                .buttonStyle(ActionStyle(primary: true))
            Button(tr("Test")) { web.nginx.validate(on: connection, workspace: model) }.buttonStyle(ActionStyle())
            Button(vm.site.enabled ? tr("Disable") : tr("Enable")) {
                model.propose { try vm.site.change() }
            }.buttonStyle(ActionStyle()).disabled(vm.site.issue != nil)
        }
        Divider()
        Text(tr("Tests the configuration and applies all pending changes."))
            .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        Button(tr("Reload")) {
            model.propose {
                RemoteChange(title: tr("Reload Nginx?"), detail: tr("Tests the configuration and applies all pending changes."),
                             command: NginxSite.reload, success: tr("Nginx reloaded."))
            }
        }.buttonStyle(ActionStyle())
    }

    @ViewBuilder private var ssl: some View {
        Text(tr("Certificate")).font(.groupHeading)
        if let info = data.summary, info.tls {
            Text(info.certificate ?? tr("Unknown")).font(.codeText).textSelection(.enabled)
            HStack {
                Text(tr("Expires"))
                if let date = info.expiryDate { Text(date, format: .dateTime.day().month().year().hour().minute()) }
                if let status = info.certificateStatus { StateLabel(status).monospacedDigit() }
            }
        } else {
            Text(tr("No explicit TLS configuration found for this domain.")).foregroundStyle(Palette.muted)
        }
        Button(tr("Manage certificates")) {
            web.certificates.query = data.summary?.certificate ?? data.domains.first ?? ""
            web.section = .ssl
        }.buttonStyle(ActionStyle(primary: true))
    }

    @ViewBuilder private var databases: some View {
        Text(tr("Databases")).font(.groupHeading)
        if data.metadataError == true {
            Notice(text: tr("Cannot read the site metadata. Check the JSON file and SSH account permissions."))
        } else if let link = data.database {
            Text(link.dump.title).font(.itemLabel).textSelection(.enabled)
            if let user = link.user { Label(user, systemImage: "person").textSelection(.enabled) }
            HStack {
                Button(tr("Tables")) { showDatabase(link, users: false) }
                Button(link.postgres ? tr("Roles") : tr("Users")) { showDatabase(link, users: true) }
                Button(tr("Database dumps")) { dump = link.dump }
            }.buttonStyle(ActionStyle())
            Button(tr("Unlink")) { model.propose { try vm.link(nil, to: data) } }.buttonStyle(ActionStyle())
        } else {
            Text(tr("No database linked.")).foregroundStyle(Palette.muted)
            if !data.domains.isEmpty {
                Button(tr("Link database")) { linking = true }.buttonStyle(ActionStyle(primary: true))
            }
        }
        Button(tr("Open Databases")) { model.page = .databases }.buttonStyle(ActionStyle())
    }

    private func showDatabase(_ link: SiteDatabaseLink, users: Bool) {
        let databases = model.sections.databases
        let sql = link.postgres ? databases.postgres : databases.mysql
        navigation.request(dirty: sql.hasDraft) {
            databases.engine = link.postgres ? 1 : 0
            sql.clearDraft()
            sql.section = users ? 1 : 0
            sql.query = users ? link.user ?? "" : ""
            sql.selected = users ? "" : link.name
            model.page = .databases
        }
    }

    @ViewBuilder private var files: some View {
        Text(tr("Document root")).font(.groupHeading)
        if let root {
            Text(root).font(.codeText).textSelection(.enabled)
            HStack {
                Button(tr("Open in Files")) { openFiles(root) }.buttonStyle(ActionStyle(primary: true))
                Button(tr("Terminal")) {
                    model.newTab(title: data.domains.first ?? vm.site.id,
                                 command: "cd " + RemoteTool.quoted(root) + " && exec \"$SHELL\" -i")
                }.buttonStyle(ActionStyle())
            }
        } else {
            Text(tr("No unique absolute document root found.")).foregroundStyle(Palette.muted)
        }
        Button(tr("Configuration folder")) { openFiles(FilePath.parent(vm.site.path)) }.buttonStyle(ActionStyle())
    }

    private func openFiles(_ folder: String) {
        model.files.remote.add(folder)
        model.page = .files
    }

    @ViewBuilder private var backups: some View {
        Text(tr("Configuration versions")).font(.groupHeading)
        Text(vm.site.path).font(.codeText).textSelection(.enabled)
        Button(tr("Change History")) {
            model.sections.versions.query = vm.site.path
            model.page = .history
        }.buttonStyle(ActionStyle())
        Divider()
        if let database = data.database {
            Text(database.dump.title).font(.itemLabel)
            Button(tr("Database dumps")) { dump = database.dump }.buttonStyle(ActionStyle())
        } else {
            Button(tr("Link database")) { vm.tab = .databases }.buttonStyle(ActionStyle())
        }
        Text(tr("Configuration history and dumps do not include site files."))
            .font(.detailText).foregroundStyle(Palette.muted)
    }

    @ViewBuilder private var deployment: some View {
        Text(tr("Deployment")).font(.groupHeading)
        if let root {
            Text(root).font(.codeText).textSelection(.enabled)
            if let releases = data.releases {
                ForEach(releases.choices, id: \.name) { release in
                    HStack {
                        Text(release.name).font(.codeText).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        if release.name == releases.active {
                            StateLabel(.init(tr("Current release"), .active))
                        } else {
                            Button(tr("Activate")) { model.propose { try vm.activate(release, in: data) } }
                                .buttonStyle(ActionStyle()).disabled(vm.site.issue != nil)
                        }
                    }
                }
                Button(tr("Upload via SFTP")) { openFiles(FilePath.parent(releases.link) + "/releases") }
                    .buttonStyle(ActionStyle())
            } else if vm.report.loading {
                ProgressView().controlSize(.small)
            } else {
                Text(tr("To switch prepared releases, use a current link to releases/<version> with a document root of current or current/public."))
                    .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                Button(tr("Upload via SFTP")) { openFiles(root) }.buttonStyle(ActionStyle())
            }
        }
        Button(tr("Edit configuration")) { web.nginx.open(vm.site, on: connection, workspace: model) }
            .buttonStyle(ActionStyle())
    }
}

private struct SiteDatabasePicker: View {
    let connection: SSHSession
    let vm: SiteDetailsModel
    let data: SiteReport
    @State private var engine = 0
    @State private var mysql = SQLViewModel(postgres: false)
    @State private var postgres = SQLViewModel(postgres: true)
    @State private var pending: RemoteChange?
    @State private var issue: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(Workspace.self) private var model
    private var sql: SQLViewModel { engine == 0 ? mysql : postgres }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.row) {
            Text(tr("Link database")).font(.dialogTitle)
            Text(data.domains.joined(separator: ", ")).lineLimit(1)
            PanelTabs(section: $engine, titles: ["MySQL / MariaDB", "PostgreSQL"])
            let grid = RecordGrid(columns: [.init(tr("Database"), weight: 1)], actionsWidth: LayoutMetrics.rowActionSize)
            RecordList(rows: sql.filtered.filter { !$0.protected }, error: sql.rows.error, loading: sql.rows.loading,
                       filtered: !sql.query.isEmpty, header: { grid.header }) { entry in
                grid.row {
                    Text(entry.name).font(.rowTitle).help(entry.name)
                } commands: {
                    IconButton("link", tr("Link database"), subject: entry.name) {
                        let link = SiteDatabaseLink(engine: engine == 0 ? "mysql" : "postgres", name: entry.name)
                        do { pending = try vm.link(link, to: data) }
                        catch { issue = error.localizedDescription }
                    }.disabled(model.changing)
                }.recordInsets()
            }.frame(height: 230)
            if let issue { Notice(text: issue) }
            Button(tr("Cancel")) { dismiss() }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
        }.sheetBody(width: 480)
            .task(id: engine) { await sql.load(on: connection, revision: model.refreshID) }
            .modifier(ConfirmSheetAction(action: $pending, connection: connection))
    }
}

struct SiteLogView: View {
    let stats: SiteStatistics
    @Environment(Workspace.self) private var model
    @State private var query = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.control) {
            HStack {
                SearchBox(query: $query, hint: tr("Status or request path"))
                Button(tr("Nginx logs")) { model.openLogs(.journal("nginx.service")) }.buttonStyle(ActionStyle())
            }
            if let events = stats.events {
                Text(tr("Last 100 requests · query strings omitted")).font(.detailText).foregroundStyle(Palette.muted)
                let filtered = events.filter { query.isEmpty || $0.request.localizedCaseInsensitiveContains(query) || String($0.status).contains(query) }
                if filtered.isEmpty { Text(tr("No matches")).foregroundStyle(Palette.muted) }
                ForEach(filtered.indices, id: \.self) { i in
                    let event = filtered[i]
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.control) {
                        if let time = event.time {
                            Text(Date(timeIntervalSince1970: time), format: .dateTime.hour().minute().second())
                                .foregroundStyle(Palette.muted)
                        }
                        Text(String(event.status)).foregroundStyle(event.status >= 500 ? Palette.red :
                            event.status >= 400 ? Palette.amber : Palette.green)
                        Text(event.request).textSelection(.enabled).lineLimit(2).truncationMode(.middle)
                    }.font(.codeDetail)
                    Divider()
                }
            } else if stats.issue == nil { ProgressView() }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(Spacing.row).panel()
    }
}
