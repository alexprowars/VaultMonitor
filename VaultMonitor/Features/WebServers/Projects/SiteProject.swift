import Foundation

struct SiteStatistics: Decodable, Sendable {
    let path, issue: String?
    let counts: [Int]?
    let bytes, skipped: Int?
    let limited, hasExclusions: Bool?

    var count: Int { counts?.reduce(0, +) ?? 0 }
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
}

struct SiteDeletionPreview: Decodable, Sendable {
    let revision: String
    let domains: [String]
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
        let name, password: String
    }

    var email, database, dbName: String?
    var dbLogin: DatabaseLogin?

    func read<T: Decodable & Sendable>(_ type: T.Type, on connection: SSHSession) async throws -> T {
        let response = try await connection.execute(RemoteTool.python(.web), timeout: 30, input: JSONEncoder().encode(self))
        return try JSONDecoder().decode(type, from: Data(response.utf8))
    }

    func change(title: String, detail: String, success: String) throws -> RemoteChange {
        try RemoteChange(title: title, detail: detail, command: RemoteTool.python(.web), destructive: action == "delete",
                         input: JSONEncoder().encode(self), success: success, timeout: action == "create" ? 600 : 150)
    }
}
