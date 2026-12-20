import XCTest
import SwiftUI
import SwiftData
@testable import VaultMonitor

extension ConnectionTests {
    @MainActor
    func testOnlySavedProfilesAppearInLayouts() async throws {
        let dir = try SocketDirectory()
        let config = URL(filePath: dir.path + "/config")
        let text = (1...35).map {
            "Host debian-\($0)\n  HostName 192.0.2.\($0)\n  User ops\n  Port 2222\n"
        }.joined()
        try text.write(to: config, atomically: true, encoding: .utf8)
        let model = Workspace(configFile: config)
        let container = try ModelContainer(for: SavedServer.self, SSHKey.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        context.insert(SavedServer(Server(name: "Manual", host: "192.0.2.50", user: "ops")))
        try context.save()
        let size = LayoutMetrics.minimumWindowSize
        for (page, scheme) in [(Page.dashboard, ColorScheme.dark), (.servers, .light)] {
            model.page = page
            let screen = RootView().environment(model).modelContainer(container).frame(width: size.width, height: size.height)
                .environment(\.colorScheme, scheme)
            let host = NSHostingView(rootView: screen)
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless,
                                  backing: .buffered, defer: false)
            window.contentView = host
            defer { window.contentView = nil }
            host.wantsLayer = true
            host.appearance = NSAppearance(named: scheme == .light ? .aqua : .darkAqua)
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(350))
            try capture(host, name: "SavedProfiles-\(page.rawValue)")
            if scheme == .dark {
                model.page = .history
                try await Task.sleep(for: .milliseconds(300))
                host.layoutSubtreeIfNeeded()
                try capture(host, name: "SidebarMinimum")
            }
            XCTAssertEqual(try context.fetchCount(FetchDescriptor<SavedServer>()), 1)
            XCTAssertEqual(try context.fetchCount(FetchDescriptor<SSHKey>()), 0)
            XCTAssertNil(model.session)
        }
    }

    @MainActor func checkNewPanels(_ workspace: Workspace, connection: SSHSession) async throws {
        func panel<Content: View>(_ name: String, _ screen: Content,
                                  afterCapture: (@MainActor (NSView) async throws -> Void)? = nil) async throws {
            let height: CGFloat = ["PHP-FPM", "Redis", "Compose", "PostgreSQL"].contains(name) ? 440 : 555
            let width: CGFloat = ["Systemd", "Repositories", "ComposeEditor"].contains(name) ? 864 : 742
            let host = NSHostingView(rootView: screen.padding(14).frame(width: width, height: height).background(Palette.canvas)
                .environment(workspace).modifier(AppTheme()))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.contentView = host
            defer { window.contentView = nil }
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(500))
            host.layoutSubtreeIfNeeded()
            try capture(host, name: name)
            try await afterCapture?(host)
        }
        let installed = try await ServerSoftware(connection.read(ServerSoftware.command))
        XCTAssertEqual(installed.system, "Ubuntu 24.04")
        XCTAssertFalse(installed.missing(.fail2ban))
        workspace.sections.software.value = try ServerSoftware("ID=ubuntu\nVERSION_ID=24.04\nVM_SOFTWARE_END")
        let security = SecurityViewModel()
        security.section = 1
        try await panel("Fail2BanMissing", SecurityView(connection: connection, vm: security))
        XCTAssertNil(security.jails.value)
        XCTAssertNil(security.jails.error)
        let network = NetworkViewModel()
        network.section = .firewall
        let web = WebServersViewModel()
        web.section = .ssl
        try await panel("UFW-Missing", NetworkView(connection: connection, vm: network))
        try await panel("Certbot-Missing", WebServersView(connection: connection, vm: web))
        XCTAssertNil(network.firewall.feed.value)
        XCTAssertNil(web.certificates.feed.value)
        XCTAssertNil(workspace.packageJob)
        // Neither tab depends on the software used by the first tab of its parent.
        workspace.sections.software.value = try ServerSoftware("ID=debian\npkg=ufw\npkg=certbot\nVM_SOFTWARE_END")
        try await panel("UFW-Rules", NetworkView(connection: connection, vm: network))
        XCTAssertEqual(network.firewall.filtered.count, 2, network.firewall.feed.error ?? "")
        try await panel("CertificateActions", WebServersView(connection: connection, vm: web))
        let ssl = web.certificates
        let cert = try XCTUnwrap(ssl.filtered.first, ssl.feed.error ?? "")
        workspace.sections.software.value = installed
        try await panel("Fail2BanInstalled", SecurityView(connection: connection, vm: security))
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
        try await panel("SambaShare", SambaEditor(connection: connection, info: smb, draft: SambaDraft(share: media)))
        try await panel("SambaOwnership", SambaEditor(connection: connection, info: smb, draft: SambaDraft(share: media), tab: 1))
        for section in 0...3 {
            let settings = SambaSettingsViewModel(info: smb)
            settings.section = section
            try await panel("SMBSettings-\(section)", SambaSettingsView(connection: connection, vm: settings))
        }
        do {
            let previous = Localization.shared.selection.language
            defer { Localization.shared.select(previous) }
            Localization.shared.select(.en)
            let settings = SambaSettingsViewModel(info: smb)
            settings.section = 3
            settings.addPrincipal("anna")
            try await panel("SMBAccess-EN", SambaSettingsView(connection: connection, vm: settings))
            let draft = SambaDraft(path: "/srv/Docs", serverUsers: smb.setting("valid users"))
            try await panel("SMBNew-EN", SambaEditor(connection: connection, info: smb, draft: draft))
        }
        let clients = SambaConnectionsViewModel()
        try await panel("SMBConnections", SambaConnectionsView(connection: connection, info: smb, vm: clients))
        XCTAssertEqual(clients.feed.value?.count, 2, clients.feed.error ?? "")
        clients.query = "Vault.sketch"
        let row = try XCTUnwrap(clients.visible.first)
        XCTAssertEqual(row.user, "anna")
        XCTAssertEqual(row.locks.count, 1)
        XCTAssertTrue(try row.disconnect().destructive)
        XCTAssertTrue(row.details(in: smb).contains { $0.1.contains("Vault.sketch") })
        try await panel("SambaMatrix", SambaMatrix(info: smb) { _, _ in })
        try await panel("SambaCheck", SambaAccessCheck(connection: connection, info: smb, share: media, user: "alex"))
        try await panel("SambaBin", SambaBinView(connection: connection, info: smb, vm: SambaBinViewModel()) { _ in })
        var machine = SambaDraft(machine: true)
        machine.user = "alex"
        try await panel("SambaMachine", SambaEditor(connection: connection, info: smb, draft: machine))
        let php = PHPViewModel()
        try await panel("PHP-FPM", PHPView(connection: connection, vm: php))
        let pools = try XCTUnwrap(php.pools.value, php.pools.error ?? "")
        XCTAssertEqual(pools.version, "8.4")
        XCTAssertEqual(pools.pools.count, 2)
        php.poolQuery = "9065"
        XCTAssertEqual(php.visiblePools(in: pools).map(\.name), ["api"])
        let www = try XCTUnwrap(pools.pools.first)
        let older = try XCTUnwrap(php.versions.value?.first { $0.id == "8.3" })
        await php.loadPools(older, on: connection, revision: workspace.refreshID)
        XCTAssertEqual(php.pools.value?.version, "8.3")
        XCTAssertEqual(php.pools.value?.pools.count, 0)
        for section in 0...2 {
            let editor = FPMEditorViewModel(inventory: pools, source: www)
            editor.section = section
            try await panel("FPMSettings-\(section)", FPMEditor(connection: connection, vm: editor))
        }
        do {
            let previous = Localization.shared.selection.language
            defer { Localization.shared.select(previous) }
            Localization.shared.select(.en)
            let editor = FPMEditorViewModel(inventory: pools)
            editor.name = "shop"
            editor.tcp = true
            try await panel("FPMNew-EN", FPMEditor(connection: connection, vm: editor))
        }
        let nginx = NginxViewModel()
        nginx.creating = true
        nginx.folder = "dev/shop"
        nginx.domain = "shop.example.org"
        try await panel("NginxFolders", NginxView(connection: connection, vm: nginx)) { host in
            nginx.query = "Op/AP"
            try await Task.sleep(for: .milliseconds(150))
            host.layoutSubtreeIfNeeded()
            XCTAssertEqual(nginx.filtered.map(\.id), ["dev/shop/api.conf"])
            try self.capture(host, name: "NginxSubstring")
            nginx.query = ""
        }
        XCTAssertEqual(nginx.filtered.count, 5, nginx.inventory.error ?? "")
        let site = try XCTUnwrap(nginx.filtered.first)
        nginx.requestDeletion(of: site, on: connection, workspace: workspace)
        for _ in 0..<100 where nginx.busy { try await Task.sleep(for: .milliseconds(30)) }
        let deletion = try XCTUnwrap(workspace.pendingChange, workspace.error ?? "")
        XCTAssertTrue(deletion.destructive)
        XCTAssertTrue(deletion.detail.contains(site.linkPath))
        XCTAssertFalse(workspace.changing)
        workspace.pendingChange = nil
        let details = SiteDetailsModel(site)
        try await panel("SiteProject", SiteDetails(connection: connection, vm: details))
        let report = try XCTUnwrap(details.report.value, details.report.error ?? "")
        XCTAssertEqual(report.statistics.count, 8559)
        XCTAssertEqual(report.statistics.hasExclusions, true)
        XCTAssertEqual(report.targets.count, 2)
        try await panel("SiteWizard", SiteWizard(connection: connection, folders: nginx.folders))
        let wizard = SiteWizardModel()
        wizard.domain = "shop.example.org"
        wizard.tls = true
        wizard.email = "admin@example.org"
        wizard.terms = true
        wizard.database = "postgres"
        wizard.dbName = "shop"
        wizard.createUser = true
        wizard.username = "shop_user"
        wizard.password = "test-only"
        wizard.confirmation = wizard.password
        wizard.pool = report.targets[0].id
        // Keep one sheet alive while advancing. Dismissing it clears the credentials.
        wizard.step = 1
        try await panel("SiteWizard-1", SiteWizard(connection: connection, folders: nginx.folders, vm: wizard)) { host in
            wizard.next()
            XCTAssertEqual(wizard.step, 2, wizard.issue ?? "")
            try await Task.sleep(for: .milliseconds(200))
            host.layoutSubtreeIfNeeded()
            XCTAssertTrue(wizard.summary.contains("shop_user → shop"))
            XCTAssertFalse(wizard.summary.contains("test-only"))
            XCTAssertNoThrow(try wizard.create())
            try self.capture(host, name: "SiteWizard-2")
        }
        XCTAssertTrue(wizard.password.isEmpty && wizard.confirmation.isEmpty)
        php.section = 2
        try await panel("OPcache", PHPView(connection: connection, vm: php))
        XCTAssertEqual(php.opcache.snapshot.value?.scripts, 823, php.opcache.snapshot.error ?? "")
        let versions = ConfigHistoryModel()
        try await panel("ChangeHistory", ConfigHistoryView(connection: connection, vm: versions))
        XCTAssertEqual(versions.visible.count, 2, versions.versions.error ?? "")
        try await panel("ComposeCreator", ComposeCreator(connection: connection, projects: ComposeViewModel()))
        let compose = ComposeCreatorModel()
        compose.name = "web"
        let draftCompose = try compose.makeDraft(existing: [])
        try await panel("ComposeEditor", DocumentEditor(edit: draftCompose, connection: connection) {})
        try await panel("PostgreSQL", SQLView(connection: connection, vm: SQLViewModel(postgres: true)))
        try await panel("Redis", RedisView(connection: connection, vm: RedisViewModel()))
        let saved = ComposeViewModel()
        try await panel("Compose", ComposeView(connection: connection, query: "", vm: saved))
        XCTAssertEqual(saved.records.value?.map(\.name), ["vault", "demo"], saved.records.error ?? "")
        let item = ContainerRow(id: "123456789abc", name: "mysql", image: "mysql:8.4", state: "running", status: "", ports: "")
        let units = Feed<[MountUnit]>()
        units.value = try await MountUnit.fetch(connection)
        XCTAssertEqual(units.value?.count, 3)
        let repositories = try await RepositoryEntry.fetch(connection)
        XCTAssertEqual(repositories.count, 3)
        try await panel("Systemd", MountUnitsView(feed: units, query: "", all: .constant(false)))
        let storage = StorageViewModel()
        try await panel("StoragePartitions", StorageView(connection: connection, vm: storage))
        let disks = storage.visibleDiskGroups.flatMap(\.rows)
        let sharedDisk = try XCTUnwrap(disks.first { $0.device == "sdc2" })
        XCTAssertEqual(storage.partitionActions(for: sharedDisk).map(\.id), ["/mnt/cache", "/srv/cache"])
        let mediaDisk = try XCTUnwrap(disks.first { $0.device == "sdb1" }, storage.disks.error ?? "")
        let direct = try XCTUnwrap(storage.partitionActions(for: mediaDisk).first)
        workspace.propose { try direct.change() }
        XCTAssertTrue(try XCTUnwrap(workspace.pendingChange).detail.contains("mnt-media.mount"), storage.units.error ?? "")
        XCTAssertEqual(storage.mounts, 0)
        workspace.pendingChange = nil
        try await panel("Repositories", RepositoriesView(connection: connection))
        try await panel("Hardware", HardwareView(connection: connection))
        try await panel("Power", PowerView(connection: connection, action: .reboot))
        let file = FileEntry(path: "/srv/media/Photos", size: 1024, mode: 0o040750, modified: nil, uid: 1000, gid: 1000)
        try await panel("Permissions", FileAccessEditor(item: file, connection: connection))
        let disk = DiskRecord(id: "sdc1", name: "sdc1", device: "sdc1", type: "part", filesystem: "ext4", model: "",
                              size: 999000000, depth: 1, mounts: [], uuid: "56cd-9a65")
        try await panel("Partition", PartitionView(disk: disk, connection: connection))
        try await panel("ContainerHealth", ContainerHealthView(item: item, connection: connection))
        try await panel("SpeedTest", SpeedTestView(connection: connection, test: SpeedTestViewModel()))
        try await panel("Backups", MacBackupsView(connection: connection, share: XCTUnwrap(smb.shares.first { $0.machine }), info: smb))
        let db = try ModelContainer(for: SavedServer.self, SSHKey.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        try await panel("Palette", PaletteView().modelContainer(db))
        let deployment = try await ContainerDeployment(item, raw: connection.execute(ContainerDeployment.inspect(item.id)))
        let variables = try await EnvironmentField.parse(connection.execute(ContainerDeployment.environment(item.id)))
        XCTAssertEqual(variables.map(\.key), ["LANG", "TZ", "APP_ENV"])
        XCTAssertTrue(variables.allSatisfy { !$0.visible })
        try await panel("Environment", EnvironmentEditor(connection: connection, deployment: deployment))
        var draft = ContainerDraft()
        draft.name = "web"
        draft.image = "nginx:stable"
        draft.ports = [.init(host: "8080", target: "80")]
        draft.mounts = [.init(volume: "www", target: "/usr/share/nginx/html", readOnly: true)]
        try await panel("NewContainer", ContainerCreator(connection: connection, draft: draft))
        try await panel("Cleanup", DockerCleanup(connection: connection))
        try await panel("ContainerFiles", DockerBrowser(connection: connection, item: item))
        try await panel("Sidebar", SidebarSettings().padding(16).frame(width: 475))
        let target = DumpTarget(engine: .mysql, target: "app_db")
        try await panel("Dumps", DatabaseDumps(target: target, connection: connection))
        let account = SQLRecord(name: "reader", host: "localhost", detail: "", size: nil, protected: false)
        try await panel("Grants", SQLAccessSheet(connection: connection, postgres: false, account: account))
        try await panel("RedisACL", RedisAccessSheet(connection: connection))
        let candidates = try await DockerTools.run(connection, action: "scan", as: [DockerCandidate].self)
        XCTAssertEqual(candidates.count, 4)
        let files = try await DockerTools.run(connection, action: "list", container: item.id, as: [ContainerFile].self)
        XCTAssertEqual(files.first?.folder, true)
        let dumps = try await target.list(on: connection)
        XCTAssertEqual(dumps.files.first?.size, 1815622)
        let accounts = try await RedisAccount.accounts(connection)
        XCTAssertEqual(accounts.first?.name, "web-app")
        let permissions = try await SQLPermissions(postgres: false, account: account, database: "app_db").current(connection)
        XCTAssertTrue(permissions.0.contains("SELECT"))
        XCTAssertFalse(permissions.1)
    }

    @MainActor func capture(_ host: NSView, terminal: NSView? = nil, name: String) throws {
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        if let terminal {
            // AppKit caches SwiftTerm's text in draw(_:) but its background is a separate CALayer.
            let background = try XCTUnwrap(terminal.layer?.backgroundColor)
            let bounds = terminal.convert(terminal.bounds, to: host)
            let graphics = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: bitmap))
            let context = graphics.cgContext
            context.setBlendMode(.destinationOver)
            context.setFillColor(background)
            context.fill(CGRect(x: bounds.minX, y: host.isFlipped ? host.bounds.height - bounds.maxY : bounds.minY,
                                width: bounds.width, height: bounds.height))
        }
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
