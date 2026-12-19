import Foundation
import Observation

@MainActor @Observable
final class NginxViewModel {
    let sites = Feed<[NginxSite]>()
    var query = ""
    var creating = false
    var domain = ""
    var busy = false

    func load(on connection: SSHSession, revision: UUID) async {
        await sites.poll(revision: revision, freshFor: 15) { try await NginxSite.parse(connection.read(NginxSite.command)) }
    }

    var filtered: [NginxSite] {
        (sites.value ?? []).filter { query.isEmpty || $0.id.localizedCaseInsensitiveContains(query) }
    }

    func validate(on connection: SSHSession, workspace: Workspace) {
        busy = true
        workspace.runRead(on: connection) { [self] in
            defer { busy = false }
            _ = try await connection.execute(NginxSite.test)
            try Task.checkCancellation()
            workspace.operationResult = tr("Nginx configuration is valid.")
        }
    }

    func open(_ item: NginxSite, on connection: SSHSession, workspace: Workspace) {
        busy = true
        workspace.runRead(on: connection) { [self] in
            defer { busy = false }
            let doc = try await FileStore.perform(connection) { try $0.document(item.path) }
            try Task.checkCancellation()
            workspace.files.editor = DocumentDraft(doc, check: .nginx)
        }
    }

    func create(on connection: SSHSession, workspace: Workspace) {
        guard !busy, workspace.session === connection, !workspace.access.locked else { return }
        let name = domain, path = NginxSite.folder + domain
        busy = true
        Task {
            defer { busy = false }
            do {
                let data = try NginxSite.template(name)
                let doc = try await FileStore.perform(connection) { store in
                    try store.save(path, data: data, expected: nil)
                    return try store.document(path)
                }
                guard workspace.session === connection else { return }
                if workspace.page == .web, workspace.files.editor == nil {
                    workspace.files.editor = DocumentDraft(doc, check: .nginx)
                }
                domain = ""
                creating = false
                workspace.refreshID = UUID()
            } catch { if workspace.session === connection { workspace.error = error.localizedDescription } }
        }
    }
}
