import Foundation
import Observation

@MainActor @Observable
final class UsersViewModel {
    let records = Feed<Accounts>()
    var groups = false
    var query = ""
    var name = ""
    var creating = false
    var includeSystem = true

    private func matches(_ parts: [String]) -> Bool {
        query.isEmpty || parts.contains { $0.localizedCaseInsensitiveContains(query) }
    }

    init(groups: Bool = false) { self.groups = groups }

    var visibleGroups: [GroupRecord] {
        (records.value?.groups ?? []).filter {
            (includeSystem || $0.regular) && matches([$0.id, String($0.gid)] + $0.members)
        }
    }

    var visibleUsers: [UserRecord] {
        (records.value?.users ?? []).filter {
            (includeSystem || $0.regular) && matches([$0.id, $0.fullName, String($0.uid)])
        }
    }

    func load(on connection: SSHSession, revision: UUID) async {
        await records.poll(revision: revision, freshFor: 15) { try await Accounts(connection.read(Accounts.command)) }
    }
}
