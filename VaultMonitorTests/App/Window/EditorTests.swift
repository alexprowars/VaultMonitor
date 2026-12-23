import SwiftUI
import XCTest
@testable import VaultMonitor

@MainActor
final class EditorTests: XCTestCase {
    func testFieldMenuShowsSambaChoicesAndOnlyChecksTheSelection() async throws {
        let titles = [tr("Inherit from server"), tr("Custom list"), tr("Allow all users")]
        try await checkFieldMenu(label: tr("Users and groups"), titles: titles)
    }

    func testFieldMenuDisablesStoppedPoolsWithoutHidingTheirLabels() async throws {
        try await checkFieldMenu(label: tr("PHP version and pool"),
                                 titles: ["8.4 / old · " + tr("Stopped"), tr("New dedicated pool"), "8.5 / www"],
                                 unavailable: [0])
    }

    private func checkFieldMenu(label: String, titles: [String], unavailable: Set<Int> = []) async throws {
        var current = 1
        let field = FieldMenu(label: label, selection: Binding(get: { current }, set: { current = $0 }),
                              values: Array(titles.indices), unavailable: unavailable) { titles[$0] }
        let host = NSHostingView(rootView: field.frame(width: 235).toggleStyle(.checkbox))
        XCTAssertEqual(host.fittingSize.height, LayoutMetrics.fieldHeight, accuracy: 1)
        let window = NSWindow(contentRect: NSRect(x: -3000, y: -3000, width: 235, height: 34),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        window.orderFront(nil)
        defer { window.orderOut(nil); window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        let token = NotificationCenter.default.publisher(for: NSMenu.didBeginTrackingNotification).sink { notification in
            guard let menu = notification.object as? NSMenu else { return }
            let check: @MainActor () -> Void = {
                defer { menu.cancelTrackingWithoutAnimation() }
                XCTAssertEqual(menu.items.map(\.title), titles)
                XCTAssertEqual(menu.items.map(\.state), [.off, .on, .off])
                XCTAssertEqual(menu.items.map(\.isEnabled), titles.indices.map { !unavailable.contains($0) })
                if menu.items.map(\.title) == titles { menu.performActionForItem(at: 2) }
            }
            RunLoop.main.perform(inModes: [.eventTracking, .default]) {
                MainActor.assumeIsolated { check() }
            }
        }
        defer { token.cancel() }
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: NSPoint(x: 80, y: 17),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            NSApp.postEvent(event, atStart: false)
        }
        for _ in 0..<50 where current == 1 { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(current, 2)
    }

    func testInlineFormsKeepEditsOnCancelAndClearOnlyOnDiscard() throws {
        let firewall = FirewallViewModel()
        let certificates = CertificatesViewModel()
        let nginx = NginxViewModel()
        firewall.adding = true
        certificates.creating = true
        nginx.creating = true
        XCTAssertFalse(firewall.hasDraft || certificates.hasDraft || nginx.hasDraft)
        firewall.proto = "udp"
        certificates.email = "admin@example.org"
        nginx.folder = "sites"
        let navigation = DraftNavigation()
        for (dirty, clear) in [(firewall.hasDraft, firewall.clearDraft),
                               (certificates.hasDraft, certificates.clearDraft),
                               (nginx.hasDraft, nginx.clearDraft)] {
            navigation.request(dirty: dirty, perform: clear)
            XCTAssertNotNil(navigation.pending)
            navigation.pending = nil
        }
        XCTAssertEqual(firewall.proto, "udp")
        XCTAssertEqual(certificates.email, "admin@example.org")
        XCTAssertEqual(nginx.folder, "sites")
        firewall.port = "8080"
        firewall.source = "192.0.2.1"
        firewall.policy = "deny"
        certificates.domains = "example.org"
        nginx.domain = "example.org"
        for clear in [firewall.clearDraft, certificates.clearDraft, nginx.clearDraft] {
            navigation.request(dirty: true, perform: clear)
            try XCTUnwrap(navigation.pending)()
            navigation.pending = nil
        }
        XCTAssertFalse(firewall.adding || certificates.creating || nginx.creating)
        XCTAssertEqual([firewall.proto, firewall.policy, firewall.port, firewall.source], ["tcp","allow","",""])
        XCTAssertEqual([certificates.email, certificates.domains, nginx.folder, nginx.domain], ["","","",""])
    }

    func testResourceDraftsAreScopedToTheirTabAndSession() {
        let workspace = Workspace()
        let docker = workspace.sections.docker
        docker.section = .images
        docker.name = "debian:stable"
        docker.section = .networks
        XCTAssertEqual(docker.name, "")
        docker.name = "bridge-test"
        docker.section = .volumes
        docker.name = "storage"
        docker.finishCreation("bridge-test", in: .networks)
        XCTAssertEqual(docker.name, "storage")
        docker.section = .images
        docker.finishCreation("old-tag", in: .images)
        XCTAssertEqual(docker.name, "debian:stable")
        docker.section = .networks
        XCTAssertEqual(docker.name, "")
        let db = workspace.sections.databases
        db.engine = 2
        db.redis.adding = true
        db.redis.name = "draft-key"
        db.redis.reenterValue = true
        db.engine = 1
        db.sql.adding = true
        db.sql.name = "draft-user"
        db.engine = 0
        XCTAssertFalse(db.sql.hasDraft)
        db.engine = 2
        XCTAssertTrue(db.redis.adding && db.redis.reenterValue)
        XCTAssertEqual(db.redis.name, "draft-key")
        db.redis.clearDraft()
        XCTAssertFalse(db.redis.adding || db.redis.reenterValue)
        XCTAssertEqual(db.redis.name, "")
        XCTAssertTrue(db.postgres.hasDraft)
        let other = Workspace()
        other.sections.docker.section = .images
        XCTAssertEqual(other.sections.docker.name, "")
        XCTAssertFalse(other.sections.databases.postgres.hasDraft)
    }

    func testSwitchingAwayFromEditedFormWaitsForExplicitDiscard() throws {
        let navigation = DraftNavigation()
        var section = 0
        let selection = Binding(get: { section }, set: { section = $0 })
        let guarded = navigation.selection(selection, dirty: true)
        guarded.wrappedValue = 0
        XCTAssertNil(navigation.pending)
        guarded.wrappedValue = 2
        XCTAssertEqual(section, 0)
        navigation.pending = nil
        XCTAssertEqual(section, 0)
        guarded.wrappedValue = 3
        let confirm = try XCTUnwrap(navigation.pending)
        navigation.pending = nil
        confirm()
        XCTAssertEqual(section, 3)
        navigation.selection(selection, dirty: false).wrappedValue = 4
        XCTAssertEqual(section, 4)
        XCTAssertNil(navigation.pending)
    }

    func testConnectionValidationIdentifiesBadFieldWithoutRewritingValues() throws {
        let server = Server(host: "ssh deploy@example.org")
        XCTAssertThrowsError(try server.prepared(portText: "70000", imported: false)) {
            XCTAssertEqual(($0 as? Server.Issue)?.target, .port)
        }
        XCTAssertThrowsError(try server.prepared(portText: "22", imported: true)) {
            XCTAssertEqual(($0 as? Server.Issue)?.target, .key)
        }
        XCTAssertEqual(try server.prepared(portText: "22", imported: false).user, "deploy")
        XCTAssertEqual(server.host, "ssh deploy@example.org")
    }

    func testDockerValidationTargetsIndividualPortAndKeepsOtherFields() throws {
        var draft = ContainerDraft(name: "demo", image: "nginx:stable")
        draft.ports = [.init(host: "8080", target: "80"), .init(host: "70000", target: "81")]
        draft.environment = [.init(key: "TOKEN", value: "private")]
        let id = draft.ports[1].id
        for host in ["70000", "0", "8080"] {
            draft.ports[1].host = host
            XCTAssertThrowsError(try draft.change()) {
                let target = ($0 as? ContainerDraft.Issue)?.target
                XCTAssertEqual(target, .host(id))
                XCTAssertEqual(target?.section, .ports)
            }
        }
        draft.ports[1].transport = "udp"
        draft.ports[1].target = "65536"
        XCTAssertThrowsError(try draft.change()) {
            XCTAssertEqual(($0 as? ContainerDraft.Issue)?.target, .target(id))
        }
        draft.ports[1].target = "81"
        let change = try draft.change()
        XCTAssertTrue(change.detail.contains("8080:81/udp"))
        XCTAssertFalse(change.detail.contains("private"))
        XCTAssertFalse(change.command.contains("private"))
        XCTAssertEqual(draft.ports[0].target, "80")
        XCTAssertEqual(draft.environment[0].value, "private")
    }

    func testDockerValidationTargetsVolumesAndDuplicateVariableByID() throws {
        var draft = ContainerDraft(name: "demo", image: "nginx")
        let mount = ContainerDraft.Mount(volume: "cache", target: "../tmp")
        draft.mounts = [mount]
        let row = EnvironmentField(key: "A", value: "second")
        draft.environment = [.init(key: "A", value: "first"), row]
        XCTAssertThrowsError(try draft.change()) {
            XCTAssertEqual(($0 as? ContainerDraft.Issue)?.target, .path(mount.id))
        }
        draft.mounts[0].target = "/data"
        XCTAssertThrowsError(try draft.change()) {
            XCTAssertEqual(($0 as? ContainerDraft.Issue)?.target, .key(row.id))
        }
        draft.environment[1].key = "B"
        XCTAssertNoThrow(try draft.change())
    }

    func testSambaUsesCorrectTabAndRetainsPermissions() throws {
        let info = SambaInventory(revision: "rev", guest: "guest", admin: true, running: true,
                                  mdns: false, system: ["sam"], groups: ["dev"], users: [], shares: [])
        var draft = SambaDraft(path: "/srv/media")
        draft.lists = ["valid users":"sam", "read list":"@dev", "write list":"sam"]
        draft.recycle = true
        draft.days = "-1"
        XCTAssertThrowsError(try draft.request(info)) {
            guard let issue = $0 as? SambaDraft.Issue else { return XCTFail($0.localizedDescription) }
            XCTAssertEqual(issue.target, .days)
            XCTAssertEqual(draft.tab(for: issue.target), 2)
        }
        draft.recycle = false
        XCTAssertEqual(draft.additionalRules, 2)
        XCTAssertEqual(try draft.request(info).fields?["read list"], "@dev")
        draft.forceUser = "root"
        XCTAssertThrowsError(try draft.request(info)) {
            XCTAssertEqual(($0 as? SambaDraft.Issue).map { draft.tab(for: $0.target) }, 1)
        }
    }

    func testVMValidationMapsHardwareLimitsAndNetworkToDifferentSteps() throws {
        let host = VMHostResources(stamp: "ok", hostModel: "", models: ["default"], cores: [], maximum: 8,
                                   unified: true, tc: true, controllers: ["cpu", "memory"])
        let info = VMResourceInfo(host: host, locked: [], disks: ["vda"], nics: ["nic0"],
                                  editable: true, cpu: nil, memory: nil, tuning: nil)
        var draft = VMRequest(.create)
        draft.setResources(info)
        draft.tuning.model = "missing"
        draft.tuning.percent = 201
        draft.tuning.nics = [VMNetworkLimit(receive: -1)]
        draft.network = "default"
        XCTAssertThrowsError(try draft.verifyResources(info)) {
            XCTAssertEqual(($0 as? VMFieldIssue)?.target, .model)
            XCTAssertEqual(($0 as? VMFieldIssue)?.target.tab, .hardware)
        }
        draft.tuning.model = "default"
        XCTAssertThrowsError(try draft.verifyResources(info)) {
            XCTAssertEqual(($0 as? VMFieldIssue)?.target.tab, .priorities)
            XCTAssertEqual(($0 as? VMFieldIssue)?.target.step, 1)
        }
        draft.tuning.percent = 100
        try draft.verifyResources(info, includeNetwork: false)
        XCTAssertThrowsError(try draft.verifyResources(info)) {
            XCTAssertEqual(($0 as? VMFieldIssue)?.target, .nic(0, .receive))
            XCTAssertEqual(($0 as? VMFieldIssue)?.target.step, 2)
        }
        draft.tuning.nics = [VMNetworkLimit(send: -1)]
        draft.tuning.disks = [VMDiskLimit(writeIOPS: -1)]
        XCTAssertThrowsError(try draft.verifyResources(info)) {
            XCTAssertEqual(($0 as? VMFieldIssue)?.target, .disk(0, .writeIOPS))
        }
        draft.tuning.disks = []
        XCTAssertThrowsError(try draft.verifyResources(info)) {
            XCTAssertEqual(($0 as? VMFieldIssue)?.target, .nic(0, .send))
        }
    }

    func testWizardKeepsDraftAndRedirectsValidationToOriginalStep() {
        let vm = SiteWizardModel()
        XCTAssertFalse(vm.dirty)
        vm.aliases = "extra.example.org"
        XCTAssertTrue(vm.dirty)
        vm.domain = "demo.example.org"
        vm.kind = .node
        vm.port = "70000"
        vm.step = 2
        vm.next()
        XCTAssertEqual(vm.problem?.target, .port)
        XCTAssertEqual(vm.step, 1)
        vm.port = "8080"
        vm.next()
        XCTAssertEqual(vm.step, 2)
        XCTAssertNil(vm.problem)
        XCTAssertEqual(vm.aliases, "extra.example.org")
        vm.basicPassword = "secret"
        vm.clearSecrets()
        XCTAssertTrue(vm.basicPassword.isEmpty)
    }

    func testSheetHasBoundedHeightAndScrollsToTheInvalidField() async throws {
        let issue = FormIssue("last", tr("Enter a port between 1 and 65535."))
        let view = EditorSheet(title: "Editor", symbol: "square", context: "Test", dirty: true) {
            ForEach(0..<15, id: \.self) { i in
                Field(label: String(i)) { TextField("Value", text: .constant("")).formField() }
            }
            Field(label: tr("Port")) {
                TextField("Port", text: .constant("70000")).formField().formTarget("last", issue)
            }
        } actions: { Button(tr("Save")) {}.buttonStyle(ActionStyle(primary: true)) }
        let controller = NSHostingController(rootView: view)
        let size = controller.sizeThatFits(in: LayoutMetrics.minimumWindowSize)
        XCTAssertEqual(size.width, LayoutMetrics.editorWidth, accuracy: 1)
        XCTAssertLessThanOrEqual(size.height, LayoutMetrics.editorHeight)
        let panel = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        panel.contentView = controller.view
        defer { panel.contentView = nil }
        controller.view.layoutSubtreeIfNeeded()
        func scroll(in node: NSView) -> NSScrollView? {
            if let scroll = node as? NSScrollView, scroll.documentView?.bounds.height ?? 0 > size.height { return scroll }
            return node.subviews.lazy.compactMap { scroll(in: $0) }.first
        }
        for _ in 0..<50 {
            if let viewport = scroll(in: controller.view), viewport.documentVisibleRect.minY > 0 {
                XCTAssertLessThan(viewport.bounds.height, size.height - LayoutMetrics.buttonHeight)
                return
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("The invalid field is still off screen")
    }
}
