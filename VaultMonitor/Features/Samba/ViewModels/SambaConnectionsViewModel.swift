import Foundation
import Observation

@MainActor @Observable
final class SambaConnectionsViewModel {
    private struct Request: Encodable {
        let action = "connections"
        let paths: [String:String]
    }

    let feed = Feed<[SMBConnection]>()
    var query = ""

    var visible: [SMBConnection] {
        let rows = feed.value ?? []
        guard !query.isEmpty else { return rows }
        return rows.filter { row in
            ([row.user, row.share, row.endpoint, row.dialect] + row.files)
                .contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    func monitor(on connection: SSHSession, info: SambaInventory, revision: UUID) async {
        let paths = Dictionary(info.shares.filter(\.directory).map { ($0.name, $0.path) }, uniquingKeysWith: { first, _ in first })
        await feed.poll(every: 5, revision: revision, freshFor: 2) {
            let input = try JSONEncoder().encode(Request(paths: paths))
            let output = try await connection.execute(RemoteTool.python(.sambaStatus), input: input)
            return try JSONDecoder().decode([SMBConnection].self, from: Data(output.utf8))
        }
    }
}
