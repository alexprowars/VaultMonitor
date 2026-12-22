import XCTest
@testable import VaultMonitor

final class ServiceTests: XCTestCase {
    @MainActor func testSupervisorActionsAreBoundToOneProcessAndPID() throws {
        let row = SupervisorProcess(id: "mail:worker_00", state: "RUNNING", detail: "0:10:02", pid: 1234)
        XCTAssertFalse(row.supports(.start))
        XCTAssertTrue(row.supports(.stop))
        let restart = try row.change(.restart)
        XCTAssertTrue(restart.destructive)
        XCTAssertFalse(restart.command.contains(row.id))
        let payload = try XCTUnwrap(try JSONSerialization.jsonObject(with: restart.pythonRequest(.supervisor)) as? [String:Any])
        XCTAssertEqual(payload["action"] as? String, "restart")
        XCTAssertEqual(payload["id"] as? String, row.id)
        XCTAssertEqual(payload["pid"] as? Int, row.pid)
        XCTAssertEqual(payload["state"] as? String, row.state)
        for id in ["all", "jobs:*", "--help", "server;ls", "abc:def:ghi", "two processes"] {
            let invalid = SupervisorProcess(id: id, state: "STOPPED", detail: "", pid: nil)
            XCTAssertThrowsError(try invalid.change(.start))
        }
        let failed = SupervisorProcess(id: "mail:retry", state: "FATAL", detail: "Exited too quickly", pid: nil)
        XCTAssertTrue(failed.supports(.start))
        XCTAssertFalse(failed.supports(.restart))
    }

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
