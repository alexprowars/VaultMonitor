import XCTest
@testable import VaultMonitor

final class ExecutionTests: XCTestCase {
    func testCommandsRejectUnexpectedArguments() throws {
        for name in ["-y", "--force-yes", "nginx;uname", "curl\nwhoami", "x y", "abc*", "foo-", "$(id)"] {
            XCTAssertThrowsError(try Debian.PackageAction.install(name).command())
        }
        let upgrade = try Debian.PackageAction.upgrade("libc6:amd64").command()
        XCTAssertTrue(upgrade.contains("--only-upgrade -- libc6:amd64"))
        XCTAssertFalse(upgrade.contains("-y"))
        XCTAssertThrowsError(try Debian.ContainerAction.stop.command(id: "123;ls"))
        XCTAssertThrowsError(try Debian.terminate(-1))
        XCTAssertThrowsError(try Debian.terminate(1))
        XCTAssertEqual(try Debian.terminate(202), "kill -TERM 202")
    }

    func testDrainIndependentStreams() async throws {
        let command = try Command("/bin/sh", ["-c", "printf ok; /usr/bin/yes err | /usr/bin/head -c 70000 >&2; exit 42"])
        let result = try await command.result()
        XCTAssertEqual(result.output, "ok")
        XCTAssertTrue(result.error.hasPrefix("err"))
        XCTAssertEqual(result.code, 42)
        XCTAssertThrowsError(try result.checked())
    }

    func testTimeoutAndCancellation() async throws {
        let command = try Command("/bin/sleep", ["10"])
        do {
            _ = try await command.result(timeout: 0.08)
            XCTFail("Missing timeout")
        } catch { XCTAssertTrue(error is Failure) }
        let other = try Command("/bin/sleep", ["10"])
        let job = Task { try await other.result() }
        job.cancel()
        do {
            _ = try await job.value
            XCTFail("Missing cancellation")
        } catch { XCTAssertTrue(error is CancellationError) }
    }
}
