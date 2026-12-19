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
        for (page, scheme) in [(Page.dashboard, ColorScheme.dark), (.servers, .light)] {
            model.page = page
            let screen = RootView().environment(model).modelContainer(container).frame(width: 970, height: 650)
                .environment(\.colorScheme, scheme)
            let host = NSHostingView(rootView: screen)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 970, height: 650), styleMask: .borderless,
                                  backing: .buffered, defer: false)
            window.contentView = host
            defer { window.contentView = nil }
            host.wantsLayer = true
            host.appearance = NSAppearance(named: scheme == .light ? .aqua : .darkAqua)
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(350))
            try capture(host, name: "SavedProfiles-\(page.rawValue)")
            XCTAssertEqual(try context.fetchCount(FetchDescriptor<SavedServer>()), 1)
            XCTAssertEqual(try context.fetchCount(FetchDescriptor<SSHKey>()), 0)
            XCTAssertNil(model.session)
        }
    }

    @MainActor func checkNewPanels(_ workspace: Workspace, connection: SSHSession) async throws {
        func panel<Content: View>(_ name: String, _ screen: Content) async throws {
            let height: CGFloat = ["PHP-FPM", "Redis", "Compose", "PostgreSQL"].contains(name) ? 440 : 555
            let width: CGFloat = ["DockerGraph", "Systemd", "Repositories"].contains(name) ? 854 : 742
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
        }
        let smb = try await SambaRequest(action: "inventory").read(SambaInventory.self, on: connection)
        let media = try XCTUnwrap(smb.shares.first)
        XCTAssertEqual(media.name, "Media")
        XCTAssertTrue(media.managedBin)
        try await panel("SambaShare", SambaEditor(connection: connection, info: smb, draft: SambaDraft(share: media)))
        try await panel("SambaMatrix", SambaMatrix(info: smb) { _, _ in })
        try await panel("SambaCheck", SambaAccessCheck(connection: connection, info: smb, share: media, user: "alex"))
        try await panel("SambaBin", SambaBinView(connection: connection, info: smb, vm: SambaBinViewModel()) { _ in })
        var machine = SambaDraft(machine: true)
        machine.user = "alex"
        try await panel("SambaMachine", SambaEditor(connection: connection, info: smb, draft: machine))
        try await panel("PHP-FPM", PHPView(connection: connection, vm: PHPViewModel()))
        try await panel("PostgreSQL", SQLView(connection: connection, vm: SQLViewModel(postgres: true)))
        try await panel("Redis", RedisView(connection: connection, vm: RedisViewModel()))
        try await panel("Compose", ComposeView(connection: connection, query: "", vm: ComposeViewModel()))
        let item = ContainerRow(id: "123456789abc", name: "mysql", image: "mysql:8.4", state: "running", status: "", ports: "")
        let units = Feed<[MountUnit]>()
        units.value = try await MountUnit.fetch(connection)
        XCTAssertEqual(units.value?.count, 3)
        let repositories = try await RepositoryEntry.fetch(connection)
        XCTAssertEqual(repositories.count, 3)
        try await panel("Systemd", MountUnitsView(feed: units, query: "", all: .constant(false)))
        try await panel("Repositories", RepositoriesView(connection: connection))
        try await panel("Hardware", HardwareView(connection: connection))
        try await panel("Power", PowerView(connection: connection, action: .reboot))
        let file = FileEntry(path: "/srv/media/Photos", size: 1024, mode: 0o040750, modified: nil, uid: 1000, gid: 1000)
        try await panel("Permissions", FileAccessEditor(item: file, connection: connection))
        let disk = DiskRecord(id: "sdc1", name: "sdc1", device: "sdc1", type: "part", filesystem: "ext4", model: "",
                              size: 999000000, depth: 1, mounts: [], uuid: "56cd-9a65")
        try await panel("Partition", PartitionView(disk: disk, connection: connection))
        try await panel("DockerGraph", DockerGraphView(connection: connection))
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
