import Foundation

struct SambaDraft: Identifiable, Equatable {
    enum Input: Sendable { case name, path, user, limit, allowed, forceUser, forceGroup, days }
    typealias Issue = FormIssue<Input>

    func tab(for field: Input) -> Int {
        switch field {
        case .forceUser, .forceGroup: 1
        case .days: 2
        case .limit: machine ? 0 : 2
        default: 0
        }
    }

    var additionalRules: Int {
        ["read list", "write list"].reduce(0) { $0 + SambaShare.tokens(lists[$1] ?? "").count }
    }

    enum AccessMode { case inherit, list, everyone }
    let id = UUID()
    let source: SambaShare?
    let machine: Bool
    var name, path: String
    var user = ""
    var readOnly = true
    var hidden = false
    var guest = false
    var accessMode = AccessMode.list
    var fruit = true
    // nil inherits the server directive. An empty value explicitly cancels it.
    var forceUser: String?
    var forceGroup: String?
    var metadata = "stream"
    var recycle = false
    var days = "0"
    var limit = "500G"
    var lists = [String:String]()

    init(share: SambaShare? = nil, path: String = "", machine: Bool = false, serverUsers: String = "") {
        source = share
        self.machine = machine
        name = machine ? "Time Machine" : share?.name ?? (path as NSString).lastPathComponent
        self.path = machine ? "/srv/TimeMachine" : share?.path ?? path
        if let share {
            forceUser = share.localValue("force user")
            forceGroup = share.localValue("force group")
            readOnly = share.readOnly
            hidden = share["browseable"] == "no"
            guest = share.guest
            fruit = share.fruit
            metadata = share["fruit:metadata"] == "netatalk" ? "netatalk" : "stream"
            recycle = share.recycle
            days = String(share.days)
            limit = share.limit.isEmpty ? "0" : share.limit
            for field in Self.accessKeys { lists[field] = share[field] }
            if share.localValue("valid users") == nil { accessMode = .inherit }
            else if share["valid users"].isEmpty { accessMode = .everyone }
        } else if !serverUsers.isEmpty {
            lists["valid users"] = serverUsers
            accessMode = .inherit
        }
    }

    static let accessKeys = ["valid users","invalid users","read list","write list"]

    func request(_ data: SambaInventory) throws -> SambaRequest {
        guard name.wholeMatch(of: /[\w .@$-]{1,80}/) != nil, name == name.trimmingCharacters(in: .whitespaces),
              ![".","..","global","globals","homes","printers","print$","admin$","ipc$"].contains(name.lowercased()),
              source != nil || !data.shares.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
            throw Issue(.name, tr("Choose a unique share name without slashes or reserved characters."))
        }
        guard path.hasPrefix("/"), path != "/", !path.hasSuffix("/"), !path.contains("//"),
              path.rangeOfCharacter(from: .controlCharacters.union(CharacterSet(charactersIn: "%\\\""))) == nil,
              !path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else {
            throw Issue(.path, tr("Enter an absolute directory path without variables or relative components."))
        }
        var req = SambaRequest(action: machine ? "machine" : source == nil ? "create" : "update", revision: data.revision, name: name)
        var fields = [String:String]()
        func put(_ key: String, _ value: String) {
            if source?[key] != value { fields[key] = value }
        }
        put("path", path)
        if machine || source?.machine == true {
            guard limit.uppercased().wholeMatch(of: /[1-9][0-9]{0,7}[KMGT]|0/) != nil else {
                throw Issue(.limit, tr("Use a size such as 500G or 2T, or 0 for no limit."))
            }
            put("fruit:time machine max size", limit.uppercased())
        }
        if machine {
            guard data.active.contains(user) else { throw Issue(.user, tr("Select an active Samba account.")) }
            req.user = user
            req.fruit = true
            fields["fruit:metadata"] = "stream"
        } else {
            let allowed = SambaShare.tokens(lists["valid users"] ?? "")
            guard accessMode != .list || !allowed.isEmpty else {
                throw Issue(.allowed, tr("Add a user or group, or explicitly allow all users."))
            }
            if source?.readOnly != readOnly { fields["read only"] = readOnly ? "yes" : "no" }
            if source.map({ $0["browseable"] == "no" }) != hidden { fields["browseable"] = hidden ? "no" : "yes" }
            if source?.guest != guest { fields["guest ok"] = guest ? "yes" : "no" }
            let local = source?.localValue("valid users")
            if accessMode == .inherit {
                if local != nil { req.inherit = ["valid users"] }
            } else {
                let value = accessMode == .everyone ? "" : allowed.joined(separator: " ")
                if local == nil || SambaShare.tokens(local ?? "").joined(separator: " ") != value {
                    if let issue = data.validUsersIssue(value) { throw Issue(.allowed, issue) }
                    fields["valid users"] = value
                }
            }
            for key in Self.accessKeys where key != "valid users" {
                let value = lists[key] ?? ""
                if value != (source?[key] ?? "") { fields[key] = value }
            }
            for (key, value) in [("force user",forceUser), ("force group",forceGroup)] where value != source?.localValue(key) {
                guard let value else {
                    req.inherit = (req.inherit ?? []) + [key]
                    continue
                }
                if !value.isEmpty {
                    let isUser = key == "force user"
                    let name = !isUser && value.hasPrefix("+") ? String(value.dropFirst()) : value
                    guard name != "root", name.wholeMatch(of: /[a-zA-Z_][a-zA-Z0-9._-]{0,62}\$?/) != nil,
                          (isUser ? data.system : data.groups).contains(name) else {
                        throw Issue(isUser ? .forceUser : .forceGroup, tr("Choose an existing system user or group without root privileges."))
                    }
                }
                fields[key] = value
            }
            let inheritedFruit = SambaShare.tokens(data.setting("vfs objects")).contains("fruit")
            if fruit != (source?.fruit ?? inheritedFruit) || (source == nil && fruit) { req.fruit = fruit }
            if fruit && (source?.fruit != true || metadata != (source?["fruit:metadata"] == "netatalk" ? "netatalk" : "stream")) {
                fields["fruit:metadata"] = metadata
            }
            guard let count = recycle ? Int(days) : 0, (0...3650).contains(count) else { throw Issue(.days, tr("Enter 0 to 3650 days.")) }
            if recycle != (source?.recycle ?? false) { req.recycle = recycle }
            if req.recycle != nil || (recycle && (count != (source?.days ?? 0) || (count > 0 && fields["path"] != nil))) {
                req.days = recycle ? count : 0
            }
        }
        guard !fields.isEmpty || req.inherit != nil || req.recycle != nil || req.fruit != nil || req.days != nil else {
            throw Failure(tr("No changes to save."))
        }
        req.fields = fields
        return req
    }
}
