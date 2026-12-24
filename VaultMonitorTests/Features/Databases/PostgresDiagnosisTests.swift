import SwiftUI
import XCTest
@testable import VaultMonitor

@MainActor
final class PostgresDiagnosisTests: XCTestCase {
    private let missing = """
    psql: error: connection to server on socket "/var/run/postgresql/.s.PGSQL.5432" failed: No such file or directory
        Is the server running locally and accepting connections on that socket?
    """
    private let stopped = "17 main 5432 down,auto postgres /data/17 /logs/17\n"
    private let inactive = """
    Id=postgresql@17-main.service
    LoadState=loaded
    ActiveState=inactive
    SubState=dead
    CanStart=yes
    """

    private func check(_ clusters: String, _ service: String, message: String? = nil) async -> DatabaseDiagnosis {
        await DatabaseDiagnosis.postgres(message ?? missing) { command in
            if command.hasPrefix("LC_ALL=C pg_lsclusters ") { return clusters }
            XCTAssertTrue(command.contains("systemctl show "))
            XCTAssertFalse(command.contains(" start "))
            return service
        }
    }

    func testMatchTheSpecificClusterAndInvalidateOldActions() async throws {
        let result = await check("16 archive 5433 online,auto postgres /data/16\n" + stopped, inactive)
        let target = try XCTUnwrap(result.target)
        XCTAssertEqual(result.status.kind, .inactive)
        XCTAssertEqual(target.unit, "postgresql@17-main.service")
        let start = try target.start()
        XCTAssertTrue(start.command.hasSuffix("systemctl --no-ask-password start -- postgresql@17-main.service"))
        XCTAssertFalse(start.command.contains("restart"))
        XCTAssertFalse(start.command.contains("postgresql.service"))
        let vm = SQLViewModel(postgres: true)
        let revision = UUID()
        vm.rows.error = missing
        let published = expectation(description: "The loading panel observes the first diagnostic result")
        let previous = withObservationTracking {
            vm.databaseStatus(for: revision)
        } onChange: {
            published.fulfill()
        }
        XCTAssertNil(previous)
        await vm.diagnosis.poll(revision: revision) { result }
        await fulfillment(of: [published], timeout: 1)
        XCTAssertEqual(vm.databaseStatus(for: revision), result)
        let change = try vm.startDatabase(target, revision: revision)
        XCTAssertTrue(change.isAvailable())
        XCTAssertFalse(try vm.startDatabase(target, revision: UUID()).isAvailable())
        vm.section = 1
        XCTAssertFalse(change.isAvailable())
        let custom = await check("17 main 5544 down,manual", inactive,
                                 message: missing.replacingOccurrences(of: "/var/run", with: "/run")
                                     .replacingOccurrences(of: "5432", with: "5544"))
        XCTAssertTrue(custom.detail.contains("5544"))
    }

    func testSystemdStateAndStartupPolicy() async {
        for state in ["active", "activating", "deactivating", "reloading", "unknown"] {
            let result = await check(stopped, inactive.replacingOccurrences(of: "inactive", with: state))
            XCTAssertNil(result.target)
            if state == "activating" { XCTAssertEqual(result.status.kind, .pending) }
        }
        let failed = await check(stopped, inactive.replacingOccurrences(of: "inactive", with: "failed"))
        XCTAssertEqual(failed.status.kind, .failure)
        XCTAssertNotNil(failed.target)
        for info in ["", inactive.replacingOccurrences(of: "loaded", with: "masked"),
                     inactive.replacingOccurrences(of: "yes", with: "no"),
                     inactive.replacingOccurrences(of: "17-main", with: "16-archive")] {
            let result = await check(stopped, info)
            XCTAssertNil(result.target)
        }
        for lines in ["", "bad data", "17 main 5432 down,disabled", "17 main 5432 down,auto,binaries_missing",
                      "17 main 5432 online,auto", "17 main 5433 down,auto", "17 db;exit 5432 down,auto",
                      stopped + "16 archive 5432 down,auto"] {
            let result = await check(lines, inactive)
            XCTAssertNil(result.target, lines)
        }
        let unknown = await DatabaseDiagnosis.postgres(missing) { _ in throw Failure("unavailable") }
        XCTAssertNil(unknown.target)
    }

    func testDoNotProbeLocalServicesForLoginOrRemoteErrors() async {
        for state in ["starting up", "shutting down"] {
            let result = await DatabaseDiagnosis.postgres("FATAL: the database system is \(state)") { _ in
                XCTFail("Already transitioning")
                return ""
            }
            XCTAssertEqual(result.status.kind, .pending)
            XCTAssertNil(result.target)
        }
        for message in ["FATAL:  role \"root\" does not exist", "FATAL:  Peer authentication failed for user \"ops\"",
                        "fe_sendauth: no password supplied", "ERROR: permission denied for table demo",
                        "psql: error: connection to server at \"db.example.org\", port 5432 failed: Connection refused",
                        missing.replacingOccurrences(of: "/var/run/postgresql", with: "/tmp"),
                        missing + "\n" + missing, "sh: 1: psql: not found"] {
            let result = await DatabaseDiagnosis.postgres(message) { _ in
                XCTFail("Unrelated local cluster probe")
                return ""
            }
            XCTAssertNil(result.target)
            if message.hasPrefix("FATAL:") { XCTAssertEqual(result.status.kind, .denied) }
        }
    }

    func testStartRechecksThePortAndPolicy() async throws {
        for service in [inactive, "VM_PG_CTLCLUSTER\n"] {
            let result = await check(stopped, service)
            let target = try XCTUnwrap(result.target)
            let start = try target.start()
            let script = """
            pg_lsclusters() { printf '%s\\n' "$CLUSTERS"; }
            systemctl() { printf '%s' "$*"; }
            pg_ctlcluster() { printf '%s' "$*"; }
            \(start.command)
            """
            for listing in [stopped, "17 main 5432 up,auto", "17 main 5432 down,disabled", "17 main 5433 down,auto",
                            "17 archive 5432 down,auto", stopped + "16 archive 5432 down,auto"] {
                let response = try await Command("/bin/sh", ["-c", script], environment: ["CLUSTERS": listing]).result()
                if listing == stopped {
                    XCTAssertEqual(try response.checked(), service == inactive ?
                                   "--no-ask-password start -- postgresql@17-main.service" : "17 main start")
                } else {
                    XCTAssertNotEqual(response.code, 0)
                    XCTAssertEqual(response.error, "VM_POSTGRES_CHANGED")
                    XCTAssertTrue(response.output.isEmpty)
                }
            }
        }
    }

    func testStatusPanelInBothLanguages() async throws {
        let previous = Localization.shared.selection.language
        defer { Localization.shared.select(previous) }
        for language in [AppLanguage.ru, .en] {
            Localization.shared.select(language)
            let diagnosis = await check(stopped, inactive)
            XCTAssertEqual(diagnosis.status.text, language == .ru ? "PostgreSQL остановлен" : "PostgreSQL is stopped")
            XCTAssertTrue(diagnosis.detail.contains("17/main"))
            XCTAssertTrue(diagnosis.detail.contains("5432"))
            for readOnly in [true, false] {
                let view = DatabaseStatusPanel(client: "psql", diagnosis: diagnosis, message: missing, readOnly: readOnly,
                                               refresh: {}, start: { _ in }).frame(width: 472)
                let host = NSHostingView(rootView: view)
                XCTAssertEqual(host.fittingSize.width, 472)
                XCTAssertLessThan(host.fittingSize.height, 340)
            }
        }
    }
}
