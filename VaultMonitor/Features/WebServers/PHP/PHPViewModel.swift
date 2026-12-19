import Foundation
import Observation

@MainActor @Observable
final class PHPViewModel {
    let versions = Feed<[PHPInstallation]>()
    var query = ""
    var selected = ""
    var opening = false
    var package = ""

    func load(on connection: SSHSession, revision: UUID) async {
        await versions.poll(revision: revision, freshFor: 20) { try await PHPInstallation.parse(connection.read(PHPInstallation.command)) }
    }

    func open(_ name: String, _ version: PHPInstallation, on connection: SSHSession, workspace model: Workspace) {
        let path = "/etc/php/\(version.id)/fpm/" + name
        opening = true
        model.runRead(on: connection) { [self] in
            defer { opening = false }
            do {
                let doc = try await FileStore.perform(connection) { try $0.document(path) }
                guard !Task.isCancelled, model.session === connection, !model.access.locked else { return }
                model.files.editor = DocumentDraft(doc, check: .fpm(version.test))
            } catch { if !Task.isCancelled, model.session === connection { model.error = error.localizedDescription } }
        }
    }

    func packageJob() throws -> PackageJob {
        guard package.wholeMatch(of: /php(?:[0-9]{1,2}\.[0-9]{1,2})?-[a-z0-9][a-z0-9-]*/) != nil else {
            throw Failure(tr("Enter a PHP package such as php8.4-fpm or php8.4-curl."))
        }
        let action = Debian.PackageAction.install(package)
        return try PackageJob(title: action.title, command: action.command())
    }

    func modules(in version: PHPInstallation) -> [PHPInstallation.Module] {
        version.modules.filter { query.isEmpty || $0.id.localizedCaseInsensitiveContains(query) }
    }
}
