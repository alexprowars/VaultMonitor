import XCTest
@testable import VaultMonitor

final class ServiceTests: XCTestCase {
    @MainActor func testInspectorUpdatesTheSameUnitAndRechecksPendingActions() throws {
        let services = ServicesViewModel()
        let inspector = InspectorViewModel()
        let running = ServiceRow(id: "db.service", activeState: "active", substate: "running",
                                 changedAt: 60, canStart: true, canStop: true, boot: "enabled")
        let failed = ServiceRow(id: running.id, activeState: "failed", substate: "failed",
                                changedAt: 120, canStart: true, canStop: true, boot: "disabled")
        services.records.value = [running]
        let restart = try inspector.serviceChange(.restart, for: running, in: services)
        let boot = try services.bootChange(for: running)
        XCTAssertTrue(restart.destructive)
        XCTAssertTrue(restart.isAvailable())
        XCTAssertTrue(boot.isAvailable())
        XCTAssertEqual(running.elapsed(at: 59), "—")
        XCTAssertEqual(running.elapsed(at: 120), Format.elapsed(60))
        services.updateFromInspector(failed)
        XCTAssertEqual(services.visible.first?.displayStatus, .serviceFailure)
        XCTAssertEqual(services.visible.first?.bootTitle, tr("Disabled"))
        XCTAssertFalse(restart.isAvailable())
        XCTAssertFalse(boot.isAvailable())
        let start = try inspector.serviceChange(.start, for: failed, in: services)
        XCTAssertTrue(start.isAvailable())
        inspector.unit.error = "offline"
        XCTAssertFalse(start.isAvailable())
        inspector.unit.error = nil
        services.records.value = []
        services.updateFromInspector(running)
        XCTAssertTrue(services.visible.isEmpty)
        XCTAssertFalse(start.isAvailable())
    }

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
