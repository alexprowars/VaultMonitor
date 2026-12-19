@testable import VaultMonitor

@MainActor final class TestOwner: OwnerAuthentication {
    var touchIDAvailable = true
    var requests: [Bool] = []
    var allow = false
    func verify(biometricsOnly: Bool, reason: String) async throws -> Bool {
        requests.append(biometricsOnly)
        return allow
    }
    func invalidate() {}
}
