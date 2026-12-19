import Foundation

struct DumpFile: Codable, Identifiable, Sendable {
    let name: String
    let size: UInt64
    let modified: Int
    let stamp: String
    var id: String { name }
}

struct DumpList: Decodable, Sendable {
    let path: String
    let files: [DumpFile]
}

struct DumpTarget: Identifiable, Encodable, Sendable {
    enum Engine: String, Encodable, Sendable { case mysql, postgres, redis }
    let engine: Engine
    let target: String
    var id: String { engine.rawValue + "-" + target }
    var title: String {
        switch engine {
        case .redis: "Redis · db" + target
        case .mysql: "MySQL · " + target
        case .postgres: "PostgreSQL · " + target
        }
    }
    var format: String {
        switch engine {
        case .redis: ".vmredis"
        case .mysql: ".sql"
        case .postgres: ".dump"
        }
    }
    func payload(_ action: String, file: DumpFile? = nil) throws -> Data {
        struct Request: Encodable {
            let engine: Engine
            let target, action: String
            let file: DumpFile?
        }
        switch engine {
        case .mysql: try Database.check(target)
        case .postgres:
            try Postgres.check(target)
            guard !["postgres", "template0", "template1"].contains(target.lowercased()) else {
                throw Failure(tr("This is a protected PostgreSQL role or database."))
            }
        case .redis:
            guard let db = UInt16(target), String(db) == target else { throw Failure(tr("Invalid Redis database number.")) }
        }
        if let file {
            try FilePath.validate(file.name)
            guard file.name.hasSuffix(format), file.size > 0 else { throw Failure(tr("Invalid dump file.")) }
        }
        return try JSONEncoder().encode(Request(engine: engine, target: target, action: action, file: file))
    }
    func list(on session: SSHSession) async throws -> DumpList {
        let response = try await session.execute(RemoteTool.python(.database), input: payload("list"))
        return try JSONDecoder().decode(DumpList.self, from: Data(response.utf8))
    }
    func change(_ file: DumpFile? = nil) throws -> RemoteChange {
        let command = try RemoteTool.python(.database)
        if let file {
            let warning = engine == .redis ? tr("Restores keys only into an empty database. A failure can leave some keys restored.") :
                tr("Existing data may be replaced. A recovery dump is created first. Only restore trusted files.")
            return try RemoteChange(title: tr("Restore database?"), detail: file.name + " → " + title + "\n" + warning,
                       command: command, destructive: true, input: payload("restore", file: file),
                       success: engine == .redis ? tr("Database restored.") : tr("Database restored. Recovery dump"),
                       showOutput: true, timeout: 6300)
        }
        return try RemoteChange(title: tr("Create dump?"), detail: title + " · " + format, command: command,
                                input: payload("dump"), success: tr("Dump created on the server."), showOutput: true, timeout: 3200)
    }
}
