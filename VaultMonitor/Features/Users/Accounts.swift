import Foundation

struct UserRecord: Identifiable, Sendable {
    let id: String
    let uid, gid: Int
    let fullName, home, shell: String
    var regular: Bool { (1000..<65534).contains(uid) }
}

struct GroupRecord: Identifiable, Sendable {
    let id: String
    let gid: Int
    let members: [String]
    var regular: Bool { (1000..<65534).contains(gid) }
}

struct Accounts: Sendable {
    let login: String
    let users: [UserRecord]
    let groups: [GroupRecord]

    static let command = #"""
    export LC_ALL=C
    id -un || exit 1
    getent passwd | cut -d: -f1,3-7
    printf '%s\n' '---groups---'
    getent group | cut -d: -f1,3,4
    """#

    init(_ text: String) throws {
        let sections = text.components(separatedBy: "---groups---\n")
        let records = sections[0].split(separator: "\n")
        guard sections.count == 2, let current = records.first else { throw Failure(tr("Could not read the account list.")) }
        login = String(current)
        users = records.dropFirst().compactMap { row -> UserRecord? in
            let f = row.components(separatedBy: ":")
            guard f.count == 6, let uid = Int(f[1]), let gid = Int(f[2]) else { return nil }
            return UserRecord(id: f[0], uid: uid, gid: gid, fullName: f[3], home: f[4], shell: f[5])
        }.sorted { ($0.regular ? 0 : 1, $0.id) < ($1.regular ? 0 : 1, $1.id) }
        groups = sections[1].split(separator: "\n").compactMap { row -> GroupRecord? in
            let f = row.components(separatedBy: ":")
            guard f.count == 3, let gid = Int(f[1]) else { return nil }
            return GroupRecord(id: f[0], gid: gid, members: f[2].split(separator: ",").map(String.init))
        }.sorted { ($0.regular ? 0 : 1, $0.id) < ($1.regular ? 0 : 1, $1.id) }
        guard !users.isEmpty, !groups.isEmpty else { throw Failure(tr("Check that getent passwd and getent group are available.")) }
    }

    func memberships(_ user: UserRecord) -> [GroupRecord] {
        groups.filter { $0.gid == user.gid || $0.members.contains(user.id) }
    }

    func members(_ group: GroupRecord) -> [String] {
        Set(group.members + users.filter { $0.gid == group.gid }.map(\.id)).sorted()
    }

    enum Action {
        case createUser, createGroup, deleteUser, deleteGroup, join(String), leave(String)

        func change(name: String, in records: Accounts) throws -> RemoteChange {
            func check(_ input: String) throws {
                guard input.wholeMatch(of: /[a-z_][a-z0-9_-]{0,31}/) != nil else {
                    throw Failure(tr("Start with a lowercase Latin letter or _. Use up to 32 lowercase letters, digits, underscores or hyphens."))
                }
            }
            try check(name)
            let user = records.users.first { $0.id == name }
            let group = records.groups.first { $0.id == name }
            switch self {
            case .createUser:
                guard user == nil else { throw Failure(tr("This user already exists.")) }
                return RemoteChange(title: tr("Create user \(name)?"),
                                    detail: tr("A home directory will be created. Password login will remain disabled."),
                                    command: "/usr/sbin/useradd -m -s /bin/bash -- \(name)")
            case .createGroup:
                guard group == nil else { throw Failure(tr("This group already exists.")) }
                return RemoteChange(title: tr("Create group \(name)?"), detail: tr("A local group will be created."),
                                    command: "/usr/sbin/groupadd -- \(name)")
            case .deleteUser:
                guard user?.regular == true, name != records.login else { throw Failure(tr("You cannot delete the current account or a system account.")) }
                return RemoteChange(title: tr("Delete user \(name)?"), detail: tr("The home directory will be kept. This account will no longer be able to sign in."),
                                    command: "/usr/sbin/userdel -- \(name)", destructive: true)
            case .deleteGroup:
                guard let group, group.regular, records.members(group).isEmpty else { throw Failure(tr("You can only delete empty, non-system groups.")) }
                return RemoteChange(title: tr("Delete group \(name)?"), detail: tr("Files will retain the numeric GID \(String(group.gid))."),
                                    command: "/usr/sbin/groupdel -- \(name)", destructive: true)
            case .join(let target), .leave(let target):
                try check(target)
                guard let user, user.regular, let destination = records.groups.first(where: { $0.id == target }),
                      destination.gid != user.gid else { throw Failure(tr("You cannot change a primary group or a system account.")) }
                let adding: Bool
                if case .join = self { adding = true } else { adding = false }
                guard adding != destination.members.contains(name) else { throw Failure(tr("Group membership has changed. Refresh the list.")) }
                return RemoteChange(title: adding ? tr("Add \(name) to group \(target)?") : tr("Remove \(name) from group \(target)?"),
                                    detail: tr("The new permissions will take effect at the next login."),
                                    command: "/usr/bin/gpasswd \(adding ? "-a" : "-d") \(name) \(target)", destructive: !adding)
            }
        }
    }
}
