import XCTest
@testable import VaultMonitor

final class AppLockTests: XCTestCase {
    @MainActor func testLockStartsClosedOnlyWhenEnabled() throws {
        let name = "VaultMonitorTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let fresh = AppLock(defaults: defaults)
        fresh.lock()
        XCTAssertFalse(fresh.locked)
        defaults.set(true, forKey: "requireTouchID")
        let protected = AppLock(defaults: defaults)
        XCTAssertTrue(protected.locked)
        XCTAssertTrue(protected.enabled)
    }

    @MainActor func testLockChecksOwnerAndProtectsChanges() async throws {
        let name = "VaultMonitorTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let auth = TestOwner()
        let access = AppLock(defaults: defaults) { auth }
        let workspace = Workspace(access: access)
        await access.authenticate(setting: true)
        XCTAssertFalse(access.enabled)
        auth.allow = true
        await access.authenticate(setting: true)
        XCTAssertEqual(auth.requests, [true, true])
        XCTAssertTrue(AppLock(defaults: defaults).locked)
        workspace.editor = Server()
        workspace.showSettings = true
        workspace.lock()
        XCTAssertTrue(access.locked)
        XCTAssertNil(workspace.editor)
        XCTAssertFalse(workspace.showSettings)
        await access.authenticate(setting: false)
        XCTAssertTrue(access.enabled)
        auth.allow = false
        await access.authenticate()
        XCTAssertTrue(access.locked)
        auth.allow = true
        await access.authenticate()
        XCTAssertFalse(access.locked)
        XCTAssertTrue(access.enabled)
        auth.allow = false
        await access.authenticate(setting: false)
        XCTAssertTrue(access.enabled)
        auth.allow = true
        await access.authenticate(setting: false)
        XCTAssertFalse(AppLock(defaults: defaults).enabled)
        XCTAssertEqual(auth.requests, [true, true, false, false, false, false])
    }
}
