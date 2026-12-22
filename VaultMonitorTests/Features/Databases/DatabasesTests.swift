import XCTest
@testable import VaultMonitor

final class DatabasesTests: XCTestCase {
    func testDatabases() throws {
        XCTAssertThrowsError(try Postgres.client("a -c foo"))
        XCTAssertThrowsError(try Postgres.change("postgres", user: false))
        let role = try Postgres.change("editor", user: true, password: "pass'123")
        XCTAssertFalse(role.command.contains("pass"))
        XCTAssertTrue(String(decoding: try XCTUnwrap(role.input), as: UTF8.self).contains("pass''123"))
        let pg = Postgres.parse("admin\tLOGIN\t0\t1\n", roles: true)
        XCTAssertThrowsError(try Postgres.change("admin", user: true, removing: pg.first))
        let page = try RedisPage(#"["123",["demo:one","demo:two","demo:one"]]"#)
        XCTAssertEqual(page.keys.count, 2)
        XCTAssertEqual(page.next, 123)
        XCTAssertThrowsError(try Redis.client(-1))
        XCTAssertTrue(try Redis.scan(1, cursor: 9, pattern: "test'foo*").contains("'test'\\''foo*'"))
        let redis = try Redis.change(0, key: "cache:1", value: "private value")
        XCTAssertFalse(redis.command.contains("private value"))
        XCTAssertTrue(redis.command.contains(" NX"))
        XCTAssertEqual(try Redis.change(1, key: "x").input, Data("x".utf8))
    }

    func testDumpSelection() throws {
        let source = DumpFile(name: "data.sql", size: 903, modified: 8, stamp: "2.1")
        let database = DumpTarget(engine: .mysql, target: "app_db")
        let action = try database.change(source)
        XCTAssertTrue(action.destructive)
        XCTAssertTrue(action.detail.contains("data.sql"))
        XCTAssertFalse(action.command.contains("app_db"))
        XCTAssertTrue(String(decoding: try action.pythonRequest(.database), as: UTF8.self).contains("app_db"))
        XCTAssertThrowsError(try DumpTarget(engine: .postgres, target: "prod").change(source))
        XCTAssertThrowsError(try DumpTarget(engine: .postgres, target: "postgres").change())
        XCTAssertThrowsError(try DumpTarget(engine: .redis, target: "-1").change())
        XCTAssertThrowsError(try DumpTarget(engine: .mysql, target: "mysql").change())
        XCTAssertThrowsError(try database.change(.init(name: "../data.sql", size: 8, modified: 8, stamp: "1")))
    }

    func testGrantsAndWildcards() throws {
        let row = SQLRecord(name: "editor", host: "localhost", detail: "", size: nil, protected: false)
        var access = SQLPermissions(postgres: false, account: row, database: "my_db")
        func sql(_ action: RemoteChange) -> String { String(decoding: action.input ?? Data(), as: UTF8.self) }
        XCTAssertEqual(sql(try access.change(.database, choices: ["SELECT"], revoke: false)),
                       "GRANT SELECT ON \u{60}my\\_db\u{60}.* TO 'editor'@'localhost';\n")
        access.partialRevokes = true
        XCTAssertFalse(sql(try access.change(.database, choices: ["SELECT"], revoke: false)).contains("\\_"))
        XCTAssertThrowsError(try access.change(.tables, choices: ["DELETE"], revoke: true))
        XCTAssertThrowsError(try access.change(.database, choices: ["ALL"], revoke: false))
        let pg = SQLPermissions(postgres: true, account: row, database: "app")
        XCTAssertEqual(sql(try pg.change(.tables, choices: ["UPDATE","SELECT"], revoke: true)),
                       "REVOKE SELECT, UPDATE ON ALL TABLES IN SCHEMA public FROM \"editor\";\n")
        XCTAssertTrue(sql(try pg.change(.sequences, choices: ["USAGE"], revoke: false)).contains("ALL SEQUENCES"))
        XCTAssertThrowsError(try pg.change(.schema, choices: ["DELETE"], revoke: false))
        let admin = SQLRecord(name: "root", host: "localhost", detail: "", size: nil, protected: true)
        XCTAssertThrowsError(try SQLPermissions(postgres: false, account: admin, database: "db").validate())
        XCTAssertThrowsError(try RedisAccount(name: "default", commands: "", enabled: true).change("get", revoke: true))
        XCTAssertThrowsError(try RedisAccount(name: "app", commands: "", enabled: true).change("acl", revoke: false))
    }

    func testDatabaseConfirmationAndSensitiveInput() throws {
        let secret = "sample'pass\\word"
        let change = try Database.change(name: "app", host: "localhost", password: secret)
        XCTAssertFalse((change.title + change.detail + change.command).contains("sample"))
        XCTAssertTrue(String(decoding: try XCTUnwrap(change.input), as: UTF8.self).contains("sample''pass\\word"))
        XCTAssertThrowsError(try Database.change(name: "bad", host: "x'", password: secret))
        XCTAssertThrowsError(try Database.change(name: "bad", host: "localhost", password: "\n"))
        XCTAssertThrowsError(try Database.change(name: "mysql"))
        XCTAssertThrowsError(try Database.listTables("abc';"))
        let account = try XCTUnwrap(Database.parse("ops\tlocalhost\tauth_socket\t1\n", users: true).first)
        XCTAssertThrowsError(try Database.change(name: "ops", host: "localhost", removing: account))
        let db = try XCTUnwrap(Database.parse("example_db\t42\t1000", users: false).first)
        XCTAssertTrue(try Database.change(name: db.name, removing: db).destructive)
    }
}
