import XCTest
import SwiftData
@testable import VaultMonitor

final class ProfilesTests: XCTestCase {
    @MainActor
    func testServerProfileCRUDInMemory() throws {
        let schema = Schema([SavedServer.self, SSHKey.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        var server = Server(name: "Test", host: "127.0.0.1", user: "test")
        let record = SavedServer(server)
        context.insert(record)
        try context.save()
        let query = FetchDescriptor<SavedServer>()
        XCTAssertEqual(try context.fetch(query).first?.value, server)
        server.port = 2200
        server.keyID = UUID()
        record.update(server)
        try context.save()
        XCTAssertEqual(try context.fetch(query).first?.value, server)
        context.delete(record)
        try context.save()
        XCTAssertTrue(try context.fetch(query).isEmpty)
    }
}
