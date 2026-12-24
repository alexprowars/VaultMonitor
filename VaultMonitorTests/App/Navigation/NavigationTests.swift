import XCTest
@testable import VaultMonitor

final class NavigationTests: XCTestCase {
    @MainActor func testGroupedSectionsInSidebarAndCommandPalette() throws {
        XCTAssertNil(Page(rawValue: "SSL"))
        XCTAssertNil(Page(rawValue: "Firewall"))
        XCTAssertEqual(Page.samba.title, "Samba")
        let workspace = Workspace()
        let palette = PaletteViewModel()
        func command(_ query: String) throws -> PaletteEntry {
            palette.query = query
            let entries = palette.entries(servers: [], keys: [], connected: true)
            XCTAssertEqual(entries.count, 1, query)
            return try XCTUnwrap(entries.first)
        }
        try command("SMB").run(workspace)
        XCTAssertEqual(workspace.page, .samba)
        for query in ["UFW", "Firewall", tr("Firewall")] {
            workspace.sections.network.section = .speed
            try command(query).run(workspace)
            XCTAssertEqual(workspace.page, .network)
            XCTAssertEqual(workspace.sections.network.section, .firewall)
        }
        for query in ["SSL", "Certbot"] {
            workspace.sections.web.section = .php
            try command(query).run(workspace)
            XCTAssertEqual(workspace.page, .web)
            XCTAssertEqual(workspace.sections.web.section, .ssl)
        }
        XCTAssertEqual(workspace.sections.network.section, .firewall)
    }

    func testPaletteAndServiceBoot() throws {
        var row = try XCTUnwrap(ServiceRow.parse("Id=nginx.service\nActiveState=active\nUnitFileState=enabled\nCanStart=yes\nCanStop=yes\nSubState=running").first)
        let container = ContainerRow(id:"123456789abc",name:"mysql",image:"mysql:8",state:"running",status:"Up (healthy)",ports:"")
        let share = SambaShare(name:"Media",options:["available":"yes","path":"/srv/media"],editable:true,days:0)
        let commands = PaletteEntry.resources([row],[container],[share])
        for term in ["перезапустить nginx","nginx Restart","открыть Media","логи mysql","обновить контейнер"] {
            XCTAssertEqual(commands.filter { $0.matches(term) }.count, 1, term)
        }
        let installed = ServiceRow.parse("Id=nginx.service\nActiveState=active\nUnitFileState=enabled\nSubState=running\n--vault-unit-files--\nnginx.service enabled enabled\nrsync.service disabled enabled\ncron@.service disabled enabled\n")
        XCTAssertEqual(installed.map(\.id), ["nginx.service","rsync.service"])
        XCTAssertTrue(installed[1].configurable)
        let disable = try row.toggleBoot()
        XCTAssertTrue(disable.command.contains("disable -- nginx.service"))
        XCTAssertFalse(disable.command.contains("--now"))
        row.boot = "disabled"
        XCTAssertTrue(try row.toggleBoot().command.contains("enable -- nginx.service"))
        row.boot = "static"
        XCTAssertThrowsError(try row.toggleBoot())
        XCTAssertEqual(container.health,"healthy")
    }

    @MainActor func testTabsAndMenuPrivacy() throws {
        let browser = FileBrowser()
        let root = browser.remote.current
        browser.remote.add("/tmp")
        XCTAssertEqual(browser.remote.tabs.count, 2)
        XCTAssertEqual(browser.local.tabs.count, 1)
        browser.remote.close(browser.remote.current)
        XCTAssertTrue(root === browser.remote.current)
        XCTAssertEqual(MenuMetrics.title(nil, locked: true), "VaultMonitor")
        XCTAssertTrue(MenuMetrics.title(nil, locked: false).contains("RAM"))
        let icon = try XCTUnwrap(MenuMetrics.icon(nil))
        XCTAssertTrue(icon.isTemplate)
        XCTAssertGreaterThan(icon.size.width, 0)
        let data = "MemTotal 100\nSwapTotal 0\nSwapFree 0\ndisk 10 5\nnet 10 10\n"
        let low = try Reading(data + "MemAvailable 91\nuptime 5\ncpu 100 50")
        let high = try Reading(data + "MemAvailable 0\nuptime 6\ncpu 200 50", previous: low)
        XCTAssertEqual(MenuMetrics.icon(low.usage)?.size, icon.size)
        XCTAssertEqual(MenuMetrics.icon(high.usage)?.size, icon.size)
    }
}
