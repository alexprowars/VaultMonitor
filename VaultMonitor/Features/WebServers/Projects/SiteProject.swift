import Foundation

struct SiteStatistics: Decodable, Sendable {
    let path, issue: String?
    let counts: [Int]?
    let bytes, skipped: Int?
    let limited, hasExclusions: Bool?
    let minutes: [Int]?
    let partialMinute: Bool?
    struct Event: Decodable, Sendable {
        let time: TimeInterval?
        let status: Int
        let request: String
    }
    let events: [Event]?

    var count: Int { counts?.reduce(0, +) ?? 0 }
    var rate: String {
        guard let last = minutes?.last else { return "—" }
        return (partialMinute == true ? "≥" : "") + String(last)
    }
    var explanation: String? {
        switch issue {
        case nil: nil
        case "inherited", "shared": tr("This site uses a shared or inherited log. A dedicated access log is needed to measure its traffic.")
        case "missing": tr("The access log is not readable. Check the path and SSH permissions.")
        case "off": tr("Access logging is disabled.")
        case "multiple": tr("Several access logs are configured. Select a single site log in Nginx.")
        default: tr("Use a combined or vhost_combined log in /var/log/nginx.")
        }
    }
}

struct SiteReport: Decodable, Sendable {
    let revision: String
    let domains: [String]
    let root, endpoint: String?
    let canLog: Bool
    let statistics: SiteStatistics
    let targets: [PHPDestination]
    let summary: SiteIdentity?
    let database: SiteDatabaseLink?
    let metadataError: Bool?
    let releases: SiteReleases?
}

struct SiteReleases: Decodable, Sendable {
    struct Release: Codable, Equatable, Sendable {
        let name, revision: String
    }
    let link, active, revision: String
    let choices: [Release]
}

struct SiteDatabaseLink: Codable, Sendable {
    let engine, name: String
    var user, revision: String?
    var postgres: Bool { engine == "postgres" }
    var dump: DumpTarget { DumpTarget(engine: postgres ? .postgres : .mysql, target: name) }
}

struct WebRequest: Encodable, Sendable {
    let action: String
    var path, revision: String?
    var enabled: Bool?
    var link: String?
    var target: PHPDestination?
    var domain, root: String?
    var tls, terms: Bool?
    struct DatabaseLogin: Encodable, Sendable {
        let name: String
        let password: String?
    }

    var email, database, dbName: String?
    var dbLogin: DatabaseLogin?
    var paths: [String]?
    var probe, events, linkDatabase: Bool?
    var binding: SiteDatabaseLink?
    var linkRevision: String?
    var releases: Bool?
    var release: SiteReleases.Release?
    var options: SiteOptions?
    var certificate: String?
    var domains: [String]?
    var previewRevision, basicPassword, wpPassword: String?

    var cleanup: [String:String]?
    var confirmation: String?
    var parts: [String]?
    var backupStamp: String?

    func read<T: Decodable & Sendable>(_ type: T.Type, on connection: SSHSession) async throws -> T {
        let response = try await connection.execute(RemoteTool.python(.web), timeout: action == "prepareDelete" ? 140 : 30, input: JSONEncoder().encode(self))
        return try JSONDecoder().decode(type, from: Data(response.utf8))
    }

    func change(title: String, detail: String, success: String) throws -> RemoteChange {
        try RemoteChange(title: title, detail: detail, command: RemoteTool.python(.web), destructive: action == "delete",
                         input: JSONEncoder().encode(self), success: success, timeout: action == "create" ? 1200 : action == "delete" ? 900 : 150)
    }
}
