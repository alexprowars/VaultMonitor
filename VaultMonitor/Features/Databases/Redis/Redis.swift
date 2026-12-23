import Foundation

struct RedisKey: Identifiable, Sendable {
    let name: String
    var id: String { name }
}

struct RedisPage: Sendable {
    let next: UInt64
    let keys: [RedisKey]

    init(_ raw: String) throws {
        guard let fields = try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [Any], fields.count == 2,
              let next = UInt64(fields[0] as? String ?? ""), let keys = fields[1] as? [String] else {
            throw Failure(tr("Invalid Redis response."))
        }
        self.next = next
        var seen = Set<String>()
        self.keys = keys.filter { seen.insert($0).inserted }.map(RedisKey.init)
    }
}

enum Redis {
    enum Input: Sendable { case key }
    typealias Issue = FormIssue<Input>

    static let info = "redis-cli -e --raw INFO keyspace"

    static func counts(_ raw: String) -> [Int: Int] {
        var result: [Int: Int] = [:]
        for line in raw.split(whereSeparator: \.isNewline) {
            guard let m = line.firstMatch(of: /^db([0-9]+):keys=([0-9]+)/),
                  let db = Int(m.1), let count = Int(m.2) else { continue }
            result[db] = count
        }
        return result
    }

    static func client(_ db: Int) throws -> String {
        guard (0...65535).contains(db) else { throw Failure(tr("Invalid Redis database number.")) }
        return "redis-cli -e -n \(db)"
    }

    static func scan(_ db: Int, cursor: UInt64, pattern: String) throws -> String {
        guard !pattern.utf8.contains(0), pattern.utf8.count < 4096 else { throw Failure(tr("Invalid Redis pattern.")) }
        return try client(db) + " --json SCAN \(cursor) MATCH " + RemoteTool.quoted(pattern.isEmpty ? "*" : pattern) + " COUNT 100"
    }

    static func checkKey(_ key: String) throws {
        guard !key.isEmpty, key.utf8.count <= 4096, !key.utf8.contains(0),
              !key.contains("\u{fffd}") else { throw Issue(.key, tr("Invalid Redis key.")) }
    }

    static func change(_ db: Int, key: String, value: String? = nil) throws -> RemoteChange {
        try checkKey(key)
        let client = try client(db)
        if let value {
            let placeholder = "vm" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
            let script = """
            result=$(\(client) --raw -X \(placeholder) SET \(RemoteTool.quoted(key)) \(placeholder) NX) || exit 1
            [ "$result" = OK ] || { echo VAULTMONITOR_REDIS_EXISTS >&2; exit 1; }
            """
            return RemoteChange(title: tr("Create Redis key?"), detail: "db\(db) · \(key)", command: script, input: Data(value.utf8))
        }
        return RemoteChange(title: tr("Delete Redis key?"), detail: "db\(db) · \(key)",
                            command: client + " -x UNLINK", destructive: true, input: Data(key.utf8))
    }
}
