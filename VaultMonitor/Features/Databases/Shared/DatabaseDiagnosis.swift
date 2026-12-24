import Foundation

enum DatabaseEngine: String, Encodable, Sendable {
    case mysql, postgres, redis

    var title: String {
        switch self {
        case .mysql: "MySQL / MariaDB"
        case .postgres: "PostgreSQL"
        case .redis: "Redis"
        }
    }

    var client: String {
        switch self {
        case .mysql: "mysql / mariadb"
        case .postgres: "psql"
        case .redis: "redis-cli"
        }
    }
}

struct DatabaseDiagnosis: Equatable, Sendable {
    let status: StatusPresentation
    let detail: String
    var target: Target?

    enum Target: Equatable, Sendable {
        case postgres(Cluster)
        case service(DatabaseService)

        var unit: String {
            switch self {
            case .postgres(let cluster): cluster.unit
            case .service(let service): service.unit
            }
        }

        func start() throws -> RemoteChange {
            switch self {
            case .postgres(let cluster): try cluster.start()
            case .service(let service): try service.start()
            }
        }
    }
}

@MainActor
protocol DatabaseMonitor: AnyObject {
    var engine: DatabaseEngine { get }
    var diagnosis: Feed<DatabaseDiagnosis> { get }
    var listingError: String? { get }
    func load(on connection: SSHSession, revision: UUID) async
}

extension DatabaseMonitor {
    func monitorListing(on connection: SSHSession, revision: UUID) async {
        repeat {
            await load(on: connection, revision: revision)
            guard databaseStatus(for: revision)?.status.kind == .pending else { return }
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
        } while !Task.isCancelled
    }

    var waitingForService: Bool {
        listingError != nil && (diagnosis.value?.target != nil || diagnosis.value?.status.kind == .pending)
    }

    func diagnose(on connection: SSHSession, revision: UUID) async {
        guard !Task.isCancelled, let message = listingError else { return }
        await diagnosis.poll(revision: revision) {
            @Sendable func inspect(_ command: String) async throws -> String {
                try await connection.inspect(command, timeout: 8)
            }
            switch engine {
            case .postgres: return await .postgres(message, inspect: inspect)
            case .mysql: return await .mysql(message, inspect: inspect)
            case .redis: return await .redis(message, inspect: inspect)
            }
        }
    }

    func databaseStatus(for revision: UUID) -> DatabaseDiagnosis? {
        // Read the observable value before checking the feed's private revision.
        guard listingError != nil, let result = diagnosis.value, diagnosis.hasValue(for: revision),
              !diagnosis.loading else { return nil }
        return result
    }

    func startDatabase(_ target: DatabaseDiagnosis.Target, revision: UUID) throws -> RemoteChange {
        try target.start().requiring { [weak self] in self?.databaseStatus(for: revision)?.target == target }
    }
}
