import Foundation
import Observation

@MainActor @Observable
final class RedisViewModel {
    let memory = Feed<RedisMemory>()
    let meta = Feed<[String:RedisMeta]>()
    let keyspace = Feed<[Int: Int]>()
    let page = Feed<RedisPage>()
    var db = 0 { didSet { if db != oldValue { positions = [0]; clearPage() } } }
    var pattern = ""
    var query = "" { didSet { if query != oldValue { clearPage() } } }
    var positions: [UInt64] = [0] { didSet { if oldValue != positions { clearPage() } } }

    var cursor: UInt64 { positions.last ?? 0 }

    func search() {
        positions = [0]
        query = pattern
    }

    private func clearPage() {
        page.reset()
        meta.reset()
    }

    func loadPage(on connection: SSHSession, revision: UUID) async {
        let script = Result { try Redis.scan(db, cursor: cursor, pattern: query) }
        let database = db
        await page.poll(revision: revision, freshFor: 5) {
            try await RedisPage(connection.execute(script.get()))
        }
        guard !Task.isCancelled, page.error == nil, let keys = page.value?.keys, !keys.isEmpty else { return }
        await meta.poll { try await RedisMeta.fetch(database, keys: keys, connection: connection) }
    }

    func loadMemory(on connection: SSHSession, revision: UUID) async {
        await memory.poll(every: 10, revision: revision, freshFor: 10) { try await RedisMemory(connection.read("redis-cli -e --raw INFO memory")) }
    }

    func loadDatabases(on connection: SSHSession, revision: UUID) async {
        await keyspace.poll(revision: revision, freshFor: 10) { try await Redis.counts(connection.read(Redis.info)) }
    }
}
