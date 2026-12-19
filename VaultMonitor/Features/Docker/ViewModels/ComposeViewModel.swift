import Foundation
import Observation

@MainActor @Observable
final class ComposeViewModel {
    let records = Feed<[ComposeProject]>()
    var selected: ComposeProject?
    var name = ""
    var path = ""
    let services = Feed<[String]>()
    var busy = false

    func loadProjects(on connection: SSHSession, revision: UUID) async {
        await records.poll(every: 20, revision: revision, freshFor: 20) { try await ComposeProject.parse(connection.read(ComposeProject.list)) }
    }

    func loadServices(_ project: ComposeProject, on connection: SSHSession, revision: UUID) async {
        await services.poll(revision: revision, freshFor: 10) {
            let output = try await connection.execute(project.prefix + " config --services")
            return output.split(whereSeparator: \.isNewline).map(String.init)
        }
    }

    func edit(_ file: String, _ project: ComposeProject, allowNew: Bool, on connection: SSHSession, workspace model: Workspace) {
        busy = true
        model.runRead(on: connection) { [self] in
            defer { busy = false }
            do {
                let doc = try await FileStore.perform(connection) { store in
                    do { return try store.document(file) }
                    catch CocoaError.fileNoSuchFile where allowNew {
                        return OpenDocument(path: file, original: Data(), remote: true, isNew: true)
                    }
                }
                guard !Task.isCancelled, model.session === connection, !model.access.locked else { return }
                model.files.editor = try DocumentDraft(doc, check: .compose(project.validate))
            } catch { if !Task.isCancelled, model.session === connection { model.error = error.localizedDescription } }
        }
    }
}
