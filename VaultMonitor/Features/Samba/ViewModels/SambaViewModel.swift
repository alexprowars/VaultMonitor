import Foundation
import Observation

@MainActor @Observable
final class SambaViewModel {
    let inventory = Feed<SambaInventory>()
    var section = 0
    let resources = SambaSharesViewModel()
    let backups = SambaSharesViewModel()
    let bin = SambaBinViewModel()
    let connections = SambaConnectionsViewModel()
    var accounts = false
    var userQuery = ""

    func load(on connection: SSHSession, revision: UUID) async {
        await inventory.poll(revision: revision, freshFor: 10) { try await SambaRequest(action: "inventory").read(SambaInventory.self, on: connection) }
    }

    func users(in info: SambaInventory) -> [SambaUser] {
        (info.users ?? []).filter {
            userQuery.isEmpty || ([$0.name] + $0.groups).joined(separator: " ").localizedCaseInsensitiveContains(userQuery)
        }
    }
}
