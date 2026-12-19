import Foundation

struct ComposeProject: Identifiable, Sendable {
    let name: String
    let files: [String]
    var status = ""
    var directory: String?
    var id: String { name + "|" + files.joined(separator: ",") }
    var folder: String { directory ?? FilePath.parent(files.first ?? "") }
    static let list = "docker compose ls --all --format json"

    static func parse(_ raw: String) throws -> [Self] {
        let objects = try JSONDecoder().decode([[String: String]].self, from: Data(raw.utf8))
        return objects.compactMap { row in
            guard let name = row["Name"], let paths = row["ConfigFiles"] else { return nil }
            let files = paths.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            return Self(name: name, files: files, status: row["Status"] ?? "")
        }
    }

    var prefix: String {
        get throws {
            guard name.wholeMatch(of: /[a-z0-9][a-z0-9_-]{0,127}/) != nil,
                  !files.isEmpty, files.count <= 30, (files + [folder]).allSatisfy({
                      $0.hasPrefix("/") && !$0.contains("\0") && !$0.contains("\n") && !$0.contains("\r")
                  }) else { throw Failure(tr("Use a valid Compose project name and absolute configuration paths.")) }
            let fileArgs = files.map { "-f " + RemoteTool.quoted($0) }.joined(separator: " ")
            return "cd \(RemoteTool.quoted(folder)) && docker compose --project-directory \(RemoteTool.quoted(folder)) -p \(name) \(fileArgs)"
        }
    }
    var validate: String { get throws { try prefix + " config --quiet" } }

    enum Action: String {
        case up, stop, restart, pull, update, check
        var title: String {
            switch self {
            case .up: tr("Start / apply")
            case .stop: tr("Stop")
            case .restart: tr("Restart")
            case .pull: tr("Pull images")
            case .update: tr("Update")
            case .check: tr("Test configuration")
            }
        }
    }
    func change(_ action: Action, service: String? = nil) throws -> RemoteChange {
        if let service, service.wholeMatch(of: /[a-zA-Z0-9_][a-zA-Z0-9_.-]{0,199}/) == nil {
            throw Failure(tr("Invalid service name."))
        }
        let suffix = service.map { " " + $0 } ?? ""
        let base = try prefix
        let args: String
        switch action {
        case .up: args = "up -d"
        case .stop: args = "stop"
        case .restart: args = "restart"
        case .pull: args = "pull"
        case .update: args = "up -d --pull always --wait --wait-timeout 120" + (service == nil ? "" : " --no-deps")
        case .check: args = ""
        }
        let command = try validate + (args.isEmpty ? "" : " && " + base + " " + args + suffix)
        let detail = files.joined(separator: "\n") + ([Action.update,.up].contains(action) ? "\n" + tr("Compose may recreate containers using the current project configuration.") : "")
        return RemoteChange(title: action.title + " · " + name + suffix + "?", detail: detail, command: command,
                            destructive: [.restart,.stop,.update,.up].contains(action),
                            success: action == .check ? tr("Compose configuration is valid.") : tr("Compose operation completed."), timeout: 900)
    }
}
