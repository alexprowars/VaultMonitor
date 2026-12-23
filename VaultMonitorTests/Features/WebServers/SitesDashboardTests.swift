import XCTest
@testable import VaultMonitor

@MainActor
final class SitesDashboardTests: XCTestCase {
    func testRowsFiltersAndProjectNavigation() throws {
        let inventory = NginxInventory("flegacy.conf\0fdev/foo\0fshop.conf\0lshop-site\0/etc/nginx/sites-available/shop.conf\0ldev-site\0/etc/nginx/sites-available/dev/foo\0")
        let json = #"""
        {
          "/etc/nginx/sites-available/shop.conf": {
            "summary":{"domains":["shop.example.org","store.example.org"],"runtime":"php","tls":true,"port":443,
                       "root":"/srv/live/public","pool":{"version":"8.4","name":"sales","endpoint":"127.0.0.1:9000","live":true},
                       "certificate":"shop.example.org","expires":4102444800,"status":200,"milliseconds":12},
            "statistics":{"minutes":[60,74],"partialMinute":true}},
          "/etc/nginx/sites-available/dev/foo": {
            "summary":{"domains":["dev.example.org"],"runtime":"static","tls":false,"port":80,"failure":"timeout"},
            "statistics":{"issue":"shared"}}
        }
        """#
        let dashboard = SitesDashboard(inventory: inventory, reports: try JSONDecoder().decode([String:SiteSnapshot].self, from: Data(json.utf8)))
        let web = WebServersViewModel()
        let sites = web.sites
        sites.dashboard.value = dashboard
        XCTAssertEqual(web.section, .sites)
        XCTAssertFalse(sites.checks)
        XCTAssertEqual(dashboard.rows.count, 3)
        sites.query = "STORE live sales"
        let shop = try XCTUnwrap(sites.visible(statistics: false).first)
        XCTAssertEqual(shop.id, "shop.conf")
        XCTAssertEqual(shop.name, "shop.example.org")
        XCTAssertEqual(shop.subtitle, "store.example.org")
        XCTAssertEqual(shop.info?.url?.absoluteString, "https://shop.example.org/")
        XCTAssertEqual(shop.info?.runtimeName, "PHP 8.4")
        XCTAssertEqual(shop.stats?.rate, "≥74")
        XCTAssertFalse(shop.attention)
        sites.query = ""
        XCTAssertEqual(sites.visible(statistics: true).first?.id, shop.id)
        sites.filter = .enabled
        XCTAssertEqual(sites.visible(statistics: true).map(\.id), ["shop.conf", "dev/foo"])
        sites.filter = .attention
        XCTAssertEqual(sites.visible(statistics: false).map(\.id), ["dev/foo", "legacy.conf"])
        sites.filter = .disabled
        XCTAssertEqual(sites.visible(statistics: false).map(\.id), ["legacy.conf"])
        web.section = .statistics
        web.open(shop.site)
        XCTAssertEqual(web.section, .sites)
        XCTAssertEqual(web.sites.project?.site.id, "shop.conf")
        web.closeProject()
        XCTAssertEqual(web.section, .statistics)
        XCTAssertNil(web.sites.project)
        sites.checks = true
        XCTAssertNil(sites.dashboard.value)
    }

    func testServerSuppliedPathsAndDomainsAreNotBlindlyOpened() throws {
        let json = #"{"domains":["https://invalid/path"],"runtime":"proxy","tls":false,"port":80,"root":"/srv/$host/../etc"}"#
        let info = try JSONDecoder().decode(SiteIdentity.self, from: Data(json.utf8))
        XCTAssertNil(info.webRoot)
        XCTAssertNil(info.url)
    }

    func testProjectActionsBindSpecificVersionsAndKeepParametersOffCommandLine() throws {
        let json = #"""
        {"revision":"v3","domains":["shop.example.org"],"canLog":false,"targets":[],"statistics":{"issue":"off"},
         "database":{"engine":"postgres","name":"store_db","revision":"link1"},
         "releases":{"link":"/srv/store/current","revision":"link2","active":"v1",
                     "choices":[{"name":"v1","revision":"a"},{"name":"v2","revision":"b"}]}}
        """#
        let report = try JSONDecoder().decode(SiteReport.self, from: Data(json.utf8))
        let vm = SiteDetailsModel(NginxSite(id: "shop.conf", state: .enabled("shop.conf")))
        let unlink = try vm.link(nil, to: report)
        let request = try XCTUnwrap(try JSONSerialization.jsonObject(with: unlink.pythonRequest(.web)) as? [String:String])
        XCTAssertEqual(request["linkRevision"], "link1")
        XCTAssertEqual(request["revision"], "v3")
        XCTAssertFalse(unlink.command.contains("store_db"))
        XCTAssertThrowsError(try vm.link(SiteDatabaseLink(engine: "postgres", name: "-dangerous"), to: report))
        let releases = try XCTUnwrap(report.releases)
        XCTAssertThrowsError(try vm.activate(releases.choices[0], in: report))
        let change = try vm.activate(releases.choices[1], in: report)
        let params = try XCTUnwrap(try JSONSerialization.jsonObject(with: change.pythonRequest(.web)) as? [String:Any])
        XCTAssertEqual(params["linkRevision"] as? String, "link2")
        XCTAssertEqual((params["release"] as? [String:String])?["revision"], "b")
        XCTAssertTrue(change.detail.contains("v1 → v2"))
        XCTAssertFalse(change.command.contains("/srv/store/current"))
    }
}
