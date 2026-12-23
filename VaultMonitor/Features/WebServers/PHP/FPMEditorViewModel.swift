import Foundation
import Observation

@MainActor @Observable
final class FPMEditorViewModel: Identifiable {
    let inventory: FPMInventory
    let source: FPMPool?
    var section = 0
    var name: String
    var values: [String:String]
    var tcp: Bool
    var issue: String?
    private var unixAddress: String
    private var tcpAddress: String

    private static let dynamic = ["pm.start_servers":"2", "pm.min_spare_servers":"1", "pm.max_spare_servers":"3"]
    private static let socket = ["listen.owner":"www-data", "listen.group":"www-data", "listen.mode":"0660"]

    init(inventory: FPMInventory, source: FPMPool? = nil) {
        self.inventory = inventory
        self.source = source
        name = source?.name ?? ""
        let address = source?["listen"] ?? ""
        let isSocket = address.isEmpty || address.hasPrefix("/")
        tcp = !isSocket
        unixAddress = isSocket ? address : ""
        tcpAddress = isSocket ? "127.0.0.1:9000" : address
        if let source {
            values = source.fields
        } else {
            values = ["user":"www-data", "group":"www-data", "pm":"dynamic", "pm.max_children":"5", "pm.max_requests":"0"]
                .merging(Self.dynamic) { first, _ in first }.merging(Self.socket) { first, _ in first }
        }
    }

    var file: String { source?.file ?? (name.isEmpty ? "…" : name) + ".conf" }
    var defaultSocket: String { "/run/php/php\(inventory.version)-fpm-\(name.isEmpty ? "…" : name).sock" }
    var address: String {
        get { tcp ? tcpAddress : unixAddress }
        set {
            if tcp { tcpAddress = newValue } else { unixAddress = newValue }
        }
    }
    var listener: String {
        !tcp && address.isEmpty && source?["listen"].hasPrefix("/") != true ? defaultSocket : address
    }
    var mode: String {
        get { values["pm"] ?? "" }
        set {
            values["pm"] = newValue
            if newValue == "dynamic" {
                for (key, value) in Self.dynamic where values[key] == nil { values[key] = value }
            } else if newValue == "ondemand" && values["pm.process_idle_timeout"] == nil {
                values["pm.process_idle_timeout"] = "10s"
            }
        }
    }

    // Only send edits to visible settings. Preserve custom directives and
    // mode-specific settings left in the file by the administrator.
    var changes: [String:String] {
        let before = source?.fields ?? [:]
        var after = values
        after["listen"] = listener
        if tcp { for key in Self.socket.keys { after[key] = nil } }
        else { after["listen.allowed_clients"] = nil }
        if mode != "dynamic" { for key in Self.dynamic.keys { after[key] = nil } }
        if mode != "ondemand" { after["pm.process_idle_timeout"] = nil }
        return after.filter { (before[$0.key] ?? "") != $0.value }
    }

    var warning: String? { validation?.message }

    var validation: FormIssue<String>? {
        if let source, !source.editable { return FormIssue("name", tr("Open this configuration in the file editor. The pool cannot be modified individually.")) }
        if source == nil {
            if name.isEmpty { return FormIssue("name", tr("Enter a pool name.")) }
            if name.wholeMatch(of: /[a-zA-Z0-9_][a-zA-Z0-9_.-]{0,249}/) == nil || name.lowercased() == "global" {
                return FormIssue("name", tr("Use letters, numbers, underscores, dots or hyphens in the pool name."))
            }
            if inventory.pools.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame || $0.file == file }) {
                return FormIssue("name", tr("A pool or configuration file with this name already exists."))
            }
        }
        let edits = changes
        if source == nil || edits["user"] != nil {
            guard let user = values["user"], !user.isEmpty, user != "root" else {
                return FormIssue("user", tr("Check the system user and group. Pool workers cannot run as root."))
            }
        }
        for key in ["user", "group", "listen.owner", "listen.group"] {
            if let value = edits[key], !value.isEmpty,
               value.wholeMatch(of: /[a-zA-Z_][a-zA-Z0-9_.-]{0,62}\$?/) == nil {
                return FormIssue(key, tr("Check the system user and group. Pool workers cannot run as root."))
            }
        }
        if tcp && address.isEmpty {
            return FormIssue("listen", tr("Enter a TCP address with a port from 1 to 65535."))
        }
        if let address = edits["listen"] {
            if inventory.pools.contains(where: { $0.id != source?.id && $0["listen"] == address }) {
                return FormIssue("listen", tr("Another pool already uses this socket or address."))
            }
            if tcp {
                guard address.wholeMatch(of: /(?:(?:[a-zA-Z0-9.-]+|\[[0-9a-fA-F:]+\]):)?[0-9]{1,5}/) != nil,
                      let port = address.split(separator: ":").last.flatMap({ Int($0) }), (1...65535).contains(port) else {
                    return FormIssue("listen", tr("Enter a TCP address with a port from 1 to 65535."))
                }
            } else if !address.hasPrefix("/") || address.hasSuffix("/") || address.utf8.count > 107 {
                return FormIssue("listen", tr("Enter an absolute socket path of up to 107 bytes."))
            }
        }
        if let permission = edits["listen.mode"], !permission.isEmpty, permission.wholeMatch(of: /0?[0-7]{3}/) == nil {
            return FormIssue("listen.mode", tr("Enter socket permissions such as 0660."))
        }
        if edits.keys.contains(where: { $0 == "pm" || $0.hasPrefix("pm.") }) {
            guard let max = Int(values["pm.max_children"] ?? ""), max > 0 else { return FormIssue("pm.max_children", tr("pm.max_children must be positive.")) }
            if mode == "dynamic" {
                let start = values["pm.start_servers"] ?? ""
                guard let low = Int(values["pm.min_spare_servers"] ?? ""), let high = Int(values["pm.max_spare_servers"] ?? ""),
                      0 < low, low <= high, high <= max,
                      start.isEmpty || (low...high).contains(Int(start) ?? -1) else {
                    return FormIssue("pm.min_spare_servers", tr("Use 1 ≤ minimum spare ≤ start ≤ maximum spare ≤ max children."))
                }
            }
        }
        for (key, value) in edits where !value.isEmpty {
            if value.rangeOfCharacter(from: .controlCharacters.union(CharacterSet(charactersIn: ";#=\"\\"))) != nil {
                return FormIssue(key, tr("Use a single value without extra configuration directives."))
            }
            if key == "pm.max_requests" || key == "php_admin_value[max_execution_time]" {
                if value.wholeMatch(of: /[0-9]{1,10}/) == nil { return FormIssue(key, tr("Use a nonnegative integer.") + " · " + key) }
            } else if key.hasSuffix("timeout") {
                if value.wholeMatch(of: /[0-9]{1,9}[smhd]?/) == nil { return FormIssue(key, tr("Enter a duration such as 10s, 2m or 0.")) }
            } else if key.hasPrefix("php_admin_value[") && !(key == "php_admin_value[memory_limit]" && value == "-1") {
                if value.wholeMatch(of: /[0-9]{1,9}[kKmMgG]?/) == nil { return FormIssue(key, tr("Use a size such as 128M or 1G.")) }
            }
        }
        return nil
    }

    func change() throws -> RemoteChange {
        if let warning { throw Failure(warning) }
        let edits = changes
        guard !edits.isEmpty else { throw Failure(tr("No changes to save.")) }
        var lines = [inventory.folder + file, "[\(name)]"]
        for key in edits.keys.sorted() {
            let old = source?[key] ?? "", new = edits[key] ?? ""
            lines.append(key + " = " + (old.isEmpty ? "" : old + " → ") + (new.isEmpty ? "—" : new))
        }
        lines.append("\n" + tr("PHP-FPM will test the configuration on save. Reload the service separately to apply it."))
        let request = FPMRequest(action: source == nil ? "create" : "update", version: inventory.version,
                                 name: name, file: source?.file, revision: source?.revision, fields: edits)
        return try request.change(title: source == nil ? tr("Create pool?") : tr("Save pool settings?"),
                                  detail: lines.joined(separator: "\n"))
    }
}
