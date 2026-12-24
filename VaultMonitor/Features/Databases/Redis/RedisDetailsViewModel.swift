import Foundation
import Observation

/// Owned by the detail sheet. Redis values never enter the transport cache.
@MainActor @Observable
final class RedisDetailsViewModel {
    var type = ""
    var ttl = ""
    var length = 0
    var bytes: Double?
    var value: String?
    var error: String?
    var reveal = false

    func describe(_ key: RedisKey, db: Int, on connection: SSHSession) async {
        func request(_ command: String) async throws -> String {
            try await connection.inspect(Redis.client(db) + " --raw -x " + command, input: Data(key.name.utf8))
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        do {
            guard !key.name.contains("\u{fffd}") else { throw Failure(tr("Invalid Redis key.")) }
            let kind = try await request("TYPE")
            let seconds = try await request("TTL")
            ttl = seconds == "-1" ? tr("No expiration") : seconds == "-2" ? "—" : tr("\(seconds) sec")
            if kind == "string" { length = Int(try await request("STRLEN")) ?? Int.max }
            type = kind
            if let size = try? await request("MEMORY USAGE") { bytes = Double(size) }
        } catch { self.error = error.localizedDescription }
    }

    func loadValue(_ key: RedisKey, db: Int, on connection: SSHSession) async {
        guard reveal else { return }
        do {
            let data = try await connection.inspect(Redis.client(db) + " --json -x GET", input: Data(key.name.utf8))
            try Task.checkCancellation()
            value = try JSONDecoder().decode(String.self, from: Data(data.utf8))
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }
}
