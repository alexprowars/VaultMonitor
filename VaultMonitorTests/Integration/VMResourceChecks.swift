import SwiftUI
import SwiftData
import XCTest
@testable import VaultMonitor

extension ConnectionTests {
    @MainActor func checkVMResources(_ workspace: Workspace, _ connection: SSHSession, _ vm: VMViewModel) async throws {
        let pool = try XCTUnwrap(vm.feed.value?.availablePools.first)
        let previous = Localization.shared.selection.language
        Localization.shared.select(.ru)
        defer { Localization.shared.select(previous) }

        func check<V: View>(_ view: V, _ name: String, _ width: CGFloat, _ height: CGFloat,
                            ready: @escaping @MainActor () -> Bool) async throws {
            let frame = NSRect(x: 0, y: 0, width: width, height: height)
            let content = view.environment(workspace).modifier(AppTheme())
            let controller = NSHostingController(rootView: content)
            let host = controller.view
            let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.contentView = host
            defer { window.contentView = nil }
            host.layoutSubtreeIfNeeded()
            try await waitUntil(name, ready)
            try await Task.sleep(for: .milliseconds(150))
            host.layoutSubtreeIfNeeded()
            // Propose the real viewport so ViewThatFits can select compact controls.
            let size = controller.sizeThatFits(in: frame.size)
            XCTAssertLessThanOrEqual(size.width, width + 1, name)
            XCTAssertLessThanOrEqual(size.height, height + 1, name)
        }

        if vm.section == .agent {
            let data = try XCTUnwrap(vm.feed.value)
            let guest = try XCTUnwrap(vm.current)
            let info = Feed<VMGuestAgentInfo>()
            let view = VMGuestAgentView(connection: connection, vm: vm, data: data, guest: guest, blocked: false, report: info)
            try await check(view.padding(14).background(Palette.canvas), "agent-ready", 710, 455) {
                info.value != nil || info.error != nil
            }
            XCTAssertEqual(info.value?.version, "10.0.2", info.error ?? "")
            XCTAssertEqual(info.value?.capabilities.count, 4)
            let other = try XCTUnwrap(data.machines.first(where: { $0.off }))
            vm.selected = other.id
            try await check(VMView(connection: connection, vm: vm).padding(14).background(Palette.canvas),
                            "agent-off", 742, 555) { vm.current?.off == true }
            vm.selected = guest.id
            let account = VMSSHProfile(user: "alex", keyID: UUID(), encrypted: true)
            let confirm = VMGuestServiceSheet(connection: connection, guest: guest, service: .install, profile: account)
            try await check(confirm, "agent-install", 520, 470) { true }
            var cloud = VMRequest(.create)
            cloud.mode = "cloud"
            cloud.installGuestAgent = true
            let wizard = Feed<VMInventory>()
            try await check(VMEditor(connection: connection, draft: cloud, inventory: wizard), "cloud-agent", 580, 565) {
                wizard.value != nil || wizard.error != nil
            }
            return
        }

        if vm.section == .pci {
            let data = try XCTUnwrap(vm.feed.value)
            let info = try XCTUnwrap(data.pci)
            let running = try XCTUnwrap(vm.current)
            XCTAssertEqual(info.ordered(for: running).first?.owner, running.id)
            try await check(VMView(connection: connection, vm: vm).padding(14).background(Palette.canvas),
                            "pci-running", 742, 555) { vm.current != nil }
            let other = try XCTUnwrap(data.machines.first(where: { $0.off }))
            vm.selected = other.id
            let available = info.groups.filter { $0.canAssign(to: other, support: info) }
            XCTAssertEqual(available.count, 1)
            XCTAssertEqual(available.first?.members.count, 2)
            try await check(VMView(connection: connection, vm: vm).padding(14).background(Palette.canvas),
                            "pci-off", 742, 555) { vm.current?.off == true }
            vm.selected = running.id
            return
        }

        if vm.section == .usb {
            let data = try XCTUnwrap(vm.feed.value)
            let devices = try XCTUnwrap(data.usb)
            let running = try XCTUnwrap(vm.current)
            XCTAssertEqual(devices.first?.actions(for: running), [.detachUSB, .forgetUSB])
            XCTAssertTrue(devices.filter { !$0.reason.isEmpty }.allSatisfy { $0.actions(for: running).isEmpty })
            try await check(VMView(connection: connection, vm: vm).padding(14).background(Palette.canvas),
                            "usb-running", 742, 555) { vm.current != nil }
            let other = try XCTUnwrap(data.machines.first(where: { $0.off }))
            vm.selected = other.id
            XCTAssertEqual(devices.first { $0.reason == "missing" }?.actions(for: other), [.forgetUSB])
            try await check(VMView(connection: connection, vm: vm).padding(14).background(Palette.canvas),
                            "usb-off", 742, 555) { vm.current?.off == true }
            vm.selected = running.id
            return
        }

        if vm.section == .shares {
            try await check(VMView(connection: connection, vm: vm).padding(14).background(Palette.canvas),
                            "shares", 742, 555) { vm.current != nil }
            let data = try XCTUnwrap(vm.feed.value)
            let current = try XCTUnwrap(vm.current)
            XCTAssertEqual(current.shares?.count, 2)
            XCTAssertEqual(current.shares?.first?.canMount(in: current), true)
            var draft = VMShareDraft(guest: try XCTUnwrap(data.machines.first(where: { $0.off })),
                                     mounts: data.mounts, support: try XCTUnwrap(data.shareSupport))
            draft.request.path = "/mnt/Hole/Exchange"
            draft.request.readonly = false
            try await check(VMShareEditor(connection: connection, draft: draft), "share-editor", 560, 510) { true }
            return
        }

        if vm.section == .machines || vm.section == .console {
            try await check(VMView(connection: connection, vm: vm).padding(14).background(Palette.canvas),
                            vm.section == .machines ? "ssh-list" : "ssh-console", 742, 555) { vm.current != nil }
            if vm.section == .console {
                let active = try XCTUnwrap(vm.current)
                XCTAssertEqual(active.videoModel, "virtio")
                XCTAssertFalse(VMRequest(.video, active).virtioVideo)
                let other = try XCTUnwrap(vm.feed.value?.machines.first(where: { $0.off }))
                let request = VMRequest(.video, other)
                XCTAssertTrue(request.virtioVideo)
                let change = try request.change()
                XCTAssertTrue(change.destructive)
                XCTAssertTrue(change.detail.contains("VirtIO-GPU"))
                vm.selected = other.id
                defer { vm.selected = active.id }
                try await check(VMView(connection: connection, vm: vm).padding(14).background(Palette.canvas),
                                "video-off", 742, 555) { vm.current?.off == true }
                return
            }
            let draft = VMImportDraft(pool: pool)
            let sheet = VMImportSheet(connection: connection, vm: vm, draft: draft)
            try await check(sheet, "import-source", 650, 625) { !draft.files.isEmpty || draft.error != nil }
            let file = try XCTUnwrap(draft.files.first(where: { $0.name == "debian-12.ova" }), draft.error ?? "")
            draft.select(file)
            await draft.load(on: connection)
            let preview = try XCTUnwrap(draft.preview, draft.error ?? "")
            XCTAssertEqual(preview.disks.count, 2)
            XCTAssertTrue(draft.efi)
            draft.boot = 1
            try await check(sheet, "import-review", 650, 625) { draft.preview != nil }
            let inventory = try XCTUnwrap(vm.feed.value)
            let request = try draft.request(inventory)
            draft.name = vm.current?.name ?? ""
            XCTAssertThrowsError(try draft.request(inventory))
            draft.name = request.name
            draft.memory = "128"
            XCTAssertThrowsError(try draft.request(inventory))
            var refreshed = false
            let job = VMImportJob(request, count: 2, on: connection) { refreshed = true }
            try await waitUntil("VM import") { job.progress != nil || !job.running }
            try await check(VMImportBar(job: job) {}, "import-bar", 690, 90) { true }
            try await waitUntil("VM import complete") { !job.running }
            XCTAssertNil(job.error)
            XCTAssertTrue(refreshed)
            XCTAssertEqual(job.progress?.stage, .complete)
            let guest = try XCTUnwrap(vm.current)
            let addresses = Feed<[String]>()
            let editor = VMSSHController.Editor(guest: guest, host: connection.profile.id, profile: .init(),
                                                tab: nil, message: nil)
            let settings = VMSSHSettingsView(editor: editor, connection: connection, addresses: addresses)
                .modelContainer(for: SSHKey.self, inMemory: true)
            try await check(settings, "ssh-form", 530, 500) { addresses.value != nil || addresses.error != nil }
            XCTAssertEqual(addresses.value?.first, "192.168.122.5")
            let db = try ModelContainer(for: SSHKey.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            let identity = UUID()
            db.mainContext.insert(SSHKey(id: identity, name: "Debian SSH", fingerprint: "test", encrypted: true))
            try db.mainContext.save()
            let locked = VMSSHController.Editor(guest: guest, host: connection.profile.id,
                profile: .init(user: "debian", keyID: identity, encrypted: true), tab: nil, message: nil)
            let fresh = Feed<[String]>()
            let unlock = VMSSHSettingsView(editor: locked, connection: connection, addresses: fresh).modelContainer(db)
            try await check(unlock, "ssh-unlock", 530, 550) { fresh.value != nil || fresh.error != nil }
            XCTAssertNil(fresh.error)
            return
        }

        if vm.section == .templates {
            let data = try XCTUnwrap(vm.feed.value)
            XCTAssertEqual(data.templates.count, 2)
            let item = try XCTUnwrap(data.templates.first)
            try await check(VMView(connection: connection, vm: vm).padding(14).background(Palette.canvas),
                            "templates", 742, 555) { vm.feed.value != nil }
            let deployment = item.draft(.create, inventory: data, preferredPool: "")
            let preset = try XCTUnwrap(data.templates.last).draft(.editTemplate, inventory: data, preferredPool: "")
            let guest = try XCTUnwrap(data.machines.first(where: \.off))
            let disk = VMDiskTarget(pool: pool, image: FilePath.join(pool.path, "lab.qcow2"), guest: guest, device: "vda")
            for mode in [VMDiskMode.compact, .convert] {
                let info = Feed<VMDiskInfo>()
                let tools = VMDiskTools(connection: connection, vm: vm, target: disk, feed: info, mode: mode)
                try await check(tools, mode == .convert ? "disk-convert" : "disk", 560, 510) {
                    info.value != nil || info.error != nil
                }
                XCTAssertNil(info.error)
                let image = try XCTUnwrap(info.value)
                XCTAssertEqual(image.virtual, 34359738368)
                if mode == .compact {
                    let request = try XCTUnwrap(disk.operation(image, mode: mode, output: "", compressed: false, switchGuest: false))
                    var refreshed = false
                    let job = VMDiskJob(request, on: connection) { refreshed = true }
                    try await waitUntil("disk compaction") { !job.running }
                    XCTAssertTrue(refreshed)
                    XCTAssertNil(job.error)
                    XCTAssertEqual(job.progress?.after, 900000000)
                    try await check(VMDiskJobBar(job: job) {}, "disk-bar", 690, 90) { true }
                }
            }
            vm.open(.captureTemplate, guest: guest)
            let capture = try XCTUnwrap(vm.editor)
            vm.editor = nil
            XCTAssertEqual(capture.pool, pool.id)
            XCTAssertEqual(capture.stamp, guest.stamp)
            XCTAssertEqual(try capture.change().timeout, 14400)
            for (name, request) in [("deployment", deployment), ("preset", preset), ("capture", capture),
                                    ("processor", VMRequest(.edit, guest))] {
                let feed = Feed<VMInventory>()
                try await check(VMEditor(connection: connection, draft: request, inventory: feed), name, 580, 565) {
                    feed.value != nil || feed.error != nil
                }
                XCTAssertNil(feed.error)
                if request.op == .editTemplate {
                    for step in 1...2 {
                        let source = Feed<VMInventory>()
                        let wizard = VMEditor(connection: connection, draft: request, inventory: source, step: step)
                        try await check(wizard, step == 1 ? "wizard" : "boot", 580, 565) {
                            source.value != nil || source.error != nil
                        }
                        XCTAssertNil(source.error)
                    }
                }
                if request.op == .edit {
                    let report = try XCTUnwrap(feed.value?.resourceInfo)
                    var draft = request
                    draft.setResources(report)
                    XCTAssertEqual(draft.tuning.pins, [[0, 12], [1, 13]])
                    for tab in VMResourceTab.allCases where tab != .hardware {
                        let editor = VMTuningEditor(draft: .constant(draft), tab: .constant(tab),
                                                    report: report, targets: report.disks)
                        try await check(editor.sheetBody(width: 580), String(describing: tab), 580, 465) { true }
                    }
                }
            }
            return
        }

        let catalog = Feed<ISOCatalog>()
        let chooser = ISOChooser(connection: connection, vm: vm, pool: pool, source: .ubuntu, catalog: catalog)
        try await check(chooser, "catalog", 600, 580) { catalog.value != nil || catalog.error != nil }
        XCTAssertEqual(catalog.value?.images.count, 4, catalog.error ?? "")
        try await check(ISOChooser(connection: connection, vm: vm, pool: pool, source: .url), "link", 600, 500) { true }

        let image = try XCTUnwrap(catalog.value?.images.first)
        var finished = false
        func start(_ name: String) throws -> ISODownload {
            let item = try XCTUnwrap(ISORequest(pool: pool, url: image.url, name: name, sha256: image.sha256))
            return ISODownload(item, on: connection) { finished = true }
        }
        let cancel = try start("cancel.iso")
        vm.isoDownload = cancel
        try await waitUntil("ISO progress") { cancel.progress != nil || cancel.status != .running }
        XCTAssertEqual(cancel.progress?.bytes, 20000000)
        XCTAssertTrue(vm.downloading)
        try await check(VMView(connection: connection, vm: vm).padding(14).background(Palette.canvas),
                        "progress", 742, 555) { vm.downloading }
        cancel.cancel()
        try await waitUntil("ISO cancellation") { !vm.downloading }
        XCTAssertEqual(cancel.status, .cancelled)
        XCTAssertFalse(finished)
        let failed = try start("wrong.iso")
        try await waitUntil("Checksum mismatch") { failed.status != .running }
        XCTAssertEqual(failed.status, .failed(tr("SHA-256 mismatch. The file was discarded.")))
        XCTAssertFalse(finished)
        let download = try start(image.name)
        try await waitUntil("ISO completion") { download.status != .running }
        XCTAssertEqual(download.status, .complete)
        XCTAssertEqual(download.progress?.sha256, image.sha256)
        XCTAssertTrue(finished)
        vm.isoDownload = nil
    }
}
