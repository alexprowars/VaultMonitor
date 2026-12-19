import Foundation

struct RedisMeta: Decodable, Sendable {
    let name, kind: String
    let ttl: Int
    let bytes: UInt64?
    var expiry: String {
        switch ttl {
        case -2: "—"
        case -1: tr("No expiration")
        default: tr("\(String(ttl)) sec")
        }
    }
    static func fetch(_ db: Int, keys: [RedisKey], connection: SSHSession) async throws -> [String:Self] {
        struct Request: Encodable {
            let engine = "redis", action = "metadata"
            let target: String
            let keys: [String]
        }
        let payload = try JSONEncoder().encode(Request(target: String(db), keys: keys.map(\.name)))
        let raw = try await connection.execute(RemoteTool.python(.database), input: payload)
        let rows = try JSONDecoder().decode([Self].self, from: Data(raw.utf8))
        return Dictionary(rows.map { ($0.name,$0) }, uniquingKeysWith: { first,_ in first })
    }
}

struct RedisMemory: Sendable {
    let values: [String:Double]
    init(_ raw: String) {
        var result: [String:Double] = [:]
        for line in raw.split(whereSeparator: \.isNewline) {
            let pair = line.split(separator: ":",maxSplits: 1)
            if pair.count == 2, let value = Double(pair[1]), value.isFinite { result[String(pair[0])] = value }
        }
        values = result
    }
    func size(_ key: String) -> String { values[key].map(Format.bytes) ?? "—" }
}
