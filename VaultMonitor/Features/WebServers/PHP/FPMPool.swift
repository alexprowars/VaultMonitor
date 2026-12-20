import Foundation

struct FPMPool: Decodable, Identifiable, Sendable {
    let name, file, revision: String
    let line: Int
    let fields: [String:String]
    let editable, shared: Bool
    var id: String { "\(file):\(line)" }
    subscript(_ key: String) -> String { fields[key] ?? "" }
}

struct FPMInventory: Decodable, Sendable {
    let version: String
    let pools: [FPMPool]
    let users, groups: [String]

    var folder: String { "/etc/php/\(version)/fpm/pool.d/" }

    func delete(_ pool: FPMPool) throws -> RemoteChange {
        guard pool.editable, pools.contains(where: { $0.id == pool.id && $0.revision == pool.revision }) else {
            throw Failure(tr("The pool file changed. Refresh the list and review the current configuration."))
        }
        let detail = [folder + pool.file, "[\(pool.name)] · " + pool["listen"],
                      pool.shared ? tr("Only this pool section will be removed. Other sections will be kept.")
                                  : tr("The pool configuration file will be removed."),
                      tr("Sites that use this pool may stop responding after you reload PHP-FPM."),
                      tr("The original file will be backed up in /var/backups.")].joined(separator: "\n\n")
        return try FPMRequest(action: "delete", version: version, name: pool.name, file: pool.file, revision: pool.revision)
            .change(title: tr("Delete pool?"), detail: detail)
    }
}

struct FPMRequest: Encodable, Sendable {
    let action, version: String
    var name, file, revision: String?
    var fields: [String:String]?

    func load(on connection: SSHSession) async throws -> FPMInventory {
        guard PHPInstallation.valid(version), action == "list" else { throw Failure(tr("Invalid PHP version.")) }
        let output = try await connection.execute(RemoteTool.python(.fpm), input: JSONEncoder().encode(self))
        let inventory = try JSONDecoder().decode(FPMInventory.self, from: Data(output.utf8))
        guard inventory.version == version else { throw Failure(tr("Invalid PHP version.")) }
        return inventory
    }

    func change(title: String, detail: String) throws -> RemoteChange {
        guard PHPInstallation.valid(version) else { throw Failure(tr("Invalid PHP version.")) }
        let applied = tr("Configuration valid. Reload PHP-FPM to apply the changes.")
        return try RemoteChange(title: title, detail: detail, command: RemoteTool.python(.fpm),
                                destructive: action == "delete", input: JSONEncoder().encode(self),
                                success: applied + (action == "create" ? "" : "\n\n" + tr("Backup file")),
                                showOutput: action != "create", timeout: 45)
    }
}
