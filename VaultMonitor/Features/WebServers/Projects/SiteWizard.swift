import SwiftUI

struct SiteWizard: View {
    let connection: SSHSession
    let folders: [String]
    @Environment(Workspace.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var vm = SiteWizardModel()

    var body: some View {
        @Bindable var vm = vm
        VStack(alignment: .leading, spacing: Spacing.panel) {
            HStack {
                Label(tr("New website"), systemImage: "globe").font(.dialogTitle)
                Spacer()
                Text(connection.server.name).foregroundStyle(Palette.muted)
            }
            HStack(spacing: Spacing.row) {
                let titles = [tr("Site and PHP"), tr("SSL and database"), tr("Review")]
                ForEach(titles.indices, id: \.self) { i in
                    HStack(spacing: Spacing.compact) {
                        Image(systemName: i < vm.step ? "checkmark.circle.fill" : "\(i+1).circle.fill")
                            .foregroundStyle(i <= vm.step ? Palette.accent : Palette.muted)
                        Text(titles[i]).font(.controlLabel).fixedSize()
                            .foregroundStyle(i == vm.step ? Palette.text : Palette.muted)
                        if i < 2 { Palette.border.frame(height: 1) }
                    }
                }
            }
            Group {
                switch vm.step {
                case 0: site
                case 1: services
                default: review
                }
            }.frame(maxWidth: .infinity, minHeight: 295, alignment: .topLeading)
            if let issue = vm.issue { Notice(text: issue) }
            HStack {
                Button(tr("Cancel")) { dismiss() }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
                Spacer()
                if vm.step > 0 {
                    Button(tr("Back")) { vm.step -= 1; vm.issue = nil }.buttonStyle(ActionStyle())
                }
                Button(vm.step == 2 ? tr("Create site") : tr("Next")) { vm.next() }
                    .buttonStyle(ActionStyle(primary: true)).disabled(model.changing || vm.host.isEmpty)
            }
        }
        .sheetBody(width: 638)
        .interactiveDismissDisabled(!vm.host.isEmpty)
        .onDisappear { vm.clearLogin() }
        .task {
            await vm.targets.poll { try await WebRequest(action: "targets").read([PHPDestination].self, on: connection) }
        }
        .modifier(ConfirmSheetAction(action: $vm.pending, connection: connection))
    }

    private var site: some View {
        @Bindable var vm = vm
        return VStack(alignment: .leading, spacing: Spacing.panel) {
            HStack(spacing: Spacing.row) {
                Field(label: tr("Domain")) { TextField("example.org", text: $vm.domain).formField() }
                Field(label: tr("Site directory")) {
                    Picker(tr("Site directory"), selection: $vm.folder) {
                        Text("sites-available/").tag("")
                        ForEach(folders, id: \.self) { Text($0 + "/").tag($0) }
                    }.labelsHidden().frame(maxWidth: .infinity, minHeight: LayoutMetrics.fieldHeight, alignment: .leading)
                }.frame(width: 220)
            }
            Field(label: tr("Document root")) {
                TextField("/var/www/" + (vm.host.isEmpty ? "example.org" : vm.host), text: $vm.root).formField()
            }
            Field(label: tr("PHP version and pool")) {
                HStack {
                    Picker("PHP", selection: $vm.pool) {
                        Text(tr("Static site")).tag("")
                        ForEach(vm.targets.value ?? []) { target in
                            Text(target.title + (target.live == false ? " · " + tr("Stopped") : ""))
                                .tag(target.id).disabled(target.live == false)
                        }
                    }.labelsHidden().frame(maxWidth: 240, alignment: .leading)
                    if vm.targets.loading { ProgressView().controlSize(.small) }
                    if let target = vm.selected {
                        Text(target.endpoint).font(.codeText).lineLimit(1).truncationMode(.middle)
                    }
                }
            }
            if let error = vm.targets.error { Notice(text: error) }
            else {
                Text(tr("Choose an existing pool. Create a dedicated pool in PHP-FPM first if needed."))
                    .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
            if !vm.host.isEmpty {
                Text(vm.site.linkPath).font(.codeText).foregroundStyle(Palette.muted).lineLimit(1).truncationMode(.middle)
            }
        }
    }

    private var services: some View {
        @Bindable var vm = vm
        return VStack(alignment: .leading, spacing: Spacing.row) {
            Toggle(tr("Enable HTTPS with Let’s Encrypt"), isOn: $vm.tls).toggleStyle(.checkbox)
            if vm.tls {
                TextField("admin@example.org", text: $vm.email).formField()
                HStack {
                    Toggle(tr("I agree to the terms"), isOn: $vm.terms).toggleStyle(.checkbox)
                    Link("Let’s Encrypt", destination: URL(string: "https://letsencrypt.org/repository/")!)
                }
                Text(tr("Certbot uses the webroot challenge. Point DNS to this server and make port 80 reachable."))
                    .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack(spacing: Spacing.panel) {
                Picker(tr("New database"), selection: $vm.database) {
                    Text(tr("None")).tag("")
                    Text("MySQL / MariaDB").tag("mysql")
                    Text("PostgreSQL").tag("postgres")
                }.frame(width: 285)
                if !vm.database.isEmpty {
                    TextField(tr("Database name"), text: $vm.dbName).formField()
                }
            }
            if !vm.database.isEmpty {
                Toggle(tr("Create a database user"), isOn: $vm.createUser).toggleStyle(.checkbox)
                if vm.createUser {
                    HStack(spacing: Spacing.control) {
                        Field(label: tr("Database user")) {
                            TextField("app_user", text: $vm.username).formField()
                        }
                        Field(label: tr("Password")) {
                            SecureField(tr("Password"), text: $vm.password).formField()
                        }
                        Field(label: tr("Confirm password")) {
                            SecureField(tr("Confirm password"), text: $vm.confirmation).formField()
                        }
                    }
                    Text(vm.database == "mysql"
                         ? tr("The new local user (@localhost) gets all privileges on this database without grant options.")
                         : tr("The new login role gets database privileges and can use and create objects in the public schema."))
                        .font(.caption).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(tr("Creates an empty database using the server’s local client. Manage users and grants in Databases."))
                        .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var review: some View {
        VStack(alignment: .leading, spacing: Spacing.panel) {
            Text(vm.summary).font(.codeText).lineSpacing(5).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading).padding(Spacing.row).panel()
            Text(tr("The directory will be created if missing. Its contents will be served by Nginx. The site gets its own access and error logs."))
            if vm.tls {
                Text(tr("If a later step fails, any issued certificate stays on the server.")).foregroundStyle(Palette.muted)
            }
        }.fixedSize(horizontal: false, vertical: true)
    }
}
