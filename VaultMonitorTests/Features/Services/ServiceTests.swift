import XCTest
@testable import VaultMonitor

final class ServiceTests: XCTestCase {
    func testServiceParsingAndActions() throws {
        let response = """
        Id=redis.service
        ActiveState=inactive
        SubState=dead
        CanStart=yes
        CanStop=yes

        Id=nginx.service
        ActiveState=active
        SubState=running
        StateChangeTimestampMonotonic=27800000
        CanStart=yes
        CanStop=yes
        """
        let rows = ServiceRow.parse(response)
        XCTAssertEqual(rows.map(\.name), ["nginx", "redis"])
        XCTAssertEqual(rows[0].changedAt, 27.8)
        XCTAssertTrue(rows[0].supports(.restart))
        XCTAssertFalse(rows[0].supports(.start))
        XCTAssertTrue(rows[1].supports(.start))
        XCTAssertFalse(rows[1].supports(.stop))
        XCTAssertThrowsError(try Debian.ServiceAction.stop.command(for: "--all"))
        XCTAssertThrowsError(try Debian.ServiceAction.restart.command(for: "sshd;id.service"))
        XCTAssertThrowsError(try Debian.ServiceAction.start.command(for: "*.service"))
        XCTAssertEqual(try Debian.ServiceAction.start.command(for: "redis.service"),
                       "systemctl --no-ask-password start -- redis.service")
    }
}
