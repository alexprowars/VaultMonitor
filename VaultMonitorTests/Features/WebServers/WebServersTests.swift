import XCTest
@testable import VaultMonitor

final class WebServersTests: XCTestCase {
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
        let site = try XCTUnwrap(NginxSite.parse("example.org\ton\nother\tconflict\n").first)
        let script = try site.change().command
        XCTAssertTrue(script.contains("nginx -t"))
        XCTAssertTrue(script.contains("readlink -f"))
        XCTAssertFalse(script.contains("reload"))
        XCTAssertThrowsError(try NginxSite(id: "other", enabled: false, conflict: true).change())
        XCTAssertThrowsError(try Certificate.issue("example.org", email: "ops@example.org", accepted: false))
        let issue = try Certificate.issue("example.org, www.example.org", email: "ops@example.org", accepted: true)
        XCTAssertTrue(issue.command.contains("-d example.org -d www.example.org"))
        let cert = try XCTUnwrap(Certificate.parse("  Certificate Name: example.org-0001\n    Expiry Date: 2027-01-03 14:32:45+00:00 (VALID: 14 days)\n").first)
        XCTAssertNotNil(cert.expires)
        XCTAssertTrue(try cert.renew(test: true).command.hasSuffix("--dry-run"))
        XCTAssertFalse(try cert.renew(test: false).command.contains("--force-renewal"))
    }
}
