import SwiftUI

struct SiteWizard: View {
    let connection: SSHSession
    let folders: [String]
    @Environment(Workspace.self) private var model
    @State var vm = SiteWizardModel()
    @State private var packagePresenter = UUID()
    @AppStorage(TemplateStore.preferenceKey) private var templatePath = ""
    private var library: TemplateLibrary { vm.library }
    @State private var navigation = DraftNavigation()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var vm = vm
        let titles = [tr("Project"), tr("Application")] + (vm.accessStep ? [tr("HTTPS and access")] : []) + [tr("Preview")]
        EditorSheet(title: tr("New website"), symbol: "globe", context: connection.server.name + " · " + vm.host,
                    page: vm.step, dirty: vm.dirty, message: vm.issue) {
            WizardSteps(titles: titles, current: min(vm.step, titles.count - 1), invalid: vm.problem?.target.step)
            switch vm.step {
            case 0: site
            case 1: application
            case 2: nginx
            default: review
            }
        } actions: {
            if vm.step > 0 {
                Button(tr("Back")) {
                    vm.step = vm.step == 3 && !vm.accessStep ? 1 : vm.step - 1
                    vm.issue = nil
                    vm.problem = nil
                    vm.preview.reset()
                }.buttonStyle(ActionStyle())
            }
            Button(vm.step == 3 ? tr("Create site") : tr("Next")) { vm.next() }
                .buttonStyle(ActionStyle(primary: true)).keyboardShortcut(.defaultAction)
                .disabled(model.changing || model.packageJob != nil ||
                    (vm.step == 0 && vm.custom && vm.template == nil) ||
                    (vm.step == 1 && (vm.catalog.loading || vm.missingDependencies)) ||
                    (vm.step == 2 && !vm.canReview) ||
                    (vm.step == 3 && (vm.preview.value == nil || vm.preview.error != nil || vm.preview.loading)))
        }
        .onDisappear { vm.clearSecrets() }
        .confirmDiscard(navigation)
        .task(id: vm.custom ? templatePath : nil) {
            guard vm.custom else { return }
            if vm.template != nil, library.store.root != TemplateStore.directory(templatePath) {
                vm.selectTemplate(nil)
                vm.step = 0
            }
            await library.load(path: templatePath)
        }
        .task(id: model.refreshID) { await vm.load(on: connection) }
        // Keep requests attached to the wizard while its scrolling page is replaced.
        .task(id: vm.step == 2 ? vm.coverageKey : nil) {
            if vm.step == 2 { await vm.checkCertificate(on: connection) }
        }
        .task(id: vm.step) {
            if vm.step == 3 { await loadPreview() }
        }
        .modifier(PackageExecutionSheet(connection: connection, presenter: packagePresenter))
        .modifier(ConfirmSheetAction(action: $vm.pending, connection: connection))
    }

    private func input<Value>(_ binding: Binding<Value>) -> Binding<Value> {
        Binding(get: { binding.wrappedValue }, set: {
            binding.wrappedValue = $0
            vm.revalidate()
        })
    }

    private var site: some View {
        @Bindable var vm = vm
        return VStack(alignment: .leading, spacing: Spacing.panel) {
            HStack(alignment: .fieldCenter, spacing: Spacing.row) {
                Field(label: tr("Project type")) {
                    FieldMenu(label: tr("Project type"), selection: input($vm.kind), values: SiteKind.allCases) { $0.title }
                }
                if vm.custom {
                    templatePicker
                } else if vm.kind == .laravel {
                    Field(label: "Laravel") {
                        FieldMenu(label: "Laravel", selection: input($vm.installLaravel), values: [false, true]) {
                            $0 ? tr("Install Laravel") : tr("Existing project")
                        }
                    }
                }
                if vm.catalog.loading { ProgressView().controlSize(.small) }
            }
            if vm.custom {
                if let error = library.error { Notice(text: error) }
                if library.loading {
                    ProgressView().controlSize(.small)
                } else if library.items.isEmpty {
                    HStack {
                        hint(tr("Create or import an Nginx template on this Mac."))
                        Spacer()
                        Button(tr("Open templates")) {
                            navigation.request(dirty: !vm.domain.isEmpty || !vm.folder.isEmpty || !vm.root.isEmpty) {
                                dismiss()
                                model.sections.web.section = .templates
                            }
                        }.buttonStyle(ActionStyle())
                    }
                } else {
                    hint(vm.template.flatMap { $0.metadata.description.isEmpty ? nil : $0.metadata.description } ?? vm.kind.description)
                }
            } else if vm.installingLaravel {
                hint(tr("Choose an empty or new folder. Composer installs Laravel after you confirm the preview."))
            } else {
                hint(vm.kind.description)
            }
            if let error = vm.catalog.error { Notice(text: error) }
            HStack(alignment: .fieldCenter, spacing: Spacing.row) {
                Field(label: tr("Domain"), required: true) { TextField("example.org", text: input($vm.domain)).formField().formTarget(.domain, vm.problem) }
                Field(label: tr("Site directory")) {
                    SiteDirectoryPicker(folders: folders, selection: input($vm.folder))
                }.frame(width: 220)
            }
            if vm.hasAliases {
                HStack(alignment: .fieldCenter, spacing: Spacing.row) {
                    Field(label: tr("Domain aliases")) {
                        TextField("shop.example.org, store.example.org", text: input($vm.aliases)).formField().formTarget(.aliases, vm.problem)
                    }
                    Toggle(vm.host.hasPrefix("www.") ? tr("Add non-www alias") : tr("Add www alias"), isOn: input($vm.includeWWW))
                }
            }
            if vm.canonical != "none" {
                hint(tr("Removing this alias also turns off the www redirect."))
            }
            if vm.needsFiles {
                Field(label: vm.custom || vm.kind.framework || vm.kind == .node ? tr("Project directory") : tr("Document root")) {
                    TextField("/var/www/" + (vm.host.isEmpty ? "example.org" : vm.host), text: input($vm.root)).formField().formTarget(.root, vm.problem)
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

    private var templatePicker: some View {
        let selection = Binding<UUID?>(get: { vm.template?.id }, set: { id in
            vm.selectTemplate(library.items.first { $0.id == id }?.template)
        })
        return Field(label: tr("Template"), required: true) {
            FieldMenu(label: tr("Template"), selection: selection, values: library.items.map { Optional($0.id) }) { id in
                library.items.first { $0.id == id }?.title ?? tr("Select an Nginx template.")
            }.disabled(library.loading || library.items.isEmpty).formTarget(.template, vm.problem)
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.detailText).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
    }

    private var application: some View {
        @Bindable var vm = vm
        return VStack(alignment: .leading, spacing: Spacing.panel) {
            if vm.usesPHP { phpSettings }
            if vm.userAllowed {
                HStack(alignment: .fieldCenter, spacing: Spacing.row) {
                    Toggle(tr("Create a system user"), isOn: input($vm.dedicatedUser))
                    if vm.dedicatedUser {
                        Field(label: tr("System user")) {
                            TextField(vm.suggestedName, text: input($vm.systemUser)).formField().formTarget(.systemUser, vm.problem)
                        }.frame(maxWidth: 240)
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
                    Toggle(tr("Queue worker"), isOn: input($vm.queue))
                    Toggle(tr("Scheduler every minute"), isOn: input($vm.scheduler))
                }
                if vm.managesProcesses { processSettings }
                hint(vm.installingLaravel
                     ? tr("The wizard sets up .env, generates an application key and runs migrations before starting the selected services.")
                     : tr("Grant write access to storage and bootstrap/cache."))
            case .wordpress:
                if vm.catalog.value?.wordpress == false { Notice(text: tr("Install WP-CLI on the server first.")) }
                HStack(alignment: .fieldCenter, spacing: Spacing.row) {
                    Field(label: tr("WordPress administrator"), required: true) { TextField("admin", text: input($vm.wpAdmin)).formField().formTarget(.wpAdmin, vm.problem) }
                    Field(label: tr("Email"), required: true) { TextField("", text: input($vm.wpEmail), prompt: Text(verbatim: "admin@example.org")).formField().formTarget(.wpEmail, vm.problem) }
                    Field(label: tr("Admin password"), required: true) { SecureField(tr("Password"), text: input($vm.wpPassword)).formField().formTarget(.wpPassword, vm.problem) }
                }
            case .node:
                if vm.catalog.value?.node == false { Notice(text: tr("Install Node.js on the server first.")) }
                HStack(alignment: .fieldCenter, spacing: Spacing.row) {
                    Field(label: tr("Entry file"), required: true) { TextField("server.js", text: input($vm.entry)).formField().formTarget(.entry, vm.problem) }
                    Field(label: tr("Local port"), required: true) { TextField("3000", text: input($vm.port)).formField().formTarget(.port, vm.problem) }.frame(width: 150)
                }
                processSettings
                hint(tr("The service starts on 127.0.0.1 and restarts automatically. Install application dependencies first."))
            case .docker:
                let ports = vm.catalog.value?.ports ?? []
                Field(label: tr("Published port"), required: true) {
                    FieldMenu(label: tr("Published port"), selection: input($vm.dockerPort), values: [0] + ports.map(\.port)) { port in
                        guard let item = ports.first(where: { $0.port == port }) else { return tr("Select a container") }
                        return item.name + " · 127.0.0.1:" + String(port)
                    }.formTarget(.dockerPort, vm.problem)
                }
                hint(tr("Only unique TCP bindings on 127.0.0.1 or 0.0.0.0 are available."))
            case .proxy, .redirect:
                Field(label: vm.kind == .redirect ? tr("Destination URL") : tr("Upstream URL"), required: true) {
                    TextField(vm.kind == .redirect ? "https://example.org" : "http://127.0.0.1:8080", text: input($vm.destination)).formField().formTarget(.destination, vm.problem)
                }
                hint(vm.kind.description)
            default: EmptyView()
            }
            if vm.custom || vm.needsFiles {
                if !vm.custom || vm.usesPHP || vm.userAllowed { Divider() }
                database
            }
            if let template = vm.template, !template.parameters.isEmpty {
                Divider()
                Text(tr("Template parameters")).font(.groupHeading)
                ForEach(template.parameters) { field in
                    TemplateValueField(parameter: field, value: input(Binding(
                        get: { vm.parameterValues[field.key] ?? field.defaultValue },
                        set: { vm.parameterValues[field.key] = $0 })), connection: connection, problem: vm.problem)
                }
            }
        }
    }

    private var processSettings: some View {
        @Bindable var vm = vm
        return VStack(alignment: .leading, spacing: Spacing.control) {
            Field(label: tr("Run with")) {
                FieldMenu(label: tr("Run with"), selection: input($vm.processManager), values: [.systemd, .supervisor]) {
                    $0 == .systemd ? "systemd" : "Supervisor"
                }
            }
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
            HStack(alignment: .fieldCenter, spacing: Spacing.row) {
                let targets = vm.catalog.value?.targets ?? []
                Field(label: tr("PHP version and pool")) {
                    FieldMenu(label: tr("PHP version and pool"), selection: input($vm.pool),
                              values: [""] + targets.map(\.id),
                              unavailable: Set(targets.filter { $0.live == false }.map(\.id))) { id in
                        guard let target = targets.first(where: { $0.id == id }) else { return tr("New dedicated pool") }
                        return target.title + (target.live == false ? " · " + tr("Stopped") : "")
                    }.formTarget(.pool, vm.problem)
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
                HStack(alignment: .fieldCenter, spacing: Spacing.row) {
                    Field(label: "PHP", required: true) {
                        FieldMenu(label: "PHP", selection: input($vm.poolVersion),
                                  values: (vm.poolVersion.isEmpty ? [""] : []) + (vm.catalog.value?.versions ?? [])) {
                            $0.isEmpty ? "—" : $0
                        }.formTarget(.poolVersion, vm.problem)
                    }
                    Field(label: tr("Pool name")) {
                        TextField(vm.suggestedName, text: input($vm.poolName)).formField().formTarget(.poolName, vm.problem)
                    }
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
            HStack(alignment: .fieldCenter, spacing: Spacing.row) {
                Field(label: tr("New database")) {
                    FieldMenu(label: tr("New database"), selection: input($vm.database), values: ["", "mysql", "postgres"]) {
                        switch $0 {
                        case "mysql": "MySQL / MariaDB"
                        case "postgres": "PostgreSQL"
                        default: vm.installingLaravel ? "SQLite" : tr("None")
                        }
                    }.disabled(vm.kind == .wordpress)
                }
                if !vm.database.isEmpty {
                    Field(label: tr("Database name"), required: true) {
                        TextField(tr("Database name"), text: input($vm.dbName)).formField().formTarget(.dbName, vm.problem)
                    }
                }
            }
            if !vm.database.isEmpty {
                if !vm.requiresLogin {
                    Toggle(tr("Create a database user"), isOn: input($vm.createUser)).toggleStyle(.checkbox)
                }
                if vm.createUser {
                    HStack(alignment: .fieldCenter, spacing: Spacing.row) {
                        Field(label: tr("Database user"), required: true) {
                            TextField("app_user", text: input($vm.username)).formField().formTarget(.username, vm.problem)
                        }
                        Field(label: tr("Password"), required: true) {
                            SecureField(tr("Password"), text: input($vm.password)).formField().formTarget(.password, vm.problem)
                        }
                        Field(label: tr("Confirm password"), required: true) {
                            SecureField(tr("Confirm password"), text: input($vm.confirmation)).formField().formTarget(.confirmation, vm.problem)
                        }
                    }
                    Text(vm.database == "mysql"
                         ? tr("The new local user (@localhost) gets all privileges on this database without grant options.")
                         : tr("The new login role gets database privileges and can use and create objects in the public schema."))
                        .font(.detailText).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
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
            HStack(alignment: .fieldCenter, spacing: Spacing.row) {
                if !vm.custom { Toggle("HTTPS", isOn: input($vm.tls)) }
                if vm.tls {
                    Field(label: tr("Certificate")) {
                        FieldMenu(label: tr("Certificate"), selection: input($vm.certificate),
                                  values: [""] + (vm.catalog.value?.certificates ?? [])) {
                            $0.isEmpty ? (vm.canIssue ? tr("New Let’s Encrypt certificate") : tr("Select a certificate")) : $0
                        }.formTarget(.certificate, vm.problem)
                    }
                }
            }
            if vm.tls {
                if vm.certificate.isEmpty && !vm.canIssue {
                    hint(tr("Select an existing certificate or add acme_root to the template."))
                } else if vm.certificate.isEmpty {
                    HStack(alignment: .fieldCenter, spacing: Spacing.row) {
                        Field(label: tr("Email"), required: true) {
                            TextField(tr("Email"), text: input($vm.email), prompt: Text(verbatim: "admin@example.org")).formField().formTarget(.email, vm.problem)
                        }
                        RequiredToggle(title: tr("I agree to the terms"), isOn: input($vm.terms))
                            .formTarget(.terms, vm.problem)
                        Link("Let’s Encrypt", destination: URL(string: "https://letsencrypt.org/repository/")!)
                    }
                    hint(tr("Certbot uses the webroot challenge. Point DNS to this server and make port 80 reachable."))
                } else {
                    certificateDetails
                }
                if !vm.custom {
                    HStack(spacing: Spacing.section) {
                        Toggle("HTTP → HTTPS", isOn: input($vm.forceHTTPS))
                        Toggle("HTTP/2", isOn: input($vm.http2)).disabled(vm.catalog.value?.http2 != true)
                        Toggle("HTTP/3", isOn: input($vm.http3)).disabled(vm.catalog.value?.http3 != true)
                    }
                }
                if vm.http3 { hint(tr("HTTP/3 needs UDP port 443.")) }
            }
            if !vm.custom {
                Field(label: tr("Domain redirect")) {
                    FieldMenu(label: tr("Domain redirect"), selection: input($vm.canonical), values: ["none", "bare", "www"]) {
                        switch $0 {
                        case "bare": tr("Remove www")
                        case "www": tr("Add www")
                        default: tr("Off")
                        }
                    }
                }
                HStack(alignment: .fieldCenter, spacing: Spacing.row) {
                    Field(label: tr("Maximum upload (MB)"), required: true) { TextField("64", text: input($vm.upload)).formField().formTarget(.upload, vm.problem) }
                    Field(label: tr("Timeouts (seconds)"), required: true) { TextField("60", text: input($vm.timeout)).formField().formTarget(.timeout, vm.problem) }
                }
            }
            HStack(alignment: .fieldCenter, spacing: Spacing.row) {
                if !vm.custom { Toggle("Basic Auth", isOn: input($vm.basic)) }
                else if vm.basic { Text("Basic Auth").font(.controlLabel) }
                if vm.basic {
                    Field(label: tr("User"), required: true) {
                        TextField(tr("User"), text: input($vm.basicUser)).formField().formTarget(.basicUser, vm.problem)
                    }
                    Field(label: tr("Password"), required: true) {
                        SecureField(tr("Password"), text: input($vm.basicPassword)).formField().formTarget(.basicPassword, vm.problem)
                    }
                }
            }
            if vm.basic && vm.custom {
                hint(tr("Check that the template protects Basic Auth with HTTPS."))
            } else if vm.basic && (!vm.tls || !vm.forceHTTPS) {
                Notice(text: tr("Enable HTTPS and redirect HTTP before using Basic Auth over a public network."))
            }
            if !vm.custom {
                Field(label: tr("Allowed IP addresses or CIDR networks")) {
                    TextField("192.0.2.10, 2001:db8::/32", text: input($vm.allowed)).formField()
                    hint(tr("Leave empty for unrestricted IP access. Otherwise all other addresses are denied."))
                }
            }
        }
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
                    if vm.custom {
                        TemplatePreviewFile(title: file.path == vm.site.path ? "Nginx" : "PHP-FPM", file: file)
                    } else {
                        Text(file.path).font(.controlLabel).textSelection(.enabled)
                        ConfigurationPreview(text: file.text)
                    }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
    }

    private func loadPreview() async {
        await vm.preview.poll {
            try await vm.request(previewOnly: true).read(SitePreview.self, on: connection)
        }
    }
}

private struct TemplatePreviewFile: View {
    let title: String
    let file: SitePreview.File
    @State private var expanded = true

    var body: some View {
        FormSection(title: title, symbol: "doc.text", summary: file.path, expanded: $expanded) {
            ConfigurationPreview(text: file.text)
        }
        .help(file.path)
        // Keep the summary visible when multiple files open together.
        .environment(\.editorReader, nil)
    }
}
