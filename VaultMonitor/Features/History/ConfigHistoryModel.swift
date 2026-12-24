import Foundation
import Observation

struct ConfigVersion: Decodable, Identifiable, Sendable {
    let id, path, kind: String
    let time: TimeInterval
    let size: Int

    var title: String {
        switch kind {
        case "cli": "PHP CLI"
        case "fpm": "PHP-FPM"
        case "compose": "Docker Compose"
        case "mysql": "MySQL"
        case "mariadb": "MariaDB"
        default: kind.capitalized
        }
    }

    struct Preview: Decodable, Sendable {
        let text, kind: String
        let previous: String?
        let project: ComposeSource?
    }

    @MainActor func draft(_ preview: Preview) throws -> DocumentDraft {
        let check: ConfigurationCheck
        if let source = preview.project, kind == "compose" {
            _ = try source.project.prefix
            check = .compose(source.project)
        } else if ["mysql", "mariadb"].contains(kind),
                  ["/etc/mysql/\(kind).conf.d/", "/etc/mysql/conf.d/"].contains(where: {
                      path == $0 + "custom.cnf" || path == $0 + "z-vaultmonitor.cnf"
                  }) {
            check = kind == "mysql" ? .mysql : .mariadb
        } else if let known = ConfigurationCheck.inferred(path) { check = known }
        else { throw Failure(tr("Invalid path.")) }
        guard preview.kind == kind, check.kind == kind else { throw Failure(tr("Invalid path.")) }
        let doc = OpenDocument(path: path, original: Data((preview.previous ?? "").utf8), remote: true,
                               isNew: preview.previous == nil)
        let draft = DocumentDraft(doc, check: check, version: id)
        draft.text = preview.text
        guard draft.dirty || doc.isNew else { throw Failure(tr("This file already matches the selected version.")) }
        draft.reviewChanges()
        return draft
    }
}

@MainActor @Observable
final class ConfigHistoryModel {
    let versions = Feed<[ConfigVersion]>()
    var query = ""
    var opening = false
    var visible: [ConfigVersion] {
        (versions.value ?? []).filter { query.isEmpty || ($0.path + " " + $0.title).localizedCaseInsensitiveContains(query) }
    }

    func load(on connection: SSHSession, revision: UUID) async {
        await versions.poll(revision: revision, freshFor: 10) {
            try await ConfigRequest(action: "list").read([ConfigVersion].self, on: connection)
        }
    }

    func review(_ version: ConfigVersion, on connection: SSHSession, workspace model: Workspace) {
        opening = true
        model.runRead(on: connection) { [self] in
            defer { opening = false }
            let request = ConfigRequest(action: "preview", path: version.path, id: version.id)
            let preview = try await request.read(ConfigVersion.Preview.self, on: connection)
            try Task.checkCancellation()
            guard model.session === connection, !model.access.locked else { return }
            model.files.editor = try version.draft(preview)
        }
    }
}
