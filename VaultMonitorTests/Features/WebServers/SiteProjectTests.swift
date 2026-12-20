import XCTest
@testable import VaultMonitor

@MainActor
final class SiteProjectTests: XCTestCase {
    let pool = PHPDestination(version: "8.4", name: "test", endpoint: "unix:/run/php/test.sock", live: true)

    func testOptionalDatabaseAccountOnlyTravelsInSSHInput() throws {
        let vm = SiteWizardModel()
        vm.domain = "shop.example.org"
        vm.database = "mysql"
        vm.dbName = "shop_prod"
        let secret = "S3'cr\\et-тест"
        func payload(_ change: RemoteChange) throws -> [String:Any] {
            try XCTUnwrap(try JSONSerialization.jsonObject(with: XCTUnwrap(change.input)) as? [String:Any])
        }
        XCTAssertNil(try payload(vm.create())["dbLogin"])
        vm.createUser = true
        vm.username = "shop_user"
        vm.password = secret
        XCTAssertThrowsError(try vm.create())
        vm.confirmation = secret
        let change = try vm.create()
        let login = try XCTUnwrap(try payload(change)["dbLogin"] as? [String:String])
        XCTAssertEqual(login, ["name":"shop_user", "password":secret])
        XCTAssertTrue(change.detail.contains("shop_user@localhost → shop_prod"))
        for field in [vm.summary, change.command, change.title, change.detail, change.success ?? ""] {
            XCTAssertFalse(field.contains(secret))
        }
        vm.database = "postgres"
        XCTAssertFalse(vm.createUser)
        XCTAssertTrue(vm.password.isEmpty && vm.confirmation.isEmpty && vm.username.isEmpty)
        vm.createUser = true
        vm.username = "shop_role"
        vm.password = secret
        vm.confirmation = secret
        XCTAssertTrue(try vm.create().detail.contains("shop_role → shop_prod"))
        vm.createUser = false
        XCTAssertNil(try payload(vm.create())["dbLogin"])
        XCTAssertTrue(vm.password.isEmpty && vm.confirmation.isEmpty)
        vm.database = ""
        XCTAssertNil(try payload(vm.create())["dbName"])
    }

    func testRejectsProtectedNamesAndInvalidCredentials() throws {
        let vm = SiteWizardModel()
        vm.domain = "shop.example.org"
        vm.dbName = "shop"
        for (engine, reserved) in [("mysql", "root"), ("postgres", "postgres")] {
            vm.database = engine
            vm.createUser = true
            vm.password = "pass"
            vm.confirmation = "pass"
            for name in [reserved, "", "name' sql", "bad@host", String(repeating: "a", count: 64)] {
                vm.username = name
                XCTAssertThrowsError(try vm.create())
            }
            vm.username = "shop"
            for invalid in ["", "abc\ndef", String(repeating: "a", count: 256)] {
                vm.password = invalid
                vm.confirmation = invalid
                XCTAssertThrowsError(try vm.create())
            }
        }
    }

    func testDomainFolderAndProvisioning() throws {
        let wizard = SiteWizardModel()
        wizard.targets.value = [pool]
        wizard.domain = "Blog.Example.org"
        wizard.folder = "dev/blog"
        wizard.pool = pool.id
        wizard.database = "postgres"
        wizard.dbName = "blogapp"
        wizard.tls = true
        wizard.email = "admin@example.org"
        XCTAssertThrowsError(try wizard.create())
        wizard.terms = true
        let change = try wizard.create()
        XCTAssertTrue(change.detail.contains("/etc/nginx/sites-enabled/dev-blog-blog.example.org.conf"))
        XCTAssertFalse(change.command.contains("admin@example.org"))
        let data = try XCTUnwrap(change.input)
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String:Any])
        XCTAssertEqual(object["root"] as? String, "/var/www/blog.example.org")
        XCTAssertEqual(object["dbName"] as? String, "blogapp")
        XCTAssertEqual((object["target"] as? [String:Any])?["name"] as? String, "test")
        wizard.dbName = "one; echo test"
        XCTAssertThrowsError(try wizard.create())
        wizard.database = ""
        wizard.folder = "dev/../bad"
        XCTAssertThrowsError(try wizard.create())
        wizard.folder = ""
        for bad in ["/var", "/srv", "/srv/../etc", "/srv/a;test", "/srv/.hidden", "/etc/nginx"] {
            wizard.root = bad
            XCTAssertThrowsError(try wizard.create())
        }
    }

    func testSwitchIsScopedToSelectedSiteAndRevision() throws {
        let vm = SiteDetailsModel(NginxSite(id: "dev/example.conf", state: .enabled("dev-example.conf")))
        let json = #"{"revision":"r4","domains":["blog.example.org"],"endpoint":"unix:/run/php/old.sock","canLog":false,"statistics":{"counts":[0,8,2,1,1],"bytes":218},"targets":[{"version":"8.4","name":"test","endpoint":"unix:/run/php/test.sock","live":true}]}"#
        let report = try JSONDecoder().decode(SiteReport.self, from: Data(json.utf8))
        XCTAssertEqual(report.statistics.count, 12)
        XCTAssertThrowsError(try vm.change(report, changePHP: true))
        vm.selected = pool.id
        let change = try vm.change(report, changePHP: true)
        let data = try XCTUnwrap(change.input)
        let request = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String:Any])
        XCTAssertEqual(request["path"] as? String, "/etc/nginx/sites-available/dev/example.conf")
        XCTAssertEqual(request["revision"] as? String, "r4")
        XCTAssertTrue(change.detail.contains(pool.endpoint))
        XCTAssertThrowsError(try vm.change(report, changePHP: false))
    }

    func testOPcacheTargetsFPMAndNeedsExplicitReset() throws {
        XCTAssertThrowsError(try OPcacheRequest(pool).reset())
        let reset = try OPcacheRequest(pool, reset: true).reset()
        XCTAssertTrue(reset.destructive)
        XCTAssertTrue(reset.command.contains("cgi-fcgi"))
        XCTAssertFalse(reset.command.contains(pool.endpoint))
        XCTAssertTrue(reset.detail.contains(pool.endpoint))
    }
}
