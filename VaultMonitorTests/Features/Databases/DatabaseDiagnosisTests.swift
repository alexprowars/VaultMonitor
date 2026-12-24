import SwiftUI
import XCTest
@testable import VaultMonitor

@MainActor
final class DatabaseDiagnosisTests: XCTestCase {
    private let mysql = "ERROR 2002 (HY000): Can't connect to local MySQL server through socket '/var/run/mysqld/mysqld.sock' (2)"
    private let maria = "ERROR 2002 (HY000): Can't connect to local server through socket '/run/mysqld/mysqld.sock' (2)"
    private let redis = "Could not connect to Redis at 127.0.0.1:6379: Connection refused"

    func testStoppedDatabaseTargetsAndStatusPanel() async throws {
        let previous = Localization.shared.selection.language
        defer { Localization.shared.select(previous) }
        for language in [AppLanguage.ru, .en] {
            Localization.shared.select(language)
            for (message, name, title) in [(mysql, "mysql", "MySQL"), (maria, "mariadb", "MariaDB"),
                                            (redis, "redis-server", "Redis")] {
                let inspect: @Sendable (String) async throws -> String = { command in
                    XCTAssertTrue(command.contains("systemctl show "))
                    XCTAssertFalse(command.contains(" start "))
                    return "systemd \(name).service loaded inactive yes\n"
                }
                let result = message == redis ? await DatabaseDiagnosis.redis(message, inspect: inspect)
                                              : await DatabaseDiagnosis.mysql(message, inspect: inspect)
                XCTAssertEqual(result.status.kind, .inactive)
                XCTAssertEqual(result.status.text, title + (language == .ru ? " остановлен" : " is stopped"))
                let target = try XCTUnwrap(result.target)
                XCTAssertEqual(target.unit, name + ".service")
                let change = try target.start()
                XCTAssertTrue(change.command.hasSuffix("systemctl --no-ask-password start -- " + target.unit))
                XCTAssertFalse(change.command.contains("restart"))
                let panel = DatabaseStatusPanel(client: name == "redis-server" ? "redis-cli" : "mysql / mariadb",
                                                diagnosis: result, message: message, readOnly: false,
                                                refresh: {}, start: { _ in }).frame(width: 472)
                let host = NSHostingView(rootView: panel)
                XCTAssertEqual(host.fittingSize.width, 472)
                XCTAssertLessThan(host.fittingSize.height, 340)
            }
        }
    }

    func testNoLocalStartForAccessErrorsRemoteServersOrWrongSockets() async {
        @Sendable func unexpected(_ command: String) async throws -> String {
            XCTFail("No local probe expected")
            return ""
        }
        for message in ["ERROR 1045 (28000): Access denied", "ERROR 1698 (28000): Access denied",
                        "ERROR 1142 (42000): SELECT command denied", "ERROR 1040 (HY000): Too many connections",
                        "ERROR 2003 (HY000): Can't connect to MySQL server on 'db.example.org:3306' (111)",
                        "ERROR 2002 (HY000): Can't connect to server on '10.0.0.10' (115)",
                        mysql.replacingOccurrences(of: "(2)", with: "(13)"),
                        maria.replacingOccurrences(of: "/run/mysqld", with: "/home/app"),
                        "sh: mariadb: not found", "SSH connection closed"] {
            let result = await DatabaseDiagnosis.mysql(message, inspect: unexpected)
            XCTAssertNil(result.target, message)
            if message.contains("denied") { XCTAssertEqual(result.status.kind, .denied) }
        }
        for message in ["NOAUTH Authentication required.", "WRONGPASS invalid password", "NOPERM denied",
                        "LOADING Redis is loading the dataset in memory", "sh: redis-cli: not found",
                        redis.replacingOccurrences(of: "6379", with: "6380"),
                        redis.replacingOccurrences(of: "127.0.0.1", with: "db.example.org")] {
            let result = await DatabaseDiagnosis.redis(message, inspect: unexpected)
            XCTAssertNil(result.target, message)
            if message.contains("LOADING") { XCTAssertEqual(result.status.kind, .pending) }
        }
    }

    func testOnlyUnambiguousStartableServicesAreOffered() async throws {
        let down = "systemd mysql.service loaded inactive yes"
        for line in ["", "systemd mysql.service loaded active yes", "systemd mysql.service loaded activating yes",
                     "systemd mysql.service loaded inactive no", "systemd mysql.service masked inactive yes",
                     "systemd unexpected.service loaded inactive yes", "systemd redis.service loaded inactive yes",
                     "systemd mysql.service;echo loaded inactive yes", down + "\nsystemd mariadb.service loaded inactive yes"] {
            let result = await DatabaseDiagnosis.mysql(mysql) { _ in line }
            XCTAssertNil(result.target, line)
            if line.contains("activating") { XCTAssertEqual(result.status.kind, .pending) }
        }
        let unavailable = await DatabaseDiagnosis.redis(redis) { _ in throw Failure("No access") }
        XCTAssertNil(unavailable.target)
        let failed = await DatabaseDiagnosis.redis(redis) { _ in "systemd redis-server.service loaded failed yes" }
        XCTAssertEqual(failed.status.kind, .failure)
        XCTAssertEqual(failed.target?.unit, "redis-server.service")
        let initService = await DatabaseDiagnosis.mysql(maria) { _ in "init mariadb.service loaded inactive yes" }
        let start = try XCTUnwrap(initService.target).start()
        XCTAssertTrue(start.command.hasSuffix("/etc/init.d/mariadb start"))
    }

    func testDiscoveryDeduplicatesAliasesAndRechecksBeforeStarting() async throws {
        let stub = #"""
        systemctl() {
            if [ "$1" = "--no-ask-password" ]; then printf '%s' "$*"; return; fi
            for name in "$@"; do :; done
            if [ "$name" = "mysqld.service" ]; then echo LoadState=not-found; return; fi
            echo Id=mariadb.service
            echo LoadState=loaded
            echo ActiveState="$STATE"
            echo CanStart=yes
        }
        """#
        @Sendable func run(_ script: String, state: String) async throws -> CommandResult {
            let script = script.replacingOccurrences(of: "[ -d /run/systemd/system ]", with: "true")
            return try await Command("/bin/sh", ["-c", stub + "\n" + script], environment: ["STATE": state]).result()
        }
        let result = await DatabaseDiagnosis.mysql(maria) { try await run($0, state: "inactive").checked() }
        let change = try XCTUnwrap(result.target).start()
        let ok = try await run(change.command, state: "inactive")
        XCTAssertEqual(try ok.checked(), "--no-ask-password start -- mariadb.service")
        for state in ["active", "activating", "failed"] {
            let stale = try await run(change.command, state: state)
            XCTAssertEqual(stale.error, "VM_DATABASE_SERVICE_CHANGED")
            XCTAssertTrue(stale.output.isEmpty)
            XCTAssertNotEqual(stale.code, 0)
        }
    }

    func testRedisKeepsKeysWithRestrictedInfoAndInvalidatesAStaleStart() async throws {
        let vm = RedisViewModel()
        vm.page.value = try RedisPage(#"["0",["app"]]"#)
        vm.memory.error = "NOPERM denied"
        vm.checkConnectionAfterInfoError()
        XCTAssertEqual(vm.page.value?.keys.first?.name, "app")
        vm.memory.error = redis
        vm.checkConnectionAfterInfoError()
        XCTAssertNil(vm.page.value)
        let revision = UUID()
        vm.page.error = redis
        await vm.diagnosis.poll(revision: revision) {
            await DatabaseDiagnosis.redis(redis) { _ in "systemd redis-server.service loaded inactive yes" }
        }
        let target = try XCTUnwrap(vm.databaseStatus(for: revision)?.target)
        let start = try vm.startDatabase(target, revision: revision)
        XCTAssertTrue(start.isAvailable())
        vm.db = 1
        XCTAssertFalse(start.isAvailable())
    }
}
