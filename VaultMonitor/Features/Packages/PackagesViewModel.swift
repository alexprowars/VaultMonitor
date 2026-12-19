import Foundation
import Observation

@MainActor @Observable
final class PackagesViewModel {
    let records = Feed<[PackageRow]>()
    var query = ""
    var updates = false
    var selection: String?
    var packageName = ""

    var filtered: [PackageRow] {
        (records.value ?? []).filter {
            (!updates || $0.update != nil) && (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query))
        }
    }

    func load(on connection: SSHSession, revision: UUID) async {
        await records.poll(revision: revision, freshFor: 45) { try await PackageRow.load(from: connection) }
    }

    func job(_ action: Debian.PackageAction) throws -> PackageJob {
        try PackageJob(title: action.title, command: action.command())
    }
}
