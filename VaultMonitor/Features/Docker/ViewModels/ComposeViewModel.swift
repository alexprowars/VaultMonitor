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
        await records.poll(every: 20, revision: revision, freshFor: 20) {
            var projects = try await ComposeProject.parse(connection.read(ComposeProject.list))
            // Compose ls omits projects that have never been started.
            if let saved = try? await ConfigRequest(action: "projects").read([ComposeSource].self, on: connection) {
                for source in saved where !projects.contains(where: { $0.name == source.name }) {
                    var project = source.project
                    project.status = tr("Saved")
                    projects.append(project)
                }
            }
            return projects
        }
    }

    func change(_ action: ComposeProject.Action, for project: ComposeProject, service: String?) throws -> RemoteChange {
        try project.change(action, service: service).requiring { [weak self] in
            guard let self, selected?.id == project.id else { return false }
            guard let service else { return true }
            return services.error == nil && services.value?.contains(service) == true
        }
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
                _ = try project.prefix
                model.files.editor = DocumentDraft(doc, check: .compose(project))
            } catch { if !Task.isCancelled, model.session === connection { model.error = error.localizedDescription } }
        }
    }
}
