import Foundation

struct SambaDraft: Identifiable {
    let id = UUID()
    let source: SambaShare?
    let machine: Bool
    var name, path: String
    var user = ""
    var readOnly = true
    var hidden = false
    var guest = false
    var everyone = false
    var fruit = false
    var metadata = "stream"
    var recycle = false
    var days = "0"
    var limit = "500G"
    var lists = [String:String]()

    init(share: SambaShare? = nil, path: String = "", machine: Bool = false) {
        source = share
        self.machine = machine
        name = machine ? "Time Machine" : share?.name ?? (path as NSString).lastPathComponent
        self.path = machine ? "/srv/TimeMachine" : share?.path ?? path
        if let share {
            readOnly = share.readOnly
            hidden = share["browseable"] == "no"
            guest = share.guest
            fruit = share.fruit
            metadata = share["fruit:metadata"] == "netatalk" ? "netatalk" : "stream"
            recycle = share.recycle
            days = String(share.days)
            limit = share.limit.isEmpty ? "0" : share.limit
            for field in Self.accessKeys { lists[field] = share[field] }
            everyone = share["valid users"].isEmpty
        }
    }

    static let accessKeys = ["valid users","invalid users","read list","write list"]

    func request(_ data: SambaInventory) throws -> SambaRequest {
        guard name.wholeMatch(of: /[\w .@$-]{1,80}/) != nil, name == name.trimmingCharacters(in: .whitespaces),
              ![".","..","global","globals","homes","printers","print$","admin$","ipc$"].contains(name.lowercased()),
              source != nil || !data.shares.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
            throw Failure(tr("Choose a unique share name without slashes or reserved characters."))
        }
        guard path.hasPrefix("/"), path != "/", !path.hasSuffix("/"), !path.contains("//"),
              path.rangeOfCharacter(from: .controlCharacters.union(CharacterSet(charactersIn: "%\\\""))) == nil,
              !path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else {
            throw Failure(tr("Enter an absolute directory path without variables or relative components."))
        }
        var req = SambaRequest(action: machine ? "machine" : source == nil ? "create" : "update", revision: data.revision, name: name)
        var fields = [String:String]()
        func put(_ key: String, _ value: String) {
            if source?[key] != value { fields[key] = value }
        }
        put("path", path)
        if machine || source?.machine == true {
            guard limit.uppercased().wholeMatch(of: /[1-9][0-9]{0,7}[KMGT]|0/) != nil else {
                throw Failure(tr("Use a size such as 500G or 2T, or 0 for no limit."))
            }
            put("fruit:time machine max size", limit.uppercased())
        }
        if machine {
            guard data.active.contains(user) else { throw Failure(tr("Select an active Samba account.")) }
            req.user = user
            req.fruit = true
            fields["fruit:metadata"] = "stream"
        } else {
            guard everyone || !SambaShare.tokens(lists["valid users"] ?? "").isEmpty else {
                throw Failure(tr("Add a user or group, or explicitly allow all users."))
            }
            put("read only", readOnly ? "yes" : "no")
            put("browseable", hidden ? "no" : "yes")
            put("guest ok", guest ? "yes" : "no")
            for key in Self.accessKeys {
                let value = key == "valid users" && everyone ? "" : lists[key] ?? ""
                if value != (source?[key] ?? "") || (key == "valid users" && source == nil) { fields[key] = value }
            }
            if fruit != (source?.fruit ?? false) { req.fruit = fruit }
            if fruit && (source?.fruit != true || metadata != (source?["fruit:metadata"] == "netatalk" ? "netatalk" : "stream")) {
                fields["fruit:metadata"] = metadata
            }
            guard let count = Int(days), (0...3650).contains(count) else { throw Failure(tr("Enter 0 to 3650 days.")) }
            if recycle != (source?.recycle ?? false) { req.recycle = recycle }
            if req.recycle != nil || (recycle && (count != (source?.days ?? 0) || (count > 0 && fields["path"] != nil))) {
                req.days = recycle ? count : 0
            }
        }
        guard !fields.isEmpty || req.recycle != nil || req.fruit != nil || req.days != nil else {
            throw Failure(tr("No changes to save."))
        }
        req.fields = fields
        return req
    }
}
