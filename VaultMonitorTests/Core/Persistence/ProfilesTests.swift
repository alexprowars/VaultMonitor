import XCTest
import SwiftData
@testable import VaultMonitor

final class ProfilesTests: XCTestCase {
    @MainActor
    func testSaveSearchAndRemoveProfile() throws {
        let container = try ModelContainer(for: SavedServer.self, SSHKey.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let profiles = FetchDescriptor<SavedServer>()
        let vm = ServersViewModel()
        let server = Server(name: "Manual", host: "debian-test")
        _ = try vm.save(server, port: "", imported: false, profiles: [], in: context)
        let saved = try context.fetch(profiles)
        XCTAssertEqual(saved.map(\.value), [server])
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<SSHKey>()), 0)

        var draft = server
        draft.user = "ops"
        draft.keyID = UUID()
        _ = try vm.save(draft, port: "2200", imported: true, profiles: saved, in: context)
        draft.port = 2200
        let updated = try context.fetch(profiles)
        XCTAssertEqual(updated.map(\.value), [draft])
        vm.query = "OPS@debian-test:2200"
        XCTAssertEqual(vm.filtered(updated).map(\.id), [server.id])
        vm.query = "debian-test:2222"
        XCTAssertTrue(vm.filtered(updated).isEmpty)
        let name = "StartupTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(server.id.uuidString, forKey: Preferences.startupServerKey)
        var layouts = DashboardLayouts(server: server.id, defaults: defaults)
        layouts.begin(.server)
        layouts.update { $0.widgets.append(DashboardWidget(.cores)) }
        try layouts.save()
        XCTAssertFalse(DashboardLayouts(server: server.id, defaults: defaults).usesShared)
        let model = Workspace(access: AppLock(defaults: defaults), preferences: defaults)
        model.connectAtLaunch(in: context)
        XCTAssertEqual(model.error, tr("Key unavailable"))
        XCTAssertNil(model.connector.connecting)
        try vm.remove(XCTUnwrap(updated.first), from: context, preferences: defaults)
        XCTAssertNil(defaults.string(forKey: Preferences.startupServerKey))
        XCTAssertTrue(DashboardLayouts(server: server.id, defaults: defaults).usesShared)
        XCTAssertTrue(try context.fetch(profiles).isEmpty)
    }
}
