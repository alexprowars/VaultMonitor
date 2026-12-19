import XCTest
@testable import VaultMonitor

final class KeyVaultTests: XCTestCase {
    @MainActor func testKeychainRoundTripForIsolatedItem() async throws {
        let id = UUID()
        let bytes = Data("VaultMonitor unit test · \(id)".utf8)
        try await KeyVault.store(bytes, id: id, name: "Temporary unit test")
        do {
            let stored = try await KeyVault.read(id)
            XCTAssertEqual(stored, bytes)
            try await KeyVault.remove(id)
        } catch {
            try? await KeyVault.remove(id)
            throw error
        }
        do {
            _ = try await KeyVault.read(id)
            XCTFail("Keychain item still available after deletion")
        } catch is Failure {}
    }
}
