import XCTest
@testable import VaultMonitor

@MainActor
final class SiteProjectTests: XCTestCase {
    let pool = PHPDestination(version: "8.4", name: "test", endpoint: "unix:/run/php/test.sock", live: true)

    func testFileBackupUsesTheServerPlanIndependentlyOfWizardPathsAndDatabase() throws {
        func plan(_ fields: String) throws -> SiteArchivePlan {
            let json = """
            {"stamp":"v1","database":null,"configs":["nginx"],"archives":{"path":"/private","files":[]},\(fields)}
            """
            return try JSONDecoder().decode(SiteArchivePlan.self, from: Data(json.utf8))
        }
        let files = try plan(#""root":"/home/dev/web/shop.example.org","rootIssue":null"#)
        XCTAssertNil(files.fileRestriction)
        XCTAssertEqual(files.components(files: true, sql: true, config: false), ["files"])
        let restricted = try plan(#""root":null,"rootIssue":"access""#)
        XCTAssertEqual(restricted.fileRestriction, tr("The SSH account cannot read this folder."))
        XCTAssertEqual(restricted.components(files: true, sql: false, config: true), ["config"])
    }

    func testProcessManagerAndInstallationRequirementsFollowTheSelectedTasks() throws {
        let vm = SiteWizardModel()
        vm.domain = "jobs.example.org"
        vm.kind = .laravel
        vm.poolVersion = "8.4"
        var catalog = SiteCatalog(targets: [pool], versions: ["8.4"], certificates: [], ports: [],
                                  http2: true, http3: false, wordpress: false, node: true, composer: false, supervisor: false)
        vm.catalog.value = catalog
        XCTAssertEqual(try vm.options().processManager, .systemd)
        vm.installLaravel = true
        XCTAssertTrue(vm.needsComposer)
        XCTAssertThrowsError(try vm.options())
        vm.pool = pool.id
        vm.processManager = .supervisor
        XCTAssertTrue(vm.needsSupervisor)
        catalog.composer = true
        catalog.supervisor = true
        catalog.supervisorRunning = false
        vm.catalog.value = catalog
        XCTAssertThrowsError(try vm.options())
        vm.scheduler = false
        vm.queue = false
        XCTAssertFalse(vm.missingDependencies)
        XCTAssertNil(try vm.options().processManager)
        vm.queue = true
        catalog.supervisorRunning = true
        vm.catalog.value = catalog
        XCTAssertEqual(try vm.options().processManager, .supervisor)
        XCTAssertEqual(vm.selected, pool)
        XCTAssertTrue(vm.summary.contains("Supervisor"))
        vm.kind = .node
        XCTAssertEqual(try vm.options().processManager, .supervisor)
        vm.kind = .staticSite
        XCTAssertNil(try vm.options().processManager)
    }

    func testFreshLaravelUsesTheSelectedPoolAndKeepsCredentialsOutOfPreview() throws {
        let vm = SiteWizardModel()
        vm.kind = .laravel
        vm.domain = "fresh.example.org"
        vm.root = "/home/dev/www/fresh"
        vm.catalog.value = SiteCatalog(targets: [pool], versions: ["8.4"], certificates: [], ports: [],
                                       http2: true, http3: false, wordpress: false, node: false, composer: true)
        vm.pool = pool.id
        XCTAssertNil(try vm.options().installLaravel)
        vm.installLaravel = true
        let sqlite = try vm.request(previewOnly: true)
        XCTAssertNil(sqlite.database)
        XCTAssertNil(sqlite.dbLogin)
        XCTAssertEqual(sqlite.options?.installLaravel, true)
        XCTAssertEqual(sqlite.target, pool)
        XCTAssertTrue(vm.summary.contains("/home/dev/www/fresh/database/database.sqlite"))
        vm.database = "postgres"
        XCTAssertTrue(vm.withLogin)
        XCTAssertThrowsError(try vm.options())
        vm.password = "no-preview-secret"
        vm.confirmation = vm.password
        let preview = try vm.request(previewOnly: true)
        XCTAssertEqual(preview.dbLogin?.name, vm.username)
        XCTAssertNil(preview.dbLogin?.password)
        vm.preview.value = SitePreview(files: [], revision: "approved", laravelVersion: 13)
        XCTAssertTrue(vm.summary.contains("Laravel 13"))
        let change = try vm.create()
        XCTAssertFalse((change.detail + change.command + vm.summary).contains(vm.password))
        XCTAssertEqual(try vm.request(previewOnly: false).dbLogin?.password, vm.password)
        vm.database = ""
        XCTAssertTrue(vm.password.isEmpty)
        vm.kind = .symfony
        XCTAssertNil(try vm.options().installLaravel)
    }

    func testUncheckingWWWRemovesOnlyThePairedAliasAndItsRedirect() throws {
        let vm = SiteWizardModel()
        vm.domain = "test.home.example.org"
        vm.tls = true
        vm.certificate = "home.example.org"
        for redirect in ["www", "bare"] {
            vm.aliases = "cdn.example.org, WWW.Test.Home.Example.org docs.example.org"
            vm.canonical = redirect
            XCTAssertTrue(vm.includeWWW)
            vm.includeWWW = false
            XCTAssertFalse(vm.includeWWW)
            let options = try vm.options()
            XCTAssertEqual(options.aliases, ["cdn.example.org", "docs.example.org"])
            XCTAssertEqual(options.canonical, "none")
            XCTAssertTrue(options.forceHTTPS)
            XCTAssertEqual(options.certificate, "home.example.org")
        }
        vm.domain = "www.example.org"
        vm.includeWWW = true
        XCTAssertEqual(vm.domains.prefix(2), ["www.example.org", "example.org"])
        vm.includeWWW = false
        XCTAssertEqual(vm.domains, ["www.example.org", "cdn.example.org", "docs.example.org"])
        let result = CommandResult(code: 1, output: "", error: "VM_CONFIG_CERT_MATCH:www.test.home.example.org")
        XCTAssertThrowsError(try result.checked()) { error in
            XCTAssertTrue(error.localizedDescription.contains("www.test.home.example.org"))
            XCTAssertFalse(error.localizedDescription.contains("VM_CONFIG"))
        }
    }

    func testOptionalDatabaseAccountOnlyTravelsInSSHInput() throws {
        let vm = SiteWizardModel()
        vm.domain = "shop.example.org"
        vm.database = "mysql"
        vm.dbName = "shop_prod"
        let secret = "S3'cr\\et-тест"
        func payload(_ change: RemoteChange) throws -> [String:Any] {
            try XCTUnwrap(try JSONSerialization.jsonObject(with: change.pythonRequest(.web)) as? [String:Any])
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

    func testWordPressPreviewOmitsAllPasswordsAndKeepsTheChosenAliases() throws {
        let vm = SiteWizardModel()
        vm.kind = .wordpress
        vm.poolVersion = "8.4"
        vm.domain = "Blog.Example.org"
        vm.aliases = "blog.example.org, STORE.example.org"
        vm.canonical = "www"
        vm.next()
        XCTAssertEqual(vm.username, "web_blog_example_org")
        XCTAssertEqual(vm.dbName, "web_blog_example_org")
        vm.wpAdmin = "blogger"
        vm.wpEmail = "admin@example.org"
        vm.wpPassword = "secret-wordpress"
        vm.dbName = "blog"
        vm.username = "blog"
        vm.password = "secret-database"
        vm.confirmation = vm.password
        vm.basic = true
        vm.basicUser = "visitor"
        vm.basicPassword = "secret-basic"
        let request = try vm.request(previewOnly: true)
        XCTAssertEqual(request.options?.aliases, ["www.blog.example.org", "store.example.org"])
        XCTAssertEqual(request.options?.poolName, "web_blog_example_org")
        XCTAssertEqual(request.database, "mysql")
        XCTAssertEqual(request.dbLogin?.name, "blog")
        XCTAssertNil(request.dbLogin?.password)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(request), as: UTF8.self).contains("secret-"))
        vm.preview.value = SitePreview(files: [], revision: "approved")
        let change = try vm.create()
        XCTAssertFalse((change.detail + change.command + vm.summary).contains("secret-"))
        let payload = try XCTUnwrap(try JSONSerialization.jsonObject(with: change.pythonRequest(.web)) as? [String:Any])
        XCTAssertEqual(payload["previewRevision"] as? String, "approved")
        XCTAssertEqual(payload["wpPassword"] as? String, vm.wpPassword)
        XCTAssertEqual(payload["basicPassword"] as? String, vm.basicPassword)
        vm.catalog.value = SiteCatalog(targets: [pool], versions: ["8.4"], certificates: [], ports: [],
                                       http2: true, http3: false, wordpress: true, node: false)
        vm.pool = pool.id
        let existing = try vm.request(previewOnly: true)
        XCTAssertEqual(existing.target, pool)
        XCTAssertNil(existing.options?.poolVersion)
        XCTAssertNil(existing.options?.systemUser)
        vm.clearSecrets()
        XCTAssertTrue(vm.password.isEmpty && vm.basicPassword.isEmpty && vm.wpPassword.isEmpty)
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
        wizard.kind = .php
        wizard.catalog.value = SiteCatalog(targets: [pool], versions: ["8.4"], certificates: [], ports: [],
                                           http2: true, http3: false, wordpress: false, node: false)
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
        let data = try change.pythonRequest(.web)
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
        for root in ["/home/dev/www", "/home/dev/www/shop/public", "/srv/demo/public"] {
            wizard.root = root + "/"
            let input = try wizard.create().pythonRequest(.web)
            let request = try XCTUnwrap(try JSONSerialization.jsonObject(with: input) as? [String:Any])
            XCTAssertEqual(request["root"] as? String, root)
        }
        for bad in ["/var", "/srv", "/srv/../etc", "/srv/a;test", "/srv/.hidden", "/etc/nginx",
                    "/home", "/home/dev", "/home/dev/.ssh", "/home/dev/www2", "/home/dev/www/../private",
                    "/home/dev/www/.git", "/home/dev/www//site", "/home/dev/www/bad name", "/home/../www"] {
            wizard.root = bad
            XCTAssertThrowsError(try wizard.create(), bad)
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
        let data = try change.pythonRequest(.web)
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
        XCTAssertTrue(try String(decoding: reset.pythonRequest(.opcache), as: UTF8.self).contains("reset"))
        XCTAssertFalse(reset.command.contains(pool.endpoint))
        XCTAssertTrue(reset.detail.contains(pool.endpoint))
    }
}
