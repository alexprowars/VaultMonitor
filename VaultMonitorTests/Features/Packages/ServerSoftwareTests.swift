import XCTest
@testable import VaultMonitor

@MainActor
final class ServerSoftwareTests: XCTestCase {
    private func inventory(_ fields: String = "") throws -> ServerSoftware {
        try ServerSoftware("ID=ubuntu\nVERSION_ID=\"24.04\"\n\(fields)\nVM_SOFTWARE_END")
    }

    func testDistributionPlansAndComposeProviders() throws {
        let ubuntu = try inventory()
        XCTAssertEqual(ubuntu.system, "Ubuntu 24.04")
        XCTAssertEqual(ubuntu.plan(for: .compose)?.packages, ["docker-compose-v2"])
        XCTAssertEqual(ubuntu.plan(for: .mysql)?.packages, ["mysql-server"])
        let debian = try ServerSoftware("ID=debian\nVERSION_ID=\"13\"\nVM_SOFTWARE_END")
        XCTAssertEqual(debian.system, "Debian 13")
        XCTAssertEqual(debian.plan(for: .compose)?.packages, ["docker-compose"])
        XCTAssertEqual(debian.plan(for: .mysql)?.packages, ["mariadb-server"])
        XCTAssertEqual(try inventory("pkg=docker-ce").plan(for: .compose)?.packages, ["docker-compose-plugin"])
        XCTAssertNil(try inventory("tool=compose").plan(for: .compose))
        XCTAssertNil(try inventory("pkg=postgresql-17").plan(for: .postgres))
        XCTAssertNil(try inventory("pkg=mariadb-server").plan(for: .mysql))
        XCTAssertNil(try inventory("pkg=php8.3-fpm").plan(for: .php))
    }

    func testNoInstallOfferOnFailureOrStoppedService() throws {
        XCTAssertThrowsError(try ServerSoftware("ID=ubuntu\npkg=nginx"))
        XCTAssertThrowsError(try ServerSoftware("ID=fedora\nVM_SOFTWARE_END"))
        XCTAssertThrowsError(try ServerSoftware("VM_SOFTWARE_END"))
        XCTAssertNil(try inventory("pkg=fail2ban").plan(for: .fail2ban))
        XCTAssertNil(try inventory("tool=fail2ban-client").plan(for: .fail2ban))
        let sections = SessionModels()
        sections.software.value = try inventory()
        XCTAssertEqual(sections.inventory?.plan(for: .fail2ban)?.packages, ["fail2ban"])
        sections.software.error = "Timed out"
        XCTAssertNil(sections.inventory)
        XCTAssertFalse(sections.checkingSoftware)
    }

    func testSeparatelyInstalledDependencies() throws {
        let server = try inventory("tool=certbot\ntool=certbot-snap\npkg=samba\npkg=samba-common-bin\ntool=getfacl\ntool=psql")
        XCTAssertNil(server.plan(for: .certbot))
        XCTAssertNil(server.plan(for: .nginxPlugin))
        XCTAssertEqual(try inventory("pkg=certbot").plan(for: .nginxPlugin)?.packages, ["python3-certbot-nginx"])
        XCTAssertEqual(server.plan(for: .sambaTools)?.packages, ["samba-vfs-modules"])
        XCTAssertTrue(server.hasClient(for: .postgres))
        XCTAssertFalse(server.hasClient(for: .redis))
        XCTAssertTrue(server.missing(.postgres))
        XCTAssertNil(try inventory("tool=ip\ntool=ss").plan(for: .network))
        XCTAssertEqual(server.plan(for: .composer)?.packages, ["composer"])
        XCTAssertEqual(server.plan(for: .supervisor)?.packages, ["supervisor"])
        XCTAssertNil(try inventory("tool=composer").plan(for: .composer))
        XCTAssertNil(try inventory("pkg=supervisor").plan(for: .supervisor))
        XCTAssertNotNil(try inventory("tool=ip").plan(for: .network))
    }

    func testInstallationJobsAreInteractiveAndRejectInvalidNames() throws {
        let server = try inventory()
        for component: ServerComponent in [.fail2ban, .ufw, .docker, .compose, .samba, .mysql, .postgres, .redis,
                                           .nginx, .php, .composer, .supervisor, .certbot, .fastCGI, .python, .cron, .smart, .dmi, .network, .iperf] {
            let plan = try XCTUnwrap(server.plan(for: component))
            let job = try plan.job()
            XCTAssertTrue(job.command.contains("apt-get update && exec apt-get install --no-remove -- " + plan.packages.joined(separator: " ")))
            XCTAssertTrue(job.command.contains("sudo apt-get update && exec sudo apt-get install"))
            XCTAssertFalse(job.command.contains(" -y"))
        }
        for invalid in [[], ["nginx", "oops;id"], ["-y"], ["nginx-"], ["../package"]] {
            XCTAssertThrowsError(try Debian.PackageAction.installComponents(invalid).command())
        }
    }

    func testConfirmCertificateIdentityWithoutInterpolatingTheNameInShell() throws {
        let listing = """
          Certificate Name: test.example.org-0001
            Serial Number: 123abc
            Domains: test.example.org www.test.example.org
            Certificate Path: /etc/letsencrypt/live/test.example.org-0001/fullchain.pem
            Private Key Path: /etc/letsencrypt/live/test.example.org-0001/privkey.pem
        """
        let cert = try XCTUnwrap(Certificate.parse(listing).first)
        let change = try cert.delete()
        XCTAssertTrue(change.destructive)
        XCTAssertTrue(change.title.contains(cert.id))
        XCTAssertFalse(change.command.contains(cert.id))
        let data = try JSONDecoder().decode([String:String].self, from: change.pythonRequest(.certificate))
        XCTAssertEqual(data["serial"], "123abc")
        XCTAssertEqual(data["name"], cert.id)
        XCTAssertEqual(data["key"], cert.key)
        let modern = listing.replacingOccurrences(of: "Domains:", with: "Identifiers:")
        XCTAssertEqual(Certificate.parse(modern).first?.domains, cert.domains)
        let incomplete = try XCTUnwrap(Certificate.parse(listing.replacingOccurrences(of: "Serial Number: 123abc", with: "")).first)
        XCTAssertThrowsError(try incomplete.delete())
        let unsafe = try XCTUnwrap(Certificate.parse("Certificate Name: bad;id").first)
        XCTAssertThrowsError(try unsafe.delete())
    }
}
