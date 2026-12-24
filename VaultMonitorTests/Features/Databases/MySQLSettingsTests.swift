import SwiftUI
import XCTest
@testable import VaultMonitor

@MainActor
final class MySQLSettingsTests: XCTestCase {
    private func draft(_ engine: MySQLSettings.Engine = .mysql, sql: String = "", explicit: Bool = true) throws -> MySQLSettingsDraft {
        let settings = MySQLSettings(kind: engine, version: "8.4", path: "/etc/mysql/\(engine.rawValue).conf.d/custom.cnf",
                                     revision: "v1", values: [
                                        "character_set_server": "utf8mb4", "collation_server": "utf8mb4_unicode_ci",
                                        "sql_mode": sql, "innodb_file_per_table": "ON", "innodb_buffer_pool_size": "8589934592",
                                        "tmp_table_size": "67108864", "max_connections": "151", "slow_query_log": "OFF",
                                        "long_query_time": "10.000000"
                                     ], collations: ["latin1": ["latin1_swedish_ci", "latin1_bin"],
                                                     "utf8mb4": ["utf8mb4_bin", "utf8mb4_unicode_ci"]],
                                     explicitMode: explicit)
        return try MySQLSettingsDraft(settings)
    }

    func testCreateDatabaseUsesServerDefaults() throws {
        let create = try Database.change(name: "app_db")
        XCTAssertEqual(create.input, Data("CREATE DATABASE \u{60}app_db\u{60};\n".utf8))
        XCTAssertFalse(create.detail.contains("utf8mb4"))
    }

    func testChangesAreScopedAndReadOnlyIsEnforced() throws {
        let vm = try draft()
        XCTAssertTrue(try vm.changes().isEmpty)
        XCTAssertThrowsError(try vm.save())
        XCTAssertEqual(vm.bufferGiB, "8")
        XCTAssertEqual(vm.tempMiB, "64")
        XCTAssertEqual(vm.mode, .empty)
        XCTAssertTrue(vm.perTable)
        vm.charset = "latin1"
        XCTAssertEqual(vm.collation, "latin1_swedish_ci")
        vm.collation = "latin1_bin"
        XCTAssertEqual(try vm.changes(), ["character_set_server": "latin1", "collation_server": "latin1_bin"])
        vm.charset = "utf8mb4"
        XCTAssertEqual(vm.collation, "utf8mb4_unicode_ci")
        vm.collation = "latin1_bin"
        XCTAssertThrowsError(try vm.save())
        vm.collation = "utf8mb4_unicode_ci"
        vm.mode = .inherit
        let change = try vm.save()
        let body = try change.pythonRequest(.config)
        XCTAssertTrue(RemoteTool.Script.config.permitsRead(try JSONEncoder().encode(ConfigRequest(action: "mysqlSettings"))))
        XCTAssertFalse(RemoteTool.Script.config.permitsRead(body))
        let request = try XCTUnwrap(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(request["action"] as? String, "mysqlSave")
        XCTAssertEqual(request["revision"] as? String, "v1")
        let changes = try XCTUnwrap(request["changes"] as? [String: Any])
        XCTAssertEqual(changes.count, 1)
        XCTAssertTrue(changes["sql_mode"] is NSNull)
        XCTAssertNil(request["path"])
        XCTAssertFalse(change.command.contains("systemctl"))
        XCTAssertEqual(try vm.source.restart().command, "systemctl --no-ask-password restart -- mysql.service")
    }

    func testModesAndMariaDBLimits() throws {
        let vm = try draft(.mariadb, sql: "STRICT_TRANS_TABLES,NO_ZERO_IN_DATE", explicit: false)
        XCTAssertEqual(vm.mode, .inherit)
        XCTAssertTrue(try vm.changes().isEmpty)
        vm.mode = .empty
        XCTAssertEqual(try vm.changes(), ["sql_mode": ""])
        vm.mode = .custom
        vm.modes.insert("ONLY_FULL_GROUP_BY")
        XCTAssertEqual(try vm.changes(), ["sql_mode": "STRICT_TRANS_TABLES,ONLY_FULL_GROUP_BY,NO_ZERO_IN_DATE"])
        vm.modes.removeAll()
        XCTAssertThrowsError(try vm.changes())
        vm.mode = .inherit
        vm.connections = "9"
        XCTAssertThrowsError(try vm.changes())
        vm.connections = "200"
        vm.perTable = false
        XCTAssertEqual(try vm.changes(), ["max_connections": "200", "innodb_file_per_table": "OFF"])
        XCTAssertEqual(try vm.source.restart().command, "systemctl --no-ask-password restart -- mariadb.service")
        let setting = vm.source
        let version = ConfigVersion(id: "v1", path: setting.path, kind: "mariadb", time: 0, size: 12)
        let restore = try version.draft(.init(text: "[mysqld]", kind: "mariadb", previous: "old", project: nil))
        XCTAssertEqual(restore.check?.kind, "mariadb")
        XCTAssertNotNil(restore.review)
    }

    func testSizeConversionsAndSlowLogThreshold() throws {
        let vm = try draft()
        vm.bufferGiB = "0,5"
        vm.tempMiB = "128"
        vm.seconds = "0.25"
        XCTAssertEqual(try vm.changes(), ["innodb_buffer_pool_size": "536870912", "tmp_table_size": "134217728"])
        vm.slowLog = true
        XCTAssertEqual(try vm.changes(), ["innodb_buffer_pool_size": "536870912", "tmp_table_size": "134217728",
                                          "slow_query_log": "ON", "long_query_time": "0.25"])
        vm.seconds = "0.0000001"
        XCTAssertThrowsError(try vm.changes())
        vm.slowLog = false
        for value in ["", "-1", "0", "0.1", "1e90", "2G", "8\nskip-log-bin"] {
            vm.bufferGiB = value
            XCTAssertThrowsError(try vm.changes(), value)
        }
    }

    func testFieldsFitTheStandardSheet() throws {
        let previous = Localization.shared.selection.language
        defer { Localization.shared.select(previous) }
        for language in [AppLanguage.ru, .en] {
            Localization.shared.select(language)
            let vm = try draft()
            let width = LayoutMetrics.formWidth - Spacing.sheet * 2
            let view = VStack(spacing: Spacing.section) { MySQLSettingsFields(draft: vm) }.font(.fieldText).frame(width: width)
            let host = NSHostingView(rootView: view)
            XCTAssertEqual(host.fittingSize.width, width)
            XCTAssertLessThan(host.fittingSize.height, LayoutMetrics.editorHeight - 130)
            vm.mode = .custom
            vm.slowLog = true
            let expanded = NSHostingView(rootView: view)
            XCTAssertEqual(expanded.fittingSize.width, width)
            XCTAssertGreaterThan(expanded.fittingSize.height, 400)
        }
    }
}
