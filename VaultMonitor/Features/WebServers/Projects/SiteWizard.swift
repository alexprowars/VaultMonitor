import SwiftUI

struct SiteWizard: View {
    let connection: SSHSession
    let folders: [String]
    @Environment(Workspace.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var vm = SiteWizardModel()
    @State private var packagePresenter = UUID()

    var body: some View {
        @Bindable var vm = vm
        VStack(alignment: .leading, spacing: Spacing.panel) {
            HStack {
                Label(tr("New website"), systemImage: "globe").font(.dialogTitle)
                Spacer()
                Text(connection.server.name).foregroundStyle(Palette.muted)
            }
            HStack(spacing: Spacing.compact) {
                let titles = [tr("Project"), tr("Application"), tr("HTTPS and access"), tr("Preview")]
                ForEach(titles.indices, id: \.self) { i in
                    HStack(spacing: Spacing.small) {
                        Image(systemName: i < vm.step ? "checkmark.circle.fill" : "\(i+1).circle.fill")
                            .foregroundStyle(i <= vm.step ? Palette.accent : Palette.muted)
                        Text(titles[i]).font(.controlLabel).fixedSize()
                        if i < titles.count - 1 { Palette.border.frame(height: 1) }
                    }
                }
            }
            Divider()
            ScrollView {
                Group {
                    switch vm.step {
                    case 0: site
                    case 1: application
                    case 2: nginx
                    default: review
                    }
                }.frame(maxWidth: .infinity, alignment: .topLeading).padding(.trailing, 8)
            }.id(vm.step).frame(height: 355)
            if let issue = vm.issue { Notice(text: issue) }
            HStack {
                Button(tr("Cancel")) { dismiss() }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
                Spacer()
                if vm.step > 0 {
                    Button(tr("Back")) { vm.step -= 1; vm.issue = nil; vm.preview.reset() }.buttonStyle(ActionStyle())
                }
                Button(vm.step == 3 ? tr("Create site") : tr("Next")) { vm.next() }
                    .buttonStyle(ActionStyle(primary: true)).disabled(model.changing || model.packageJob != nil || vm.host.isEmpty ||
                        (vm.step == 1 && (vm.catalog.loading || vm.missingDependencies)) ||
                        (vm.step == 2 && !vm.canReview) ||
                        (vm.step == 3 && (vm.preview.value == nil || vm.preview.error != nil || vm.preview.loading)))
            }
        }
        .sheetBody(width: 698)
        .interactiveDismissDisabled(!vm.host.isEmpty)
        .onDisappear { vm.clearSecrets() }
        .task(id: model.refreshID) { await vm.load(on: connection) }
        .modifier(PackageExecutionSheet(connection: connection, presenter: packagePresenter))
        .modifier(ConfirmSheetAction(action: $vm.pending, connection: connection))
    }

    private var site: some View {
        @Bindable var vm = vm
        return VStack(alignment: .leading, spacing: Spacing.panel) {
            HStack {
                Picker(tr("Project type"), selection: $vm.kind) {
                    ForEach(SiteKind.allCases, id: \.self) { Text($0.title).tag($0) }
                }.fixedSize()
                if vm.kind == .laravel {
                    Picker("Laravel", selection: $vm.installLaravel) {
                        Text(tr("Existing project")).tag(false)
                        Text(tr("Install Laravel")).tag(true)
                    }.labelsHidden().pickerStyle(.segmented).fixedSize()
                }
                Spacer()
                if vm.catalog.loading { ProgressView().controlSize(.small) }
            }
            if vm.installingLaravel {
                hint(tr("Choose an empty or new folder. Composer installs Laravel after you confirm the preview."))
            } else {
                hint(vm.kind.description)
            }
            if let error = vm.catalog.error { Notice(text: error) }
            HStack(spacing: Spacing.row) {
                Field(label: tr("Domain")) { TextField("example.org", text: $vm.domain).formField() }
                Field(label: tr("Site directory")) {
                    SiteDirectoryPicker(folders: folders, selection: $vm.folder)
                        .frame(maxWidth: .infinity, minHeight: LayoutMetrics.fieldHeight, alignment: .leading)
                }.frame(width: 220)
            }
            HStack(spacing: Spacing.row) {
                Field(label: tr("Domain aliases")) {
                    TextField("shop.example.org, store.example.org", text: $vm.aliases).formField()
                }
                Toggle(vm.host.hasPrefix("www.") ? tr("Add non-www alias") : tr("Add www alias"), isOn: $vm.includeWWW)
                    .padding(.top, 19)
            }
            if vm.canonical != "none" {
                hint(tr("Removing this alias also turns off the www redirect."))
            }
            if vm.kind.needsFiles {
                Field(label: vm.kind.framework || vm.kind == .node ? tr("Project directory") : tr("Document root")) {
                    TextField("/var/www/" + (vm.host.isEmpty ? "example.org" : vm.host), text: $vm.root).formField()
                    if vm.kind.framework {
                        Text("→ " + vm.publicPath).font(.codeText).foregroundStyle(Palette.muted).textSelection(.enabled)
                    }
                    if vm.root.hasPrefix("/home/") {
                        hint(tr("Nginx needs access to the parent folders and read access to site files. VaultMonitor leaves home directory permissions unchanged."))
                    }
                }
            }
            if !vm.host.isEmpty {
                Text(vm.site.linkPath).font(.codeText).foregroundStyle(Palette.muted).lineLimit(1).truncationMode(.middle)
            }
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.detailText).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
    }

    private var application: some View {
        @Bindable var vm = vm
        return VStack(alignment: .leading, spacing: Spacing.panel) {
            if vm.kind.usesPHP { phpSettings }
            if vm.userAllowed {
                HStack {
                    Toggle(tr("Create a system user"), isOn: $vm.dedicatedUser)
                    if vm.dedicatedUser {
                        TextField(vm.suggestedName, text: $vm.systemUser).formField().frame(maxWidth: 240)
                    }
                }
                if vm.dedicatedUser {
                    hint(tr("Creates a non-login account. Existing project files keep their owners."))
                }
            }
            switch vm.kind {
            case .laravel:
                if vm.needsComposer { installOffer(.composer) }
                HStack(spacing: Spacing.section) {
                    Toggle(tr("Queue worker"), isOn: $vm.queue)
                    Toggle(tr("Scheduler every minute"), isOn: $vm.scheduler)
                }
                if vm.managesProcesses { processSettings }
                hint(vm.installingLaravel
                     ? tr("The wizard sets up .env, generates an application key and runs migrations before starting the selected services.")
                     : tr("Grant write access to storage and bootstrap/cache."))
            case .wordpress:
                if vm.catalog.value?.wordpress == false { Notice(text: tr("Install WP-CLI on the server first.")) }
                HStack {
                    Field(label: tr("WordPress administrator")) { TextField("admin", text: $vm.wpAdmin).formField() }
                    Field(label: tr("Email")) { TextField("", text: $vm.wpEmail, prompt: Text(verbatim: "admin@example.org")).formField() }
                    Field(label: tr("Admin password")) { SecureField(tr("Password"), text: $vm.wpPassword).formField() }
                }
            case .node:
                if vm.catalog.value?.node == false { Notice(text: tr("Install Node.js on the server first.")) }
                HStack {
                    Field(label: tr("Entry file")) { TextField("server.js", text: $vm.entry).formField() }
                    Field(label: tr("Local port")) { TextField("3000", text: $vm.port).formField() }.frame(width: 150)
                }
                processSettings
                hint(tr("The service starts on 127.0.0.1 and restarts automatically. Install application dependencies first."))
            case .docker:
                Picker(tr("Published port"), selection: $vm.dockerPort) {
                    Text(tr("Select a container")).tag(0)
                    ForEach(vm.catalog.value?.ports ?? [], id: \.port) { item in
                        Text(item.name + " · 127.0.0.1:" + String(item.port)).tag(item.port)
                    }
                }
                hint(tr("Only unique TCP bindings on 127.0.0.1 or 0.0.0.0 are available."))
            case .proxy, .redirect:
                Field(label: vm.kind == .redirect ? tr("Destination URL") : tr("Upstream URL")) {
                    TextField(vm.kind == .redirect ? "https://example.org" : "http://127.0.0.1:8080", text: $vm.destination).formField()
                }
                hint(vm.kind.description)
            default: EmptyView()
            }
            if vm.kind.needsFiles {
                Divider()
                database
            }
        }
    }

    private var processSettings: some View {
        @Bindable var vm = vm
        return VStack(alignment: .leading, spacing: Spacing.control) {
            Picker(tr("Run with"), selection: $vm.processManager) {
                Text("systemd").tag(SiteProcessManager.systemd)
                Text("Supervisor").tag(SiteProcessManager.supervisor)
            }.pickerStyle(.segmented).fixedSize()
            if vm.needsSupervisor {
                installOffer(.supervisor)
            } else if vm.supervisorUnavailable {
                HStack {
                    Notice(text: tr("Check that Supervisor is running and accessible to this SSH user."))
                    refreshSoftware
                }
            }
        }
    }

    private func installOffer(_ component: ServerComponent) -> some View {
        HStack(spacing: Spacing.control) {
            Label(tr("\(component.rawValue) is not installed"), systemImage: "exclamationmark.triangle")
                .foregroundStyle(Palette.amber).font(.detailText)
            Spacer()
            if let plan = model.sections.inventory?.plan(for: component) {
                InstallSoftwareButton(plan: plan, label: plan.title, beforeInstall: { vm.issue = nil }, presenter: packagePresenter)
            }
            refreshSoftware
        }
    }

    private var refreshSoftware: some View {
        Button(tr("Refresh")) {
            vm.issue = nil
            model.refreshID = UUID()
        }.buttonStyle(ActionStyle()).disabled(vm.catalog.loading || model.sections.software.loading)
    }

    private var phpSettings: some View {
        @Bindable var vm = vm
        return VStack(alignment: .leading, spacing: Spacing.control) {
            HStack {
                Picker(tr("PHP version and pool"), selection: $vm.pool) {
                    Text(tr("New dedicated pool")).tag("")
                    if vm.catalog.value?.targets.isEmpty == false { Divider() }
                    ForEach(vm.catalog.value?.targets ?? []) { target in
                        Text(target.title + (target.live == false ? " · " + tr("Stopped") : ""))
                            .tag(target.id).disabled(target.live == false)
                    }
                }
                if vm.catalog.loading { ProgressView().controlSize(.small) }
            }
            if let error = vm.catalog.error {
                Notice(text: error)
                Button(tr("Retry")) { Task { await vm.load(on: connection) } }.disabled(vm.catalog.loading)
            } else if vm.catalog.value?.targets.isEmpty == true {
                hint(tr("No local PHP-FPM pools found."))
            }
            if vm.newPool {
                HStack {
                    Picker("PHP", selection: $vm.poolVersion) {
                        if vm.poolVersion.isEmpty { Text("—").tag("") }
                        ForEach(vm.catalog.value?.versions ?? [], id: \.self) { Text($0).tag($0) }
                    }.fixedSize()
                    Text(tr("Pool name"))
                    TextField(vm.suggestedName, text: $vm.poolName).formField()
                }
                if vm.catalog.value?.versions.isEmpty == true { Notice(text: tr("Select an installed PHP-FPM version.")) }
            } else if let selected = vm.selected {
                Text(selected.endpoint).font(.codeText).foregroundStyle(Palette.muted)
                hint(tr("Sites using this pool run as the same system user."))
            }
        }
    }

    private var database: some View {
        @Bindable var vm = vm
        return VStack(alignment: .leading, spacing: Spacing.control) {
            HStack(spacing: Spacing.panel) {
                Picker(tr("New database"), selection: $vm.database) {
                    Text(vm.installingLaravel ? "SQLite" : tr("None")).tag("")
                    Text("MySQL / MariaDB").tag("mysql")
                    Text("PostgreSQL").tag("postgres")
                }.fixedSize().disabled(vm.kind == .wordpress)
                if !vm.database.isEmpty {
                    TextField(tr("Database name"), text: $vm.dbName).formField()
                }
            }
            if !vm.database.isEmpty {
                if !vm.requiresLogin {
                    Toggle(tr("Create a database user"), isOn: $vm.createUser).toggleStyle(.checkbox)
                }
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

    private var nginx: some View {
        @Bindable var vm = vm
        return VStack(alignment: .leading, spacing: Spacing.panel) {
            HStack {
                Toggle("HTTPS", isOn: $vm.tls)
                if vm.tls {
                    Picker(tr("Certificate"), selection: $vm.certificate) {
                        Text(tr("New Let’s Encrypt certificate")).tag("")
                        ForEach(vm.catalog.value?.certificates ?? [], id: \.self) { Text($0).tag($0) }
                    }
                }
            }
            if vm.tls {
                if vm.certificate.isEmpty {
                    HStack {
                        TextField(tr("Email"), text: $vm.email, prompt: Text(verbatim: "admin@example.org")).formField()
                        Toggle(tr("I agree to the terms"), isOn: $vm.terms)
                        Link("Let’s Encrypt", destination: URL(string: "https://letsencrypt.org/repository/")!)
                    }
                    hint(tr("Certbot uses the webroot challenge. Point DNS to this server and make port 80 reachable."))
                } else {
                    certificateDetails
                }
                HStack(spacing: Spacing.section) {
                    Toggle("HTTP → HTTPS", isOn: $vm.forceHTTPS)
                    Toggle("HTTP/2", isOn: $vm.http2).disabled(vm.catalog.value?.http2 != true)
                    Toggle("HTTP/3", isOn: $vm.http3).disabled(vm.catalog.value?.http3 != true)
                }
                if vm.http3 { hint(tr("HTTP/3 needs UDP port 443.")) }
            }
            Picker(tr("Domain redirect"), selection: $vm.canonical) {
                Text(tr("Off")).tag("none")
                Text(tr("Remove www")).tag("bare")
                Text(tr("Add www")).tag("www")
            }.pickerStyle(.segmented)
            HStack {
                Field(label: tr("Maximum upload (MB)")) { TextField("64", text: $vm.upload).formField() }
                Field(label: tr("Timeouts (seconds)")) { TextField("60", text: $vm.timeout).formField() }
            }
            HStack {
                Toggle("Basic Auth", isOn: $vm.basic)
                if vm.basic {
                    TextField(tr("User"), text: $vm.basicUser).formField()
                    SecureField(tr("Password"), text: $vm.basicPassword).formField()
                }
            }
            if vm.basic && (!vm.tls || !vm.forceHTTPS) {
                Notice(text: tr("Enable HTTPS and redirect HTTP before using Basic Auth over a public network."))
            }
            Field(label: tr("Allowed IP addresses or CIDR networks")) {
                TextField("192.0.2.10, 2001:db8::/32", text: $vm.allowed).formField()
                hint(tr("Leave empty for unrestricted IP access. Otherwise all other addresses are denied."))
            }
        }.task(id: vm.coverageKey) { await vm.checkCertificate(on: connection) }
    }

    @ViewBuilder private var certificateDetails: some View {
        if let result = vm.currentCoverage {
            VStack(alignment: .leading, spacing: Spacing.control) {
                if !result.names.isEmpty {
                    Label(result.names.joined(separator: ", "), systemImage: result.uncovered.isEmpty ? "checkmark.seal" : "seal")
                        .font(.detailText).foregroundStyle(Palette.muted).textSelection(.enabled)
                        .lineLimit(2).help(result.names.joined(separator: ", "))
                }
                if !result.uncovered.isEmpty {
                    Notice(text: tr("The certificate does not cover \(result.uncovered.joined(separator: ", "))."))
                    if result.names.contains(where: { $0.hasPrefix("*.") }) {
                        hint(tr("A wildcard covers only one subdomain level."))
                    }
                    if vm.canRemoveWWW {
                        Button(vm.canonical == "none" ? tr("Remove www alias") : tr("Remove www alias and redirect")) {
                            vm.includeWWW = false
                        }.buttonStyle(ActionStyle())
                    }
                }
            }
        } else if let error = vm.coverage.error {
            Notice(text: error)
            Button(tr("Retry")) { Task { await vm.checkCertificate(on: connection) } }
        } else {
            ProgressView().controlSize(.small)
        }
    }

    private var review: some View {
        VStack(alignment: .leading, spacing: Spacing.panel) {
            Text(vm.summary).font(.codeText).lineSpacing(4).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading).padding(Spacing.row).panel()
            if let error = vm.preview.error {
                Notice(text: error)
                Button(tr("Retry")) { Task { await loadPreview() } }.disabled(vm.preview.loading)
            } else if let preview = vm.preview.value {
                if vm.kind == .wordpress {
                    hint(tr("WordPress files and any created database are kept if a later step fails."))
                }
                if vm.installingLaravel {
                    hint(tr("If a later step fails, the project files and any created database stay on the server."))
                }
                if vm.tls && vm.certificate.isEmpty {
                    hint(tr("If a later step fails, any issued certificate stays on the server."))
                }
                ForEach(preview.files, id: \.path) { file in
                    Text(file.path).font(.controlLabel).textSelection(.enabled)
                    ScrollView(.horizontal) {
                        Text(verbatim: file.text).font(.codeText).textSelection(.enabled).fixedSize()
                            .padding(Spacing.row)
                    }.panel(Palette.field)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }.task { await loadPreview() }
    }

    private func loadPreview() async {
        await vm.preview.poll {
            try await vm.request(previewOnly: true).read(SitePreview.self, on: connection)
        }
    }
}
