import Foundation
import Observation

@MainActor @Observable
final class SambaBinViewModel {
    var selected = ""
    var query = ""
    let files = Feed<[SMBDeleted]>()
    private var loadedShare: String?
    private var configuration: String?

    var filtered: [SMBDeleted] {
        (files.value ?? []).filter { query.isEmpty || $0.file.localizedCaseInsensitiveContains(query) }
    }

    func load(_ share: SambaShare, info: SambaInventory, on connection: SSHSession, revision: UUID) async {
        guard !Task.isCancelled else { return }
        if loadedShare != share.name || configuration != info.revision {
            files.reset()
            loadedShare = share.name
            configuration = info.revision
        }
        await files.poll(revision: revision, freshFor: 5) {
            try await SambaRequest(action: "bin", revision: info.revision, name: share.name).read([SMBDeleted].self, on: connection)
        }
    }
}
