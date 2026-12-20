import Foundation

struct SambaRequest: Encodable, Sendable {
    let action: String
    var revision: String?
    var name: String?
    var user: String?
    var password: String?
    var fields: [String:String]?
    var inherit: [String]?
    var fruit: Bool?
    var recycle: Bool?
    var days: Int?
    var mode: String?
    var file: String?
    var stamp: String?

    func read<T: Decodable & Sendable>(_ type: T.Type, on connection: SSHSession) async throws -> T {
        let response = try await connection.execute(RemoteTool.python(.samba), timeout: ["usage","backups"].contains(action) ? 150 : 40,
                                                    input: JSONEncoder().encode(self))
        return try JSONDecoder().decode(type, from: Data(response.utf8))
    }

    func change(_ title: String, _ detail: String, destructive: Bool = false) throws -> RemoteChange {
        let config = ["create","machine","update","remove","settings"].contains(action)
        return try RemoteChange(title: title, detail: detail, command: RemoteTool.python(.samba),
                                destructive: destructive, input: JSONEncoder().encode(self),
                                success: config ? tr("Samba configuration reloaded. Backup saved to") : nil, showOutput: config)
    }
}
