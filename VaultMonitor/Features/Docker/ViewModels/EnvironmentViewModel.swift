import Foundation
import Observation

@MainActor @Observable
final class EnvironmentViewModel {
    var rows = [EnvironmentField]()
    var loaded = false
    var original = [String]()
    var pending: RemoteChange?
    var source: DocumentDraft?
    var busy = false
    var error: String?
    var issue: EnvironmentField.Issue?

    func prepare(_ deployment: ContainerDeployment) {
        error = nil
        issue = nil
        do { pending = try deployment.change(environment: rows) }
        catch let invalid as EnvironmentField.Issue { issue = invalid }
        catch { self.error = error.localizedDescription }
    }

    func revalidate() {
        issue = issue?.rechecked { _ = try EnvironmentField.serialize(rows) }
    }

    func open(_ path: String, in project: ComposeProject, on connection: SSHSession, workspace model: Workspace) {
        busy = true
        model.runRead(on: connection) { [self] in
            defer { busy = false }
            do {
                let doc = try await FileStore.perform(connection) { store in
                    do { return try store.document(path) }
                    catch CocoaError.fileNoSuchFile where path.hasSuffix("/.env") {
                        return OpenDocument(path: path, original: Data(), remote: true, isNew: true)
                    }
                }
                guard !Task.isCancelled, model.session === connection, !model.access.locked else { return }
                _ = try project.prefix
                source = DocumentDraft(doc, check: .compose(project))
            } catch { self.error = error.localizedDescription }
        }
    }

    func load(_ deployment: ContainerDeployment, on connection: SSHSession) async {
        busy = true
        defer { busy = false }
        do {
            let output = try await connection.inspect(ContainerDeployment.environment(deployment.item.id))
            try Task.checkCancellation()
            rows = try EnvironmentField.parse(output)
            original = rows.map { $0.key + "=" + $0.value }
            loaded = true
        } catch { self.error = error.localizedDescription }

    }

    var changed: Bool { original != rows.map { $0.key + "=" + $0.value } }
}
