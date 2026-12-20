import XCTest
@testable import VaultMonitor

final class WebServersTests: XCTestCase {
    @MainActor func testNginxSearchMatchesInsideNamesAndLinks() {
        let vm = NginxViewModel()
        let site = "dev/sportly.dev.example.org.conf"
        vm.inventory.value = NginxInventory("f\(site)\0fprod/blog.conf\0llegacy/web-front\0\(NginxSite.folder)\(site)\0")
        for term in ["dev/sp", "sportly", "PORTL", " ly.deV \n", ".example", "dev sport", "eb-FR", "sites-enabled/legacy",
                     "/etc/nginx/sites-available/dev/sp", "sport web"] {
            vm.query = term
            XCTAssertEqual(vm.filtered.map(\.id), [site], term)
        }
        vm.query = "prod sport"
        XCTAssertTrue(vm.filtered.isEmpty)
        vm.query = "   "
        XCTAssertEqual(vm.filtered.count, 2)
    }

    @MainActor func testSiteDeletionBindsConfirmationToTheActualLinkAndRevision() throws {
        let preview = SiteDeletionPreview(revision: "r1", domains: ["shop.example.org"])
        for state: NginxSite.State in [.disabled, .enabled("legacy/shop.conf")] {
            let site = NginxSite(id: "dev/shop.conf", state: state)
            let read = try site.deletionRequest()
            XCTAssertEqual(read.action, "prepareDelete")
            XCTAssertNil(read.revision)
            let change = try site.deletion(preview)
            XCTAssertTrue(change.destructive)
            XCTAssertTrue(change.title.contains(site.id))
            XCTAssertTrue(change.detail.contains(site.path))
            XCTAssertTrue(change.detail.contains("shop.example.org"))
            XCTAssertEqual(change.detail.contains(site.linkPath), site.enabled)
            let input = try XCTUnwrap(change.input)
            let args = try XCTUnwrap(try JSONSerialization.jsonObject(with: input) as? [String:Any])
            XCTAssertEqual(args["action"] as? String, "delete")
            XCTAssertEqual(args["revision"] as? String, preview.revision)
            XCTAssertEqual(args["path"] as? String, site.path)
            XCTAssertEqual(args["enabled"] as? Bool, site.enabled)
            XCTAssertEqual(args["link"] as? String, site.enabled ? site.linkPath : nil)
        }
    }

    func testNestedSitesAndCustomLinks() throws {
        let inventory = NginxInventory(
            "ddev\0ddev/shop\0dprod\0dempty\0fdev/shop/api.conf\0fprod/api.conf\0fdefault\0" +
            "lprod-api.conf\0/etc/nginx/sites-available/prod/api.conf\0" +
            "llegacy/service.conf\0/etc/nginx/sites-available/dev/shop/api.conf\0"
        )
        XCTAssertEqual(inventory.folders, ["dev", "dev/shop", "empty", "prod"])
        XCTAssertEqual(inventory.sites.map(\.id), ["default", "dev/shop/api.conf", "prod/api.conf"])
        let nested = try XCTUnwrap(inventory.sites.first { $0.id == "dev/shop/api.conf" })
        XCTAssertEqual(nested.path, "/etc/nginx/sites-available/dev/shop/api.conf")
        XCTAssertTrue(nested.enabled)
        XCTAssertEqual(nested.linkPath, "/etc/nginx/sites-enabled/legacy/service.conf")
        let disable = try nested.change()
        XCTAssertTrue(disable.destructive)
        XCTAssertTrue(disable.command.contains(nested.linkPath))
        XCTAssertTrue(disable.detail.contains(nested.linkPath))
        XCTAssertTrue(disable.detail.contains(nested.path))
        XCTAssertFalse(disable.command.contains("dev-shop-api.conf"))
        let root = try XCTUnwrap(inventory.sites.first)
        XCTAssertEqual(root.linkPath, "/etc/nginx/sites-enabled/default")
        XCTAssertFalse(root.enabled)
        XCTAssertEqual(inventory.sites.last?.link, "prod-api.conf")
        XCTAssertEqual(inventory.sites.last?.enabled, true)
    }

    @MainActor func testFolderPrefixSearchAndCreation() throws {
        let vm = NginxViewModel()
        vm.inventory.value = NginxInventory("ddev/shop\0fdev/shop/api.conf\0fprod/shop/api.conf\0")
        XCTAssertEqual(vm.filtered.map(\.link), ["dev-shop-api.conf", "prod-shop-api.conf"])
        vm.query = "dev-shop"
        let nested = try XCTUnwrap(vm.filtered.first)
        XCTAssertEqual(vm.filtered.count, 1)
        XCTAssertFalse(nested.enabled)
        let enable = try nested.change()
        XCTAssertFalse(enable.destructive)
        XCTAssertTrue(enable.command.contains("/etc/nginx/sites-enabled/dev-shop-api.conf"))
        XCTAssertTrue(enable.command.contains("/etc/nginx/sites-available/dev/shop/api.conf"))
        XCTAssertTrue(enable.command.contains("ln -sT"))
        XCTAssertTrue(enable.command.contains("nginx -t"))
        vm.folder = "dev/shop"
        vm.domain = "api.example.org"
        XCTAssertEqual(vm.draft.path, "/etc/nginx/sites-available/dev/shop/api.example.org")
        XCTAssertEqual(vm.draft.link, "dev-shop-api.example.org")
        let text = String(decoding: try NginxSite.template(vm.domain), as: UTF8.self)
        XCTAssertTrue(text.contains("server_name api.example.org;"))
        XCTAssertFalse(text.contains(vm.folder))
    }

    func testDuplicatesOccupiedNamesAndUnsafePaths() throws {
        for item in ["xdev-api.conf\0", "ldev-api.conf\0\0", "ldev-api.conf\0/etc/other\0",
                     "lold\0/etc/nginx/sites-available/dev/api.conf\0lnew\0/etc/nginx/sites-available/dev/api.conf\0",
                     "l../other\0/etc/nginx/sites-available/dev/api.conf\0"] {
            let site = try XCTUnwrap(NginxInventory("fdev/api.conf\0" + item).sites.first)
            XCTAssertNotNil(site.issue)
            XCTAssertThrowsError(try site.change())
            XCTAssertThrowsError(try site.deletionRequest())
        }
        let sharedName = NginxInventory("fdev-api.conf\0fdev/api.conf\0ldev-api.conf\0/etc/nginx/sites-available/dev-api.conf\0")
        XCTAssertEqual(sharedName.sites.first?.enabled, true)
        XCTAssertNotNil(sharedName.sites.last?.issue)
        for id in ["", "/tmp/file", "dev/", "dev//file", "./a", "../a", "dev/../a", "bad;name/conf", "a/b\nfother", "a/$x", "a/.hidden"] {
            XCTAssertFalse(NginxSite.validPath(id), id)
            XCTAssertTrue(NginxInventory("f" + id + "\0").sites.isEmpty)
            XCTAssertThrowsError(try NginxSite(id: id, state: .disabled).change())
            XCTAssertThrowsError(try NginxSite(id: "valid", state: .enabled(id)).change())
            XCTAssertThrowsError(try NginxSite(id: id, state: .disabled).deletionRequest())
            XCTAssertThrowsError(try NginxSite(id: "valid", state: .enabled(id)).deletionRequest())
        }
        let long = String(repeating: "a", count: 128) + "/" + String(repeating: "b", count: 128)
        let site = try XCTUnwrap(NginxInventory("f" + long + "\0").sites.first)
        XCTAssertThrowsError(try site.change())
        XCTAssertThrowsError(try SiteName.validate("sub/cert"))
    }

    func testPHPActionsAndVersionIsolation() throws {
        let all = PHPInstallation.parse("version 8.3 1 1 0 0 0\nversion 8.4 1 0 1 1 1\npool www.conf\nmodule intl 0\nmodule bad;cmd 1")
        let php = try XCTUnwrap(all.first)
        XCTAssertEqual(php.id, "8.4")
        XCTAssertTrue(php.automatic)
        XCTAssertEqual(php.pools, ["www.conf"])
        XCTAssertEqual(php.modules.count, 1)
        let command = try php.toggle(XCTUnwrap(php.modules.first)).command
        XCTAssertTrue(command.contains("phpenmod -v 8.4 -s fpm intl"))
        XCTAssertTrue(command.contains("phpdismod -v 8.4 -s fpm intl"))
        XCTAssertTrue(try php.change(.restart).command.contains("php-fpm8.4 -t &&"))
        XCTAssertTrue(try php.change(.useCLI).command.hasSuffix("/usr/bin/php8.4"))
        XCTAssertThrowsError(try all[1].change(.start))
        XCTAssertThrowsError(try php.toggle(.init(id: "x\nfoo", enabled: true)))
    }

    func testNginxAndCertbotValidation() throws {
        for domain in ["-server.org", "example..org", "foo/.org", "bad;name.org", "invalid", "a.org\nx"] {
            XCTAssertThrowsError(try NginxSite.template(domain))
            XCTAssertThrowsError(try Certificate.issue(domain, email: "ops@example.org", accepted: true))
        }
        let inventory = NginxInventory("fexample.org\0fother\0lexample.org\0/etc/nginx/sites-available/example.org\0xother\0")
        let site = try XCTUnwrap(inventory.sites.first)
        XCTAssertTrue(site.enabled)
        let script = try site.change().command
        XCTAssertTrue(script.contains("nginx -t"))
        XCTAssertTrue(script.contains("readlink -f"))
        XCTAssertFalse(script.contains("reload"))
        let conflict = try XCTUnwrap(inventory.sites.last)
        XCTAssertNotNil(conflict.issue)
        XCTAssertThrowsError(try conflict.change())
        XCTAssertThrowsError(try Certificate.issue("example.org", email: "ops@example.org", accepted: false))
        let issue = try Certificate.issue("example.org, www.example.org", email: "ops@example.org", accepted: true)
        XCTAssertTrue(issue.command.contains("-d example.org -d www.example.org"))
        let cert = try XCTUnwrap(Certificate.parse("  Certificate Name: example.org-0001\n    Expiry Date: 2027-01-03 14:32:45+00:00 (VALID: 14 days)\n").first)
        XCTAssertNotNil(cert.expires)
        XCTAssertTrue(try cert.renew(test: true).command.hasSuffix("--dry-run"))
        XCTAssertFalse(try cert.renew(test: false).command.contains("--force-renewal"))
    }
}
