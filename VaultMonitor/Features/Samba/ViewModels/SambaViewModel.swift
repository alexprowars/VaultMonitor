import Foundation
import Observation

@MainActor @Observable
final class SambaViewModel {
    static var tabTitles: [String] {
        [tr("Shares"), tr("Users"), tr("Access matrix"), "Time Machine", tr("Recycle bin"), tr("Connections")]
    }

    let inventory = Feed<SambaInventory>()
    var section = 0
    let resources = SambaSharesViewModel()
    let backups = SambaSharesViewModel()
    let bin = SambaBinViewModel()
    let connections = SambaConnectionsViewModel()
    var userQuery = ""

    func load(on connection: SSHSession, revision: UUID) async {
        await inventory.poll(revision: revision, freshFor: 10) { try await SambaRequest(action: "inventory").read(SambaInventory.self, on: connection) }
    }

    func users(in info: SambaInventory) -> [SambaUser] {
        (info.users ?? []).filter {
            userQuery.isEmpty || ([$0.name] + $0.groups).joined(separator: " ").localizedCaseInsensitiveContains(userQuery)
        }
    }

    func toggleLock(_ account: SambaUser) throws -> RemoteChange {
        try SambaRequest(action: account.locked ? "unlock" : "lock", user: account.name)
            .change(account.locked ? tr("Unlock Samba account?") : tr("Lock Samba account?"),
                    account.name + "\n" + tr("Only Samba sign-in is affected."), destructive: !account.locked)
            .requiring(inventory) { $0.contains(account) }
    }

    func setPassword(_ password: String, for account: SambaUser?, name: String) throws -> RemoteChange {
        let target = account?.name ?? name
        return try SambaRequest(action: account == nil ? "add" : "password", user: target, password: password)
            .change(account == nil ? tr("Add Samba user") : tr("Change password"),
                    target + "\n" + tr("Only Samba sign-in is affected."))
            .requiring(inventory) { latest in
                if let account { return latest.contains(account) }
                guard let users = latest.users else { return false }
                return latest.system.contains(target) && !users.contains { $0.name == target }
            }
    }
}
