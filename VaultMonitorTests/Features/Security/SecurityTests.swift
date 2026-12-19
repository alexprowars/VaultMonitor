import XCTest
@testable import VaultMonitor

final class SecurityTests: XCTestCase {
    func testBanParsingAndRestrictions() throws {
        let jails = try Fail2Ban.jails("Status\n  |- Number of jail: 2\n  \u{60}- Jail list:\tsshd, nginx-http-auth")
        XCTAssertEqual(jails, ["sshd","nginx-http-auth"])
        let jail = try Fail2Ban("Currently failed: 1\nTotal banned: 2\nBanned IP list:\t192.0.2.1 2001:db8::1")
        XCTAssertEqual(jail.blocked.count, 2)
        XCTAssertThrowsError(try jail.unban("192.0.2.3", jail: "sshd"))
        XCTAssertThrowsError(try jail.unban("192.0.2.1", jail: "-x"))
        XCTAssertEqual(try jail.unban("2001:db8::1", jail: "sshd").command, "fail2ban-client set sshd unbanip 2001:db8::1")
        XCTAssertThrowsError(try Fail2Ban.status("bad\nname"))
    }
}
