import Foundation
import Observation

@MainActor @Observable
final class RedisViewModel: DatabaseMonitor {
    let memory = Feed<RedisMemory>()
    let meta = Feed<[String:RedisMeta]>()
    let keyspace = Feed<[Int: Int]>()
    let page = Feed<RedisPage>()
    let engine = DatabaseEngine.redis
    let diagnosis = Feed<DatabaseDiagnosis>()
    var listingError: String? { page.loading ? nil : page.error }
    private(set) var reconnect = 0
    var adding = false
    var name = ""
    var reenterValue = false
    var hasDraft: Bool { adding && (!name.isEmpty || reenterValue) }

    func clearDraft() {
        adding = false
        name = ""
        reenterValue = false
    }

    var db = 0 { didSet { if db != oldValue { positions = [0]; clearPage() } } }
    var pattern = ""
    var query = "" { didSet { if query != oldValue { clearPage() } } }
    var positions: [UInt64] = [0] { didSet { if oldValue != positions { clearPage() } } }

    var cursor: UInt64 { positions.last ?? 0 }

    func search() {
        positions = [0]
        query = pattern
    }

    func remove(_ key: RedisKey) throws -> RemoteChange {
        try Redis.change(db, key: key.name).requiring(page) { [weak self, db, cursor, query] latest in
            guard let self, self.db == db, self.cursor == cursor, self.query == query,
                  latest.keys.contains(where: { $0.id == key.id }) else { return false }
            // A key can expire between SCAN and the metadata request.
            guard let entry = self.meta.value?[key.name] else { return true }
            return entry.ttl != -2 && entry.kind != "none"
        }
    }

    private func clearPage() {
        page.reset()
        meta.reset()
    }

    // INFO has separate ACL permissions. Only recheck the listing if its
    // connection may have gone away since the last successful SCAN.
    func checkConnectionAfterInfoError() {
        guard let error = memory.error, page.value != nil, page.error == nil, !page.loading,
              ["Could not connect to Redis", "Connection reset", "NOAUTH", "WRONGPASS", "LOADING Redis"]
                .contains(where: { error.contains($0) }) else { return }
        clearPage()
        reconnect += 1
    }

    func load(on connection: SSHSession, revision: UUID) async {
        guard !Task.isCancelled else { return }
        diagnosis.reset()
        let script = Result { try Redis.scan(db, cursor: cursor, pattern: query) }
        let database = db
        await page.poll(revision: revision, freshFor: 5) {
            try await RedisPage(connection.inspect("LC_ALL=C.UTF-8 " + script.get()))
        }
        guard !Task.isCancelled else { return }
        if page.error != nil {
            memory.reset()
            keyspace.reset()
            meta.reset()
            await diagnose(on: connection, revision: revision)
            return
        }
        guard let keys = page.value?.keys, !keys.isEmpty else { return }
        await meta.poll { try await RedisMeta.fetch(database, keys: keys, connection: connection) }
    }

    func loadMemory(on connection: SSHSession, revision: UUID) async {
        await memory.poll(every: 10, revision: revision, freshFor: 10) {
            try await RedisMemory(connection.read("LC_ALL=C.UTF-8 redis-cli -e --raw INFO memory"))
        }
    }

    func loadDatabases(on connection: SSHSession, revision: UUID) async {
        await keyspace.poll(revision: revision, freshFor: 10) { try await Redis.counts(connection.read(Redis.info)) }
    }
}
