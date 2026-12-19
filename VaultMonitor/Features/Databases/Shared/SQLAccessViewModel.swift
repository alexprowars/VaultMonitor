import Foundation
import Observation

@MainActor @Observable
final class SQLAccessViewModel {
    var databases = [String]()
    var database = ""
    let current = Feed<(String, Bool)>()
    var scope = SQLScope.database
    var choices: Set<String> = []
    var pending: RemoteChange?
    var issue: String?

    func loadDatabases(postgres: Bool, on connection: SSHSession) async {
        do {
            let output = try await connection.execute(postgres ? Postgres.client() : Database.client,
                                                      input: Data((postgres ? Postgres.databases : Database.databases).utf8))
            let rows = postgres ? Postgres.parse(output, roles: false) : Database.parse(output, users: false)
            databases = rows.filter { !$0.protected }.map(\.name)
            database = databases.first ?? ""
            if database.isEmpty { issue = tr("No editable databases.") }
        } catch { if !Task.isCancelled { issue = error.localizedDescription } }
    }

    func loadPermissions(_ access: SQLPermissions, on connection: SSHSession) async {
        guard !Task.isCancelled, !database.isEmpty else { return }
        current.reset()
        choices.removeAll()
        issue = nil
        await current.poll { try await access.current(connection) }
    }

    func prepare(_ access: SQLPermissions, revoke: Bool) {
        do { pending = try access.change(scope, choices: choices, revoke: revoke) }
        catch { issue = error.localizedDescription }
    }
}
