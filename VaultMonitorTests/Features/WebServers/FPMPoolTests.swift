import XCTest
@testable import VaultMonitor

@MainActor
final class FPMPoolTests: XCTestCase {
    private var pool: FPMPool {
        FPMPool(name: "app", file: "project.conf", revision: "r1", line: 12, fields: [
            "user":"www-data", "group":"www-data", "listen":"/run/php/app.sock", "pm":"dynamic",
            "pm.start_servers":"2", "pm.min_spare_servers":"1", "pm.max_spare_servers":"3",
            "pm.max_children":"8", "php_admin_value[memory_limit]":"128M"
        ], editable: true, shared: true)
    }
    private var inventory: FPMInventory {
        FPMInventory(version: "8.3", pools: [pool], users: ["www-data"], groups: ["www-data"])
    }

    private func payload(_ change: RemoteChange) throws -> [String:Any] {
        let data = try change.pythonRequest(.fpm)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String:Any])
    }

    func testNewPoolDefaultsAndVersionIsolation() throws {
        let vm = FPMEditorViewModel(inventory: inventory)
        XCTAssertThrowsError(try vm.change())
        vm.name = "shop.example.org"
        XCTAssertEqual(vm.listener, "/run/php/php8.3-fpm-shop.example.org.sock")
        XCTAssertEqual(vm.file, "shop.example.org.conf")
        XCTAssertEqual(vm.changes["user"], "www-data")
        XCTAssertEqual(vm.changes["pm"], "dynamic")
        XCTAssertEqual(vm.changes["listen.mode"], "0660")
        let change = try vm.change()
        XCTAssertTrue(change.detail.contains("/etc/php/8.3/fpm/pool.d/shop.example.org.conf"))
        XCTAssertFalse(change.command.contains("shop.example.org"))
        let body = try payload(change)
        XCTAssertEqual(body["version"] as? String, "8.3")
        XCTAssertEqual(body["action"] as? String, "create")
        vm.mode = "ondemand"
        vm.tcp = true
        XCTAssertEqual(vm.changes["listen"], "127.0.0.1:9000")
        XCTAssertNil(vm.changes["listen.mode"])
        XCTAssertNil(vm.changes["pm.start_servers"])
        XCTAssertEqual(vm.changes["pm.process_idle_timeout"], "10s")
        XCTAssertNoThrow(try vm.change())
        vm.mode = "static"
        XCTAssertNil(vm.changes["pm.process_idle_timeout"])
        XCTAssertNoThrow(try vm.change())
    }

    func testPoolChangesAreMinimalAndReviewed() throws {
        let vm = FPMEditorViewModel(inventory: inventory, source: pool)
        XCTAssertTrue(vm.changes.isEmpty)
        XCTAssertThrowsError(try vm.change())
        vm.values["php_admin_value[memory_limit]"] = ""
        vm.values["pm.max_children"] = "12"
        XCTAssertEqual(vm.changes, ["php_admin_value[memory_limit]":"", "pm.max_children":"12"])
        let update = try vm.change()
        XCTAssertTrue(update.detail.contains("8 → 12"))
        let body = try payload(update)
        XCTAssertEqual(body["revision"] as? String, "r1")
        XCTAssertEqual(body["file"] as? String, "project.conf")
        XCTAssertEqual(body["fields"] as? [String:String], vm.changes)
        let delete = try inventory.delete(pool)
        XCTAssertTrue(delete.destructive)
        XCTAssertTrue(delete.detail.contains("project.conf"))
        XCTAssertEqual(try payload(delete)["action"] as? String, "delete")
    }

    func testInvalidPoolSettings() throws {
        let vm = FPMEditorViewModel(inventory: inventory)
        for name in ["global", "../shop", "a\nb", "a;b", "shop/foo", "APP", "project"] {
            vm.name = name
            XCTAssertThrowsError(try vm.change(), name)
        }
        vm.name = "shop"
        vm.values["user"] = ""
        XCTAssertThrowsError(try vm.change())
        vm.values["user"] = "www-data"
        vm.address = "/run/php/app.sock"
        XCTAssertThrowsError(try vm.change())
        vm.address = "/run/php/shop.sock"
        vm.values["pm.max_children"] = "2"
        XCTAssertThrowsError(try vm.change())
        vm.values["pm.max_children"] = "10"
        vm.values["pm.start_servers"] = "5"
        XCTAssertThrowsError(try vm.change())
        vm.values["pm.start_servers"] = "2"
        vm.values["listen.mode"] = "0888"
        XCTAssertThrowsError(try vm.change())
        vm.tcp = true
        vm.address = "127.0.0.1:65536"
        XCTAssertThrowsError(try vm.change())
        vm.address = "127.0.0.1:9080"
        vm.values["user"] = "root"
        XCTAssertThrowsError(try vm.change())
        vm.values["user"] = "www-data"
        vm.values["chdir"] = "/srv\n[extra]"
        XCTAssertThrowsError(try vm.change())
        vm.values["chdir"] = "/srv"
        XCTAssertNoThrow(try vm.change())
    }
}
