import XCTest
@testable import VaultMonitor

final class FirewallTests: XCTestCase {
    func testUFWValidatesEndpointsAndProtectsSSH() throws {
        let firewall = try UFW("""
        192.0.2.1 53412 192.0.2.2 2202
        Status: active

        [ 1] 2202/tcp                 ALLOW IN    Anywhere
        [ 2] 443/tcp (v6)             ALLOW IN    Anywhere (v6) # user's site
        [10] Anywhere                 DENY IN     192.0.2.1
        """)
        XCTAssertEqual(firewall.rules.count, 3)
        XCTAssertEqual(firewall.rules.last?.id, 10)
        XCTAssertThrowsError(try firewall.remove(XCTUnwrap(firewall.rules.first)))
        let row = try XCTUnwrap(firewall.rules.first { $0.id == 2 })
        let changed = UFW.Rule(id: row.id, destination: row.destination, action: row.action, source: "different")
        XCTAssertThrowsError(try firewall.remove(changed))
        let change = try firewall.remove(row)
        XCTAssertTrue(change.command.contains("VAULTMONITOR_UFW"))
        XCTAssertTrue(change.command.contains("user'\\''s site"))
        XCTAssertTrue(change.command.hasSuffix("--force delete 2"))
        XCTAssertThrowsError(try firewall.add(port: "2202", proto: "tcp", action: "deny", source: ""))
        for ip in ["127.0.0.1;echo", "0.0.0.0/33", "::1/129", "host", "1.1.1.1/-1", "2001:db8::%en0", "127.0.0.1/"] {
            XCTAssertThrowsError(try firewall.add(port: "80", proto: "tcp", action: "allow", source: ip), ip)
        }
        let add = try firewall.add(port: "443", proto: "tcp", action: "allow", source: "2001:db8::/32")
        XCTAssertTrue(add.command.hasSuffix("allow in proto tcp from 2001:db8::/32 to any port 443"))
        XCTAssertThrowsError(try UFW("Status: active"))
        let off = try UFW("192.0.2.1 53412 192.0.2.2 22\nStatus: inactive\nufw allow 22")
        XCTAssertFalse(off.active)
        XCTAssertEqual(off.pending, "ufw allow 22")
    }
}
