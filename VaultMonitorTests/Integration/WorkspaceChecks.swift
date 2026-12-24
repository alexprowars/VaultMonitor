import SwiftUI
import XCTest
@testable import VaultMonitor

extension ConnectionTests {
    @MainActor
    func checkWorkspaceResize(_ workspace: Workspace, window: NSWindow, terminal: NSView) async throws {
        let host = try XCTUnwrap(window.contentView)
        let originalSize = host.bounds.size
        let language = Localization.shared.selection.language
        let processes = workspace.sections.processes
        let tab = workspace.terminal.active.id
        defer {
            workspace.inspectorVisible = false
            workspace.inspection = nil
            processes.tree = false
            processes.collapsed.removeAll()
            processes.paused = false
            processes.query = ""
            processes.selection = nil
            processes.records.reset()
            Localization.shared.select(language)
            window.setContentSize(originalSize)
            host.layoutSubtreeIfNeeded()
        }

        func processList(in view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView, scroll.bounds.width >= Page.processes.minimumContentWidth - 1,
               (scroll.documentView?.bounds.height ?? 0) > 100 * LayoutMetrics.rowHeight { return scroll }
            return view.subviews.lazy.compactMap { processList(in: $0) }.first
        }

        processes.tree = true
        processes.paused = true
        try await waitUntil("initial process list") { processes.records.hasValue(for: workspace.refreshID) }
        processes.query = "worker"
        processes.collapsed = [9020]
        processes.records.value = (1...120).map {
            ProcessRow(id: 9000 + $0, user: "fixture", cpu: Double($0), memory: 1024, state: "S", name: "worker-\($0)",
                       parent: $0 == 21 ? 9020 : 0)
        }
        try await waitUntil("long process list") { processList(in: host) != nil }
        let tableScroll = try XCTUnwrap(processList(in: host))
        let pageScroll = try XCTUnwrap(tableScroll.enclosingScrollView)
        let pageStart = pageScroll.convert(pageScroll.bounds, to: host).minX
        processes.selection = 9060
        try await waitUntil("process inspector") { workspace.inspectorVisible && workspace.inspection?.id == "pid-9060" }
        host.layoutSubtreeIfNeeded()
        let first = 56
        tableScroll.contentView.scroll(to: NSPoint(x: 0, y: CGFloat(first) * LayoutMetrics.rowHeight + 4))
        tableScroll.reflectScrolledClipView(tableScroll.contentView)
        try await Task.sleep(for: .milliseconds(130))
        let sort = processes.sort
        let sizes = [LayoutMetrics.minimumWindowSize, CGSize(width: 1152, height: 740), originalSize]
        for size in sizes {
            Localization.shared.select(size.width == 1152 ? .en : .ru)
            window.setContentSize(size)
            try await Task.sleep(for: .milliseconds(150))
            host.layoutSubtreeIfNeeded()
            XCTAssertEqual(host.bounds.size, size)
            XCTAssertTrue(processList(in: host) === tableScroll)
            XCTAssertTrue(processes.tree)
            XCTAssertEqual(processes.collapsed, [9020])
            XCTAssertEqual(processes.sort, sort)
            XCTAssertEqual(processes.selection, 9060)
            XCTAssertEqual(processes.query, "worker")
            XCTAssertEqual(workspace.inspection?.id, "pid-9060")
            XCTAssertEqual(Int(tableScroll.documentVisibleRect.minY / LayoutMetrics.rowHeight), first)
            let frame = tableScroll.convert(tableScroll.bounds, to: host)
            let viewport = pageScroll.convert(pageScroll.bounds, to: host)
            XCTAssertEqual(viewport.minX, pageStart, accuracy: 1)
            XCTAssertEqual(viewport.maxX + Spacing.row + WorkspaceLayout.inspectorWidth, size.width - Spacing.workspace, accuracy: 1)
            XCTAssertGreaterThanOrEqual(frame.width, Page.processes.minimumContentWidth - 1)
            XCTAssertGreaterThan(frame.height, 180)
            XCTAssertEqual(workspace.terminal.active.id, tab)
            XCTAssertTrue(workspace.terminal.active.shell.view === terminal)
            XCTAssertTrue(terminal.isDescendant(of: host))
            XCTAssertFalse(workspace.terminal.active.shell.finished)
            XCTAssertFalse(terminal.convert(terminal.bounds, to: host).intersects(frame))
        }
        processes.query = ""
        XCTAssertEqual(processes.filtered.count, 119)
        XCTAssertFalse(processes.filtered.contains { $0.id == 9021 })
        processes.sortBy(.init(\.id))
        XCTAssertEqual(processes.filtered.first?.id, 9001)
        processes.sortBy(.init(\.id))
        XCTAssertEqual(processes.filtered.first?.id, 9120)
        XCTAssertEqual(processes.selection, 9060)
        processes.sort = sort

        let services = workspace.sections.services
        services.records.reset()
        workspace.page = .services
        defer {
            services.query = ""
            workspace.page = .processes
        }
        try await waitUntil("services for window resize") { services.records.hasValue(for: workspace.refreshID) }
        let updated = services.records.updated
        services.query = "mysql"
        let service = try XCTUnwrap(services.visible.first)
        workspace.inspect(.service(service))
        for size in [CGSize(width: 1152, height: 740), LayoutMetrics.minimumWindowSize] {
            window.setContentSize(size)
            try await Task.sleep(for: .milliseconds(90))
            host.layoutSubtreeIfNeeded()
            XCTAssertEqual(services.query, "mysql")
            XCTAssertEqual(services.records.updated, updated)
            XCTAssertTrue(workspace.inspectorVisible)
            XCTAssertEqual(workspace.inspection?.id, service.id)
            XCTAssertEqual(workspace.terminal.active.id, tab)
            XCTAssertTrue(workspace.terminal.active.shell.view === terminal)
        }
        let packages = workspace.sections.packages
        workspace.page = .packages
        try await waitUntil("available updates") { packages.updateCount > 0 && !packages.records.loading }
        packages.updates = true
        let update = try XCTUnwrap(packages.filtered.first)
        packages.checked = [update.id]
        packages.selection = update.id
        try await waitUntil("package inspector") { workspace.inspection?.id == update.id }
        let indexDate = packages.records.updated
        for size in [CGSize(width: 1152, height: 740), LayoutMetrics.minimumWindowSize] {
            window.setContentSize(size)
            try await Task.sleep(for: .milliseconds(90))
            host.layoutSubtreeIfNeeded()
            XCTAssertEqual(packages.selection, update.id)
            XCTAssertEqual(packages.checked, [update.id])
            XCTAssertEqual(packages.records.updated, indexDate)
            XCTAssertEqual(workspace.inspection?.id, update.id)
            if case .details(let title, _, _, _, _) = workspace.inspection {
                XCTAssertEqual(title, update.name)
            } else { XCTFail("Expected package details") }
            XCTAssertEqual(try packages.upgradeBatch?.command(), try Debian.PackageAction.upgrade(update.name).command())
        }
        packages.updates = false
        packages.selection = nil
        try await checkResourceTables(workspace, window: window)
        XCTAssertEqual(workspace.terminal.active.id, tab)
        XCTAssertTrue(workspace.terminal.active.shell.view === terminal)
    }

    @MainActor private func checkResourceTables(_ workspace: Workspace, window: NSWindow) async throws {
        let host = try XCTUnwrap(window.contentView)
        let docker = workspace.sections.docker
        let samba = workspace.sections.samba
        defer {
            docker.runningOnly = false
            docker.query = ""
            samba.resources.query = ""
            samba.section = 0
        }
        Localization.shared.select(.ru)
        window.setContentSize(LayoutMetrics.minimumWindowSize)
        workspace.page = .docker
        try await waitUntil("Docker container list") { docker.containers.hasValue(for: workspace.refreshID) }
        docker.query = "nginx"
        docker.runningOnly = true
        let web = try XCTUnwrap(docker.visibleContainers.first)
        workspace.inspect(.container(web))
        for size in [CGSize(width: 1152, height: 740), LayoutMetrics.minimumWindowSize] {
            window.setContentSize(size)
            try await Task.sleep(for: .milliseconds(90))
            host.layoutSubtreeIfNeeded()
            XCTAssertEqual(docker.query, "nginx")
            XCTAssertTrue(docker.runningOnly)
            XCTAssertEqual(docker.visibleContainers.map(\.id), [web.id])
            XCTAssertEqual(workspace.inspection?.id, web.id)
            XCTAssertTrue(workspace.inspectorVisible)
            XCTAssertTrue(docker.isCurrent(web, matchingPorts: true))
        }

        workspace.page = .samba
        try await waitUntil("Samba share list") { samba.inventory.hasValue(for: workspace.refreshID) }
        samba.resources.query = "Media"
        func tabs(in view: NSView) -> PanelTabControl? {
            if let tabs = view as? PanelTabControl { return tabs }
            return view.subviews.lazy.compactMap { tabs(in: $0) }.first
        }
        host.layoutSubtreeIfNeeded()
        let control = try XCTUnwrap(tabs(in: host))
        let menu = try XCTUnwrap(control.more.menu)
        XCTAssertFalse(control.more.isHidden)
        let index = try XCTUnwrap(menu.items.firstIndex { $0.title == "Time Machine" })
        menu.performActionForItem(at: index)
        try await Task.sleep(for: .milliseconds(100))
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(samba.section, 3)
        let selected = try XCTUnwrap((0..<control.segments.segmentCount).first { $0 == control.segments.selectedSegment })
        XCTAssertEqual(control.segments.label(forSegment: selected), "Time Machine")
        XCTAssertEqual(samba.resources.query, "Media")
        let inventory = try XCTUnwrap(samba.inventory.value)
        XCTAssertEqual(samba.backups.filtered(inventory, machine: true).map(\.name), ["Time Machine"])
    }
}
