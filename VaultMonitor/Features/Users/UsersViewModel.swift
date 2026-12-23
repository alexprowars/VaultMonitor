import Foundation
import Observation

@MainActor @Observable
final class UsersViewModel {
    let records = Feed<Accounts>()
    var groups = false
    var query = ""
    var groupName = ""
    var creatingGroup = false
    var includeSystem = true

    private func matches(_ parts: [String]) -> Bool {
        query.isEmpty || parts.contains { $0.localizedCaseInsensitiveContains(query) }
    }

    func inspect(_ original: UserRecord) -> Inspection {
        .details(original.id, "person", recordID: original.id) { [weak records] in
            guard let records, records.error == nil, let data = records.value,
                  let user = data.users.first(where: { $0.id == original.id && $0.uid == original.uid }) else {
                return [(tr("Status"), records?.error ?? tr("Unavailable"))]
            }
            return [(tr("Name"), user.fullName), ("UID", String(user.uid)), ("GID", String(user.gid)),
                    (tr("Directory"), user.home), (tr("Shell"), user.shell),
                    (tr("Groups"), data.memberships(user).map(\.id).joined(separator: ", "))]
        }
    }

    func inspect(_ original: GroupRecord) -> Inspection {
        .details(original.id, "person.2", recordID: original.id) { [weak records] in
            guard let records, records.error == nil, let data = records.value,
                  let group = data.groups.first(where: { $0.id == original.id && $0.gid == original.gid }) else {
                return [(tr("Status"), records?.error ?? tr("Unavailable"))]
            }
            return [("GID", String(group.gid)), (tr("Members"), data.members(group).joined(separator: ", "))]
        }
    }

    func createUser(_ draft: UserDraft) throws -> RemoteChange {
        guard let data = records.value, records.error == nil else { throw Failure(tr("Unavailable")) }
        let name = draft.name
        return try draft.change(in: data).requiring(records) { latest in
            !latest.users.contains { $0.id == name }
        }
    }

    func change(_ action: Accounts.Action, name: String, in original: Accounts) throws -> RemoteChange {
        let change = try action.change(name: name, in: original)
        // Names can be reused after deletion. Bind the operation to the
        // original numeric identities as well as the current permissions.
        let uid = original.users.first { $0.id == name }?.uid
        let target: String
        switch action {
        case .join(let group), .leave(let group): target = group
        default: target = name
        }
        let gid = original.groups.first { $0.id == target }?.gid
        return change.requiring(records) { latest in
            guard (try? action.change(name: name, in: latest)) != nil else { return false }
            switch action {
            case .createGroup: return true
            case .deleteUser: return latest.users.contains { $0.id == name && $0.uid == uid }
            case .deleteGroup: return latest.groups.contains { $0.id == name && $0.gid == gid }
            case .join, .leave:
                return latest.users.contains { $0.id == name && $0.uid == uid } &&
                    latest.groups.contains { $0.id == target && $0.gid == gid }
            }
        }
    }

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
