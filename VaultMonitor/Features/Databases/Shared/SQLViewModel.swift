import Foundation
import Observation

@MainActor @Observable
final class SQLViewModel: DatabaseMonitor {
    var section = 0 { didSet { if oldValue != section { rows.reset() } } }
    var query = ""
    var selected = "" { didSet { if oldValue != selected { rows.reset() } } }
    var name = ""
    var host = "localhost"
    var reenterPassword = false
    var adding = false
    let rows = Feed<[SQLRecord]>()
    let diagnosis = Feed<DatabaseDiagnosis>()
    var engine: DatabaseEngine { postgres ? .postgres : .mysql }
    var listingError: String? { rows.loading ? nil : rows.error }
    let postgres: Bool
    var users: Bool { section == 1 }
    var hasDraft: Bool { adding && (!name.isEmpty || host != "localhost" || reenterPassword) }

    func clearDraft() {
        adding = false
        reenterPassword = false
        name = ""
        host = "localhost"
    }

    init(postgres: Bool) { self.postgres = postgres }

    var filtered: [SQLRecord] {
        (rows.value ?? []).filter {
            query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) || $0.detail.localizedCaseInsensitiveContains(query)
        }
    }

    func load(on connection: SSHSession, revision: UUID) async {
        let accounts = users, db = selected
        guard !Task.isCancelled else { return }
        diagnosis.reset()
        await rows.poll(revision: revision, freshFor: 10) {
            if postgres {
                let query = db.isEmpty ? (accounts ? Postgres.roles : Postgres.databases) : Postgres.tables
                let command = try Postgres.client(db.isEmpty ? "postgres" : db)
                // Keep client diagnostics predictable without changing the SSH user's connection settings.
                let output = try await connection.inspect("LC_ALL=C.UTF-8 " + command, input: Data(query.utf8))
                return Postgres.parse(output, roles: accounts)
            }
            let sql = try db.isEmpty ? Data((accounts ? Database.users : Database.databases).utf8) : Database.listTables(db)
            return try await Database.parse(connection.inspect("export LC_ALL=C.UTF-8\n" + Database.client, input: sql), users: accounts)
        }
        await diagnose(on: connection, revision: revision)
    }

    func create(password: String) throws -> RemoteChange {
        if postgres { return try Postgres.change(name, user: users, password: password) }
        return try Database.change(name: name, host: users ? host : nil, password: password)
    }

    func remove(_ row: SQLRecord) throws -> RemoteChange {
        let change = try postgres
            ? Postgres.change(row.name, user: users, removing: row)
            : Database.change(name: row.name, host: users ? row.host : nil, removing: row)
        return change.requiring(rows) { [weak self, section] records in
            guard let self, self.section == section, self.selected.isEmpty else { return false }
            return records.contains { $0.id == row.id && !$0.protected }
        }
    }
}
