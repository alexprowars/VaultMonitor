import Foundation

struct RedisAccount: Decodable, Identifiable, Sendable {
    let name, commands: String
    let enabled: Bool
    var id: String { name }
    static let rights = ["get","set","del","expire","ttl","exists","scan","hget","hset","lrange","lpush","sadd","smembers"]
    static func accounts(_ connection: SSHSession) async throws -> [Self] {
        let input = try DumpTarget(engine: .redis, target: "0").payload("accounts")
        let data = try await connection.execute(RemoteTool.python(.database), input: input)
        return try JSONDecoder().decode([Self].self, from: Data(data.utf8))
    }
    func change(_ right: String, revoke: Bool) throws -> RemoteChange {
        guard name != "default", !name.isEmpty, Self.rights.contains(right) else { throw Failure(tr("Select valid privileges.")) }
        let rule = (revoke ? "-" : "+") + right
        let request = ["engine":"redis", "target":"0", "action":"rule", "account":name, "rule":rule]
        return try RemoteChange(title: revoke ? tr("Revoke privileges?") : tr("Grant privileges?"),
                                detail: name + " · " + rule + "\n" + tr("Redis ACL changes apply to all logical databases until configuration is reloaded."),
                                command: RemoteTool.python(.database), destructive: true,
                                input: JSONEncoder().encode(request), success: tr("Privileges updated."))
    }
}
