import Foundation
import Observation

@MainActor @Observable
final class NginxViewModel {
    let inventory = Feed<NginxInventory>()
    var query = ""
    var creating = false
    var domain = ""
    var folder = ""
    var busy = false

    var hasDraft: Bool { creating && (!domain.isEmpty || !folder.isEmpty) }

    func clearDraft() {
        creating = false
        domain = ""
        folder = ""
    }

    func load(on connection: SSHSession, revision: UUID) async {
        await inventory.poll(revision: revision, freshFor: 15) { try await NginxInventory(connection.read(NginxInventory.command)) }
    }

    var folders: [String] { inventory.value?.folders ?? [] }

    var filtered: [NginxSite] {
        let sites = inventory.value?.sites ?? []
        let terms = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard !terms.isEmpty else { return sites }
        return sites.filter { site in
            let name = site.id.lowercased(), link = site.link.lowercased()
            return terms.allSatisfy { term in
                name.contains(term) || link.contains(term) ||
                (term.contains("/") && ((NginxSite.folder + name).contains(term) || (NginxSite.enabledFolder + link).contains(term)))
            }
        }
    }

    var draft: NginxSite {
        NginxSite(id: folder.isEmpty ? domain : folder + "/" + domain, state: .disabled)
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
            let doc = try await FileStore.perform(connection) { store in
                try store.document(item.checkedPath(in: store))
            }
            try Task.checkCancellation()
            workspace.files.editor = DocumentDraft(doc, check: .nginx)
        }
    }

    func create(on connection: SSHSession, workspace: Workspace) {
        guard !busy, workspace.session === connection, !workspace.access.locked else { return }
        let name = domain, site = draft
        busy = true
        Task {
            defer { busy = false }
            do {
                let data = try NginxSite.template(name)
                let doc = try await FileStore.perform(connection) { store in
                    let path = try site.checkedPath(in: store)
                    try store.save(path, data: data, expected: nil)
                    return try store.document(path)
                }
                guard workspace.session === connection else { return }
                if workspace.page == .web, workspace.files.editor == nil {
                    workspace.files.editor = DocumentDraft(doc, check: .nginx)
                }
                clearDraft()
                workspace.refreshID = UUID()
            } catch { if workspace.session === connection { workspace.error = error.localizedDescription } }
        }
    }
}
