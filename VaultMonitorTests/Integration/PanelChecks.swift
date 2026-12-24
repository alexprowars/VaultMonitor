import XCTest
import SwiftUI
@testable import VaultMonitor

extension ConnectionTests {
    @MainActor func checkPanels(_ workspace: Workspace, connection: SSHSession) async throws {
        let missing = try ServerSoftware("ID=ubuntu\nVERSION_ID=24.04\ntool=x86-64\ntool=virtualization\nVM_SOFTWARE_END")
        func panel<Content: View, Value>(_ screen: Content, loading feed: Feed<Value>,
                                         installing software: ServerSoftware? = nil,
                                         check: @MainActor () async throws -> Void = {}) async throws {
            if software != nil { workspace.sections.software.value = missing }
            let host = NSHostingView(rootView: screen.padding(14).frame(width: 742, height: 555)
                .environment(workspace).modifier(AppTheme()))
            let window = TestWindow(size: .init(width: 742, height: 555))
            window.contentView = host
            defer { window.detach() }
            host.layoutSubtreeIfNeeded()
            if let software {
                // A missing component must suppress the request until the inventory changes.
                await Task.yield()
                XCTAssertFalse(feed.loading)
                XCTAssertNil(feed.value)
                XCTAssertNil(feed.error)
                XCTAssertNil(workspace.packageJob)
                workspace.sections.software.value = software
            }
            try await waitUntil(String(describing: Content.self)) { feed.value != nil || feed.error != nil }
            try await check()
        }

        let installed = try await ServerSoftware(connection.read(ServerSoftware.command))
        XCTAssertEqual(installed.system, "Ubuntu 24.04")
        XCTAssertFalse(installed.missing(.fail2ban))
        workspace.sections.software.value = installed
        try await checkAgentPanel(workspace, connection: connection)
        let databases = DatabasesViewModel()
        let engines: [(any DatabaseMonitor, String)] = [
            (databases.mysql, "mariadb.service"), (databases.postgres, "postgresql@17-main.service"),
            (databases.redis, "redis-server.service")
        ]
        for (index, record) in engines.enumerated() {
            databases.engine = index
            let (monitor, unit) = record
            try await panel(DatabasesView(connection: connection, vm: databases), loading: monitor.diagnosis) {
                let target = try XCTUnwrap(monitor.diagnosis.value?.target, monitor.listingError ?? "")
                XCTAssertEqual(target.unit, unit)
                workspace.propose { try monitor.startDatabase(target, revision: workspace.refreshID) }
                let change = try XCTUnwrap(workspace.pendingChange, workspace.error ?? "")
                XCTAssertTrue(change.detail.contains(unit))
                workspace.apply(change, on: connection)
                if index == 2 {
                    let redis = databases.redis
                    try await self.waitUntil("Redis refresh after start") {
                        redis.page.value != nil && redis.memory.value != nil && redis.keyspace.value != nil || workspace.error != nil
                    }
                    XCTAssertEqual(redis.page.value?.keys.count, 3, workspace.error ?? redis.page.error ?? "")
                    XCTAssertEqual(redis.keyspace.value?[2], 1)
                } else {
                    let sql = databases.sql
                    try await self.waitUntil("SQL refresh after start") { sql.rows.value != nil || workspace.error != nil }
                    XCTAssertEqual(sql.filtered.first?.name, index == 1 ? "projects" : "app_db", workspace.error ?? sql.rows.error ?? "")
                }
                XCTAssertNil(monitor.diagnosis.value)
                XCTAssertFalse(change.isAvailable())
            }
        }
        let kvm = try ServerSoftware("ID=debian\nVERSION_ID=13\ntool=x86-64\ntool=kvm\npkg=libvirt-daemon-system\npkg=python3-libvirt\npkg=python3\nVM_SOFTWARE_END")
        for section in VMSection.allCases {
            let vm = VMViewModel()
            vm.navigate(to: section)
            try await panel(VMView(connection: connection, vm: vm), loading: vm.feed, installing: kvm) {
                if section == .processor {
                    try await self.waitUntil("VM processor settings") { vm.processor != nil }
                    let running = try XCTUnwrap(vm.current)
                    let stopped = try XCTUnwrap(vm.feed.value?.machines.first(where: { $0.off }))
                    XCTAssertEqual(vm.processor?.report.editable, false)
                    XCTAssertEqual(vm.processor?.draft.id, running.id)
                    vm.navigate(to: .processor, guestID: stopped.id)
                    try await self.waitUntil("Switch VM in settings") { vm.processor?.draft.id == stopped.id }
                    let edit = try XCTUnwrap(vm.processor)
                    XCTAssertTrue(edit.report.editable)
                    XCTAssertFalse(edit.dirty)
                    XCTAssertEqual(edit.draft.cpu, stopped.cpu)
                    XCTAssertEqual(edit.draft.memory, stopped.memory)
                    vm.navigate(to: .processor, guestID: running.id)
                    try await self.waitUntil("Switch back to running VM") { vm.processor?.draft.id == running.id }
                    XCTAssertEqual(vm.processor?.report.editable, false)
                }
            }
            XCTAssertEqual(vm.current?.name, "debian-build", vm.feed.error ?? "")
            XCTAssertEqual(vm.poolID, "pool")
            if [.machines, .console, .images, .templates, .shares, .usb, .pci, .agent].contains(section) {
                try await checkVMResources(workspace, connection, vm)
            }
            if section == .machines {
                vm.open(.create)
                XCTAssertEqual(vm.editor?.network, "net")
                XCTAssertEqual(vm.editor?.poolPath, "/mnt/Hole/VirtualMachines/images")
            }
        }
        let services = ServicesViewModel()
        services.section = 1
        let withSupervisor = try ServerSoftware("ID=debian\npkg=supervisor\npkg=python3\nVM_SOFTWARE_END")
        try await panel(ServicesView(connection: connection, vm: services), loading: services.supervisor.records,
                        installing: withSupervisor)
        XCTAssertNil(services.records.value)
        XCTAssertEqual(services.supervisor.visible.count, 4, services.supervisor.records.error ?? "")
        services.supervisor.query = "2351"
        let queue = try XCTUnwrap(services.supervisor.visible.first)
        XCTAssertEqual(queue.name, "queue")
        let log = try await SupervisorRequest(action: "logs", id: queue.id, channel: "stdout").read(String.self, on: connection)
        XCTAssertEqual(log, "Queue ready")
        // These tabs work even if the software for the first tab is missing.
        let partial = try ServerSoftware("ID=debian\npkg=ufw\npkg=certbot\nVM_SOFTWARE_END")
        let network = NetworkViewModel()
        network.section = .firewall
        try await panel(NetworkView(connection: connection, vm: network), loading: network.firewall.feed, installing: partial)
        XCTAssertEqual(network.firewall.filtered.count, 2, network.firewall.feed.error ?? "")
        let web = WebServersViewModel()
        web.section = .ssl
        let ssl = web.certificates
        try await panel(WebServersView(connection: connection, vm: web), loading: ssl.feed, installing: partial)
        let cert = try XCTUnwrap(ssl.filtered.first, ssl.feed.error ?? "")
        XCTAssertNotNil(cert.expires)
        let security = SecurityViewModel()
        security.section = 1
        try await panel(SecurityView(connection: connection, vm: security), loading: security.jails, installing: installed)
        XCTAssertEqual(security.jails.value, ["sshd"], security.jails.error ?? "")
        workspace.propose { try cert.delete() }
        let removal = try XCTUnwrap(workspace.pendingChange, workspace.error ?? "")
        XCTAssertTrue(removal.destructive)
        XCTAssertTrue(removal.detail.contains(cert.path))
        XCTAssertFalse(workspace.changing)
        workspace.pendingChange = nil

        let smb = try await SambaRequest(action: "inventory").read(SambaInventory.self, on: connection)
        let media = try XCTUnwrap(smb.shares.first)
        XCTAssertEqual(media.name, "Media")
        XCTAssertTrue(media.managedBin)
        let clients = SambaConnectionsViewModel()
        try await panel(SambaConnectionsView(connection: connection, info: smb, vm: clients), loading: clients.feed)
        XCTAssertEqual(clients.feed.value?.count, 2, clients.feed.error ?? "")
        clients.query = "Vault.sketch"
        let row = try XCTUnwrap(clients.visible.first)
        XCTAssertEqual(row.user, "anna")
        XCTAssertEqual(row.locks.count, 1)
        XCTAssertTrue(try row.disconnect().destructive)
        XCTAssertTrue(row.details(in: smb).contains { $0.1.contains("Vault.sketch") })

        let php = PHPViewModel()
        try await panel(PHPView(connection: connection, vm: php), loading: php.pools)
        XCTAssertEqual(php.versions.value?.first?.modules.count, 4)
        let pools = try XCTUnwrap(php.pools.value, php.pools.error ?? "")
        XCTAssertEqual(pools.version, "8.4")
        XCTAssertEqual(pools.pools.count, 2)
        php.poolQuery = "9065"
        XCTAssertEqual(php.visiblePools(in: pools).map(\.name), ["api"])
        let older = try XCTUnwrap(php.versions.value?.first { $0.id == "8.3" })
        await php.loadPools(older, on: connection, revision: workspace.refreshID)
        XCTAssertEqual(php.pools.value?.version, "8.3")
        XCTAssertEqual(php.pools.value?.pools.count, 0)

        let nginx = NginxViewModel()
        try await panel(NginxView(connection: connection, vm: nginx), loading: nginx.inventory)
        XCTAssertEqual(nginx.filtered.count, 5, nginx.inventory.error ?? "")
        XCTAssertEqual(nginx.folders, ["dev", "dev/shop", "empty", "prod"])
        XCTAssertEqual(nginx.filtered.first { $0.id == "prod/site.conf" }?.link, "production/web.conf")
        XCTAssertEqual(nginx.filtered.first { $0.id == "dev/shop/api.conf" }?.link, "dev-shop-api.conf")
        let site = try XCTUnwrap(nginx.filtered.first)
        XCTAssertTrue(site.enabled)
        let removalModel = SiteDeletionModel()
        try await panel(SiteDeletionSheet(connection: connection, site: site, vm: removalModel), loading: removalModel.preview) {
            let plan = try XCTUnwrap(removalModel.preview.value, removalModel.preview.error ?? "")
            XCTAssertTrue(plan.unlink)
            XCTAssertTrue(removalModel.selected.isEmpty)
            let login = try XCTUnwrap(plan.items.first { $0.id == "dbUser" })
            XCTAssertNil(removalModel.restriction(login))
            XCTAssertTrue(plan.needsConfirmation([login.id]))
            XCTAssertNotNil(removalModel.restriction(try XCTUnwrap(plan.items.first { $0.id == "certificate" })))
        }
        removalModel.review(site)
        let deletion = try XCTUnwrap(removalModel.pending, removalModel.issue ?? "")
        XCTAssertTrue(deletion.destructive)
        XCTAssertTrue(deletion.detail.contains(site.linkPath))
        XCTAssertFalse(workspace.changing)
        let websites = workspace.sections.web
        websites.sites.checks = true
        let screen = WebServersView(connection: connection, vm: websites)
        try await panel(screen, loading: websites.sites.dashboard)
        let rows = websites.sites.visible(statistics: false)
        XCTAssertEqual(rows.count, 5, websites.sites.dashboard.error ?? "")
        let shop = try XCTUnwrap(rows.first { $0.name == "shop.example.org" })
        websites.open(shop.site)
        let details = try XCTUnwrap(websites.sites.project)
        try await panel(screen, loading: details.report) {
            let overview = try XCTUnwrap(details.report.value, details.report.error ?? "")
            XCTAssertEqual(overview.statistics.count, 8559)
            XCTAssertEqual(overview.statistics.hasExclusions, true)
            XCTAssertEqual(overview.database?.name, "shop")
            XCTAssertEqual(overview.targets.count, 2)
            XCTAssertNil(overview.statistics.events)
            XCTAssertNil(overview.releases)
            details.tab = .logs
            try await waitUntil("site access log") {
                details.report.value?.statistics.events != nil || details.report.error != nil
            }
            let logs = try XCTUnwrap(details.report.value, details.report.error ?? "")
            XCTAssertEqual(logs.statistics.events?.first?.request, "GET /shop")
            XCTAssertNil(logs.releases)
            details.tab = .deploy
            try await waitUntil("site releases") {
                details.report.value?.releases != nil || details.report.error != nil
            }
            let deploy = try XCTUnwrap(details.report.value, details.report.error ?? "")
            XCTAssertEqual(deploy.releases?.active, "v2")
            XCTAssertNil(deploy.statistics.events)
        }
        websites.closeProject()
        websites.sites.checks = false

        let wizard = SiteWizardModel()
        wizard.kind = .laravel
        wizard.domain = "shop.example.org"
        wizard.tls = true
        wizard.certificate = "example.org"
        wizard.canonical = "bare"
        wizard.database = "postgres"
        wizard.dbName = "shop"
        wizard.createUser = true
        wizard.username = "shop_user"
        wizard.password = "test-only"
        wizard.confirmation = wizard.password
        // Keep one sheet alive while advancing. Dismissing it clears the credentials.
        wizard.step = 1
        try await panel(SiteWizard(connection: connection, folders: nginx.folders, vm: wizard), loading: wizard.catalog) {
            XCTAssertEqual(wizard.catalog.value?.targets.count, 2)
            wizard.pool = try XCTUnwrap(wizard.catalog.value?.targets.first?.id, wizard.catalog.error ?? "")
            wizard.next()
            XCTAssertEqual(wizard.step, 2, wizard.issue ?? "")
            try await waitUntil("uncovered www alias") { wizard.canRemoveWWW || wizard.coverage.error != nil }
            XCTAssertTrue(wizard.canRemoveWWW, wizard.coverage.error ?? "")
            XCTAssertFalse(wizard.canReview)
            wizard.includeWWW = false
            try await waitUntil("certificate recheck") { wizard.canReview || wizard.coverage.error != nil }
            XCTAssertTrue(wizard.canReview, wizard.coverage.error ?? "")
            wizard.next()
            XCTAssertEqual(wizard.step, 3, wizard.issue ?? "")
            try await waitUntil("site configuration preview") { wizard.preview.value != nil || wizard.preview.error != nil }
            XCTAssertEqual(wizard.preview.value?.revision, "preview-v1", wizard.preview.error ?? "")
            wizard.next()
            let input = try XCTUnwrap(wizard.pending).pythonRequest(.web)
            let request = try XCTUnwrap(try JSONSerialization.jsonObject(with: input) as? [String:Any])
            XCTAssertEqual(request["previewRevision"] as? String, "preview-v1")
            XCTAssertEqual((request["target"] as? [String:Any])?["name"] as? String, "shop")
            let options = try XCTUnwrap(request["options"] as? [String:Any])
            XCTAssertNil(options["poolVersion"])
            XCTAssertEqual(options["aliases"] as? [String], [])
            XCTAssertEqual(options["canonical"] as? String, "none")
            XCTAssertEqual(options["certificate"] as? String, "example.org")
        }
        XCTAssertTrue(wizard.password.isEmpty && wizard.confirmation.isEmpty)

        // Use a private preferences suite so a running app's library is never touched.
        let suite = UUID().uuidString
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        let library = FileManager.default.temporaryDirectory.appending(path: suite)
        let empty = library.appending(path: "empty")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        defer {
            preferences.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: library)
        }
        preferences.set(library.path, forKey: TemplateStore.preferenceKey)
        var port = TemplateParameter()
        port.key = "app_port"
        port.label = "Application port"
        port.type = .port
        let template = NginxTemplate(metadata: .init(name: "Proxy", parameters: [port]),
                                     source: "server { server_name {{domain}}; location / { proxy_pass http://127.0.0.1:{{app_port}}; } }")
        try await TemplateStore(path: library.path).save(template)
        let custom = SiteWizardModel()
        custom.kind = .customTemplate
        custom.domain = "shop.example.org"
        let customScreen = SiteWizard(connection: connection, folders: nginx.folders, vm: custom).defaultAppStorage(preferences)
        try await panel(customScreen, loading: custom.catalog) {
            try await waitUntil("local Nginx library") { custom.library.items.first?.id == template.id }
            custom.selectTemplate(try XCTUnwrap(custom.library.items.first?.template))
            custom.next()
            XCTAssertEqual(custom.step, 1)
            custom.next()
            XCTAssertEqual(custom.problem?.target, .parameter(port.key))
            custom.parameterValues[port.key] = "8080"
            custom.database = "postgres"
            custom.dbName = "shop"
            custom.next()
            XCTAssertEqual(custom.step, 3)
            try await waitUntil("custom preview") { custom.preview.value != nil || custom.preview.error != nil }
            XCTAssertEqual(custom.preview.value?.revision, "preview-v1", custom.preview.error ?? "")
            preferences.set(empty.path, forKey: TemplateStore.preferenceKey)
            try await waitUntil("library switch") { custom.step == 0 && custom.library.items.isEmpty }
            XCTAssertNil(custom.preview.value)
            XCTAssertNil(custom.template)
            XCTAssertTrue(custom.parameterValues.isEmpty)
        }

        php.section = 2
        try await panel(PHPView(connection: connection, vm: php), loading: php.opcache.snapshot)
        XCTAssertEqual(php.opcache.snapshot.value?.scripts, 823, php.opcache.snapshot.error ?? "")
        let versions = ConfigHistoryModel()
        try await panel(ConfigHistoryView(connection: connection, vm: versions), loading: versions.versions)
        XCTAssertEqual(versions.visible.count, 2, versions.versions.error ?? "")
        let saved = ComposeViewModel()
        try await panel(ComposeView(connection: connection, query: "", vm: saved), loading: saved.records)
        XCTAssertEqual(saved.records.value?.map(\.name), ["vault", "demo"], saved.records.error ?? "")

        let repositories = try await RepositoryEntry.fetch(connection)
        XCTAssertEqual(repositories.count, 3)
        let storage = StorageViewModel()
        try await panel(StorageView(connection: connection, vm: storage), loading: storage.disks) {
            try await waitUntil("mount units") { storage.units.value != nil || storage.units.error != nil }
        }
        XCTAssertEqual(storage.visibleDiskGroups.count, 3, storage.disks.error ?? "")
        XCTAssertEqual(storage.units.value?.count, 3, storage.units.error ?? "")
        let disks = storage.visibleDiskGroups.flatMap(\.rows)
        let sharedDisk = try XCTUnwrap(disks.first { $0.device == "sdc2" })
        XCTAssertEqual(storage.partitionActions(for: sharedDisk).map(\.id), ["/mnt/cache", "/srv/cache"])
        let mediaDisk = try XCTUnwrap(disks.first { $0.device == "sdb1" }, storage.disks.error ?? "")
        let direct = try XCTUnwrap(storage.partitionActions(for: mediaDisk).first)
        workspace.propose { try direct.change() }
        XCTAssertTrue(try XCTUnwrap(workspace.pendingChange).detail.contains("mnt-media.mount"), storage.units.error ?? "")
        XCTAssertEqual(storage.mounts, 0)
        workspace.pendingChange = nil

        let item = ContainerRow(id: "123456789abc", name: "mysql", image: "mysql:8.4", state: "running", status: "", ports: "")
        let deployment = try await ContainerDeployment(item, raw: connection.execute(ContainerDeployment.inspect(item.id)))
        XCTAssertEqual(deployment.image, "mysql:8.4")
        let variables = try await EnvironmentField.parse(connection.execute(ContainerDeployment.environment(item.id)))
        XCTAssertEqual(variables.map(\.key), ["LANG", "TZ", "APP_ENV"])
        XCTAssertTrue(variables.allSatisfy { !$0.visible })
        let candidates = try await DockerTools.run(connection, action: "scan", as: [DockerCandidate].self)
        XCTAssertEqual(candidates.count, 4)
        let files = try await DockerTools.run(connection, action: "list", container: item.id, as: [ContainerFile].self)
        XCTAssertEqual(files.first?.folder, true)

        let target = DumpTarget(engine: .mysql, target: "app_db")
        let dumps = try await target.list(on: connection)
        XCTAssertEqual(dumps.files.first?.size, 1815622)
        let accounts = try await RedisAccount.accounts(connection)
        XCTAssertEqual(accounts.first?.name, "web-app")
        let account = SQLRecord(name: "reader", host: "localhost", detail: "", size: nil, protected: false)
        let permissions = try await SQLPermissions(postgres: false, account: account, database: "app_db").current(connection)
        XCTAssertTrue(permissions.0.contains("SELECT"))
        XCTAssertFalse(permissions.1)
    }
}
