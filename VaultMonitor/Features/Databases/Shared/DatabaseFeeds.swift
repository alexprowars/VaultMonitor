import Foundation

extension Feed where Value == DumpList {
    func loadDumps(on connection: SSHSession, target: DumpTarget) async {
        await poll { try await target.list(on: connection) }
    }
}

extension Feed where Value == [RedisAccount] {
    func loadAccounts(on connection: SSHSession) async {
        await poll { try await RedisAccount.accounts(connection) }
    }
}
