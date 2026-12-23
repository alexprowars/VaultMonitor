import Foundation

struct SambaInventory: Decodable, Sendable {
    let revision, guest: String
    var minimum: String? = nil
    var maximum: String? = nil
    let admin, running, mdns: Bool
    let system, groups: [String]
    let users: [SambaUser]?
    var guestGroups: [String]? = nil
    let shares: [SambaShare]
    var serverOptions: [String:String]? = nil
    var settingsEditable: Bool? = nil
    func setting(_ key: String) -> String { serverOptions?[key] ?? "" }
    var active: [String] { (users ?? []).filter { !$0.locked && $0.uid > 0 }.map(\.name) }

    func contains(_ account: SambaUser) -> Bool {
        account.uid > 0 && users?.contains {
            $0.name == account.name && $0.uid == account.uid && $0.locked == account.locked
        } == true
    }

    func contains(_ share: SambaShare, revision expected: String) -> Bool {
        revision == expected && shares.contains { $0.id == share.id && $0.path == share.path }
    }

    func validUsersIssue(_ list: String) -> String? {
        let names = SambaShare.tokens(list)
        guard list.utf8.count <= 4096, names.allSatisfy({ name in
            if name.hasPrefix("@") || name.hasPrefix("+") { return groups.contains(String(name.dropFirst())) }
            return system.contains(name) || users?.contains { $0.name == name } == true || name == guest
        }) else { return tr("Check the system users and groups in valid users. Use @ before a group name.") }
        return nil
    }
}

struct SambaUser: Decodable, Identifiable, Sendable {
    let name: String
    let uid: Int
    let groups: [String]
    let locked: Bool
    var id: String { name }
}

struct SambaShare: Decodable, Identifiable, Sendable, Equatable {
    let name: String
    let options: [String:String]
    let editable: Bool
    let days: Int
    var overrides: [String]? = nil
    var id: String { name }
    subscript(_ key: String) -> String { options[key] ?? "" }
    var path: String { self["path"] }
    var enabled: Bool { self["available"] == "yes" }
    var readOnly: Bool { self["read only"] == "yes" }
    var guest: Bool { self["guest ok"] == "yes" }
    var hidden: Bool { self["browseable"] == "no" || name.hasSuffix("$") }
    var modules: [String] { Self.tokens(self["vfs objects"]) }
    var fruit: Bool { modules.contains("fruit") }
    var machine: Bool { self["fruit:time machine"] == "yes" }
    var recycle: Bool { modules.contains("recycle") }
    var managedBin: Bool { recycle && self["recycle:repository"] == ".recycle/%U" && self["recycle:keeptree"] == "yes" }
    var directory: Bool { path.hasPrefix("/") && !path.contains("%") && self["printable"] != "yes" }
    var limit: String { self["fruit:time machine max size"] }
    var forcedIdentity: String {
        [self["force user"], self["force group"]].filter { !$0.isEmpty }.joined(separator: " · ")
    }
    var identityDetails: String {
        ["force user","force group"].compactMap { self[$0].isEmpty ? nil : $0 + " = " + self[$0] }.joined(separator: " · ")
    }

    func localValue(_ key: String) -> String? {
        (overrides?.contains(key) ?? !self[key].isEmpty) ? self[key] : nil
    }
    static func tokens(_ text: String) -> [String] {
        text.split { $0 == "," || $0.isWhitespace }.map(String.init)
    }

    func access(_ user: SambaUser?, guestName: String, guestGroups: [String] = []) -> SMBAccess {
        if !enabled { return .blocked(tr("This share is disabled.")) }
        if user?.locked == true { return .blocked(tr("The Samba account is locked.")) }
        if user?.uid == -1 { return .blocked(tr("The system account is missing.")) }
        let asGuest = user == nil || self["guest only"] == "yes"
        if asGuest && !guest { return .blocked(tr("Guest access is off.")) }
        let login = asGuest ? guestName : user?.name ?? ""
        let groups = asGuest ? guestGroups : user?.groups ?? []
        let keys = ["valid users","invalid users","read list","write list","admin users"]
        let subjects = keys.flatMap { Self.tokens(self[$0]) }
        if subjects.contains(where: { $0.wholeMatch(of: /[@+]?[a-zA-Z_][a-zA-Z0-9._$-]*/) == nil }) {
            return .unknown
        }
        func matches(_ key: String) -> Bool {
            Self.tokens(self[key]).contains { item in
                if item.hasPrefix("@") || item.hasPrefix("+") { return groups.contains(String(item.dropFirst())) }
                return item == login
            }
        }
        if matches("invalid users") { return .blocked(tr("A user or group matches invalid users.")) }
        if !Self.tokens(self["valid users"]).isEmpty && !matches("valid users") {
            return .blocked(tr("Neither the user nor their groups match valid users."))
        }
        if matches("admin users") { return .unknown }
        if matches("write list") { return .write }
        if readOnly || matches("read list") { return .read }
        return .write
    }
}

enum SMBAccess: Equatable {
    case blocked(String), read, write, unknown
    var title: String {
        switch self {
        case .blocked: tr("Denied")
        case .read: tr("Read only")
        case .write: tr("Read and write")
        case .unknown: tr("Check manually")
        }
    }
}

struct SMBCheck: Decodable, Sendable {
    let identity: String
    let modes: Int
    let directory: Bool
    let user: SambaUser?
    let groups: [String]
    var primaryGroup: String? = nil

    func result(for access: SMBAccess) -> String {
        if case .blocked(let reason) = access { return reason }
        if !directory { return tr("Directory missing or inaccessible to the SSH account.") }
        if modes & 1 == 0 { return tr("The user cannot traverse this directory or one of its parents. Check execute permission and ACLs.") }
        if modes & 4 == 0 { return tr("The filesystem denies directory listing. Check read permission and ACLs.") }
        if access == .unknown { return tr("Review advanced Samba rules manually.") }
        if access == .read { return tr("Samba limits this account to reading. Check read only and read list.") }
        if modes & 2 == 0 { return tr("Samba permits writing, but the filesystem denies it. Check the owner, groups, ACL mask and mount options.") }
        return tr("Samba rules and directory permissions allow reading and writing.")
    }
}

struct SMBACL: Decodable, Sendable {
    let text, revision: String
}

struct SMBDeleted: Decodable, Identifiable, Sendable {
    let file, original, stamp: String
    let size: UInt64
    let modified: Double
    var id: String { file }
}
