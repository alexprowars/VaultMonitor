import Foundation
import Observation

struct SiteDeletionPreview: Decodable, Sendable {
    let revision: String
    let domains: [String]
    var items: [Item] = []
    var unlink = false

    struct Item: Decodable, Identifiable, Sendable {
        let id, target: String
        var revision, reason, source: String?
        var line: Int?
        var needsDatabase: Bool?

        var sourceLocation: String? {
            guard let source else { return nil }
            return line.map { "\(source):\($0)" } ?? source
        }

        var title: String {
            switch id {
            case "pool": tr("PHP-FPM pool")
            case "auth": tr("Basic Auth password file")
            case "queue": "systemd · " + tr("Queue worker")
            case "scheduler": "systemd · " + tr("Scheduler and timer")
            case "node": "systemd · Node.js"
            case "supervisor": tr("Supervisor group")
            case "database": tr("Database and all tables")
            case "dbUser": tr("Database user")
            case "certificate": tr("SSL certificate, key and renewal settings")
            case "files": tr("Project folder and all files")
            default: id
            }
        }

        var restriction: String? {
            switch reason {
            case "shared": tr("Shared with another site or service.")
            case "custom": tr("Only dedicated pools created by the wizard can be removed here.")
            case "folder": tr("This path is protected or outside the supported project folders.")
            case "linkedRoot": tr("The project path contains a symbolic link.")
            case "missingRoot": tr("The project folder or its public directory is missing.")
            case "mount": tr("There is a mount point at or inside the project folder.")
            case "unsafeRemoval": tr("This server cannot safely delete folders containing symbolic links.")
            case "configScan": tr("Could not check the other Nginx configurations.")
            case "dynamicRoot": tr("A variable in another Nginx root or alias could point to this folder.")
            case "workerCheck": tr("Could not verify a background service linked to this folder.")
            case "folderCheck": tr("Could not check the project path or service configurations.")
            case "protectedLogin": tr("This is a protected or privileged database account.")
            case "sharedLogin": tr("Another site uses this database user.")
            case "unknownLogin": tr("Another site uses this database without a recorded username.")
            case "otherAccess": tr("This account has additional privileges or dependencies.")
            case "dependentLogin": tr("This user depends on a database that cannot be removed here.")
            case "unverified" where id == "dbUser": tr("Could not verify this database user or their privileges.")
            case nil: revision == nil ? tr("Could not verify this resource.") : nil
            default: tr("Could not verify this resource.")
            }
        }

        var worker: Bool { ["queue", "scheduler", "node", "supervisor"].contains(id) }
        var irreversible: Bool { ["database", "dbUser", "certificate", "files"].contains(id) }

        func prerequisite(_ selected: Set<String>) -> String? {
            if needsDatabase == true && !selected.contains("database") {
                return tr("Objects in this database depend on this user. Select the database first.")
            }
            return nil
        }
    }

    var workers: Set<String> { Set(items.filter(\.worker).map(\.id)) }

    func needsConfirmation(_ selected: Set<String>) -> Bool {
        items.contains { $0.irreversible && selected.contains($0.id) }
    }

    func incompleteMessage(_ output: String) -> String? {
        struct Result: Decodable { let incomplete: [String] }
        guard !output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        guard let result = try? JSONDecoder().decode(Result.self, from: Data(output.utf8)) else {
            return tr("Site deleted. Check the selected resources on the server.")
        }
        let details = items.filter { result.incomplete.contains($0.id) }.map { $0.title + " · " + $0.target }
        return ([tr("Site deleted. Cleanup was incomplete. Check these resources on the server.")] + details).joined(separator: "\n")
    }
}

extension NginxSite {
    func deletion(_ preview: SiteDeletionPreview, selected: Set<String> = [], confirmation: String = "") throws -> RemoteChange {
        var request = try deletionRequest(revision: preview.revision)
        let items = preview.items.filter { selected.contains($0.id) }
        var resources = [String:String]()
        for item in items {
            if let message = item.prerequisite(selected) { throw Failure(message) }
            guard let revision = item.revision, !revision.isEmpty, item.restriction == nil, resources[item.id] == nil else {
                throw Failure(tr("A selected resource changed or is now shared. Reopen the deletion preview."))
            }
            resources[item.id] = revision
        }
        guard resources.count == selected.count else {
            throw Failure(tr("A selected resource changed or is now shared. Reopen the deletion preview."))
        }
        if selected.contains("files"), !preview.workers.isSubset(of: selected) {
            throw Failure(tr("Select all linked background services before deleting their project folder."))
        }
        if preview.needsConfirmation(selected) {
            guard confirmation == (preview.domains.first ?? id) else { throw Failure(tr("The confirmation does not match.")) }
            request.confirmation = confirmation
        }
        if !resources.isEmpty { request.cleanup = resources }
        let paths = enabled ? path + "\n" + linkPath : path
        let domains = preview.domains.prefix(3).joined(separator: ", ") + (preview.domains.count > 3 ? "…" : "")
        let extra = items.map { $0.title + " · " + $0.target }.joined(separator: "\n")
        let check = enabled ? tr("After nginx -t, Nginx will reload all pending changes.")
                            : tr("VaultMonitor will run nginx -t without reloading Nginx.")
        let scope = items.isEmpty ? tr("Site files, services, databases and certificates will be kept.")
                                  : tr("Only the selected resources listed above will be removed with the site.")
        let detail = [domains, paths, extra, scope, check].filter { !$0.isEmpty }.joined(separator: "\n\n")
        return try request.change(title: tr("Delete Nginx site “\(id)”?"), detail: detail,
                                  success: enabled ? tr("Site deleted and Nginx reloaded.") : tr("Site configuration deleted."))
    }
}

@MainActor @Observable
final class SiteDeletionModel {
    let preview = Feed<SiteDeletionPreview>()
    private(set) var selected: Set<String> = []
    var confirmation = ""
    var pending: RemoteChange?
    var issue: String?

    func load(_ site: NginxSite, on connection: SSHSession) async {
        selected.removeAll()
        confirmation = ""
        pending = nil
        issue = nil
        await preview.poll { try await site.deletionRequest().read(SiteDeletionPreview.self, on: connection) }
    }

    func restriction(_ item: SiteDeletionPreview.Item) -> String? {
        if let message = item.restriction { return message }
        if item.id == "files", preview.value?.workers.isSubset(of: selected) == false {
            return tr("Select all linked background services before deleting their project folder.")
        }
        return item.prerequisite(selected)
    }

    func select(_ item: SiteDeletionPreview.Item, _ enabled: Bool) {
        guard !enabled || restriction(item) == nil else { return }
        if enabled { selected.insert(item.id) }
        else {
            selected.remove(item.id)
            if item.worker { selected.remove("files") }
            if item.id == "database", let items = preview.value?.items {
                for dependent in items where dependent.needsDatabase == true { selected.remove(dependent.id) }
            }
        }
        confirmation = ""
        pending = nil
        issue = nil
    }

    func review(_ site: NginxSite) {
        guard let plan = preview.value, preview.error == nil, !preview.loading else { return }
        do { pending = try site.deletion(plan, selected: selected, confirmation: confirmation) }
        catch { issue = error.localizedDescription }
    }
}
