import Foundation
import Observation

@MainActor @Observable
final class PHPViewModel {
    let versions = Feed<[PHPInstallation]>()
    let pools = Feed<FPMInventory>()
    let opcache = OPcacheModel()
    var section = 0
    var poolQuery = ""
    private var poolVersion = ""
    var query = ""
    var selected = ""
    var opening = false
    var package = ""

    func load(on connection: SSHSession, revision: UUID) async {
        await versions.poll(revision: revision, freshFor: 20) { try await PHPInstallation.parse(connection.read(PHPInstallation.command)) }
    }

    func loadPools(_ version: PHPInstallation, on connection: SSHSession, revision: UUID) async {
        guard !Task.isCancelled, version.fpm else { return }
        if poolVersion != version.id {
            pools.reset()
            poolVersion = version.id
        }
        await pools.poll(revision: revision, freshFor: 15) {
            try await FPMRequest(action: "list", version: version.id).load(on: connection)
        }
    }

    func visiblePools(in inventory: FPMInventory) -> [FPMPool] {
        inventory.pools.filter { pool in
            poolQuery.isEmpty || [pool.name, pool.file, pool["user"], pool["group"], pool["listen"], pool["pm"]]
                .contains { $0.localizedCaseInsensitiveContains(poolQuery) }
        }
    }

    func open(_ name: String, _ version: PHPInstallation, on connection: SSHSession, workspace model: Workspace) {
        let cli = name == "cli/php.ini"
        guard PHPInstallation.valid(version.id), cli ? version.hasCLI : version.fpm,
              cli || name == "php.ini" || name == "php-fpm.conf" || version.pools.contains(where: { "pool.d/" + $0 == name }) else {
            model.error = tr("Invalid path.")
            return
        }
        let path = "/etc/php/\(version.id)/" + (cli ? name : "fpm/" + name)
        opening = true
        model.runRead(on: connection) { [self] in
            defer { opening = false }
            do {
                let doc = try await FileStore.perform(connection) { store in
                    let parent = FilePath.parent(path)
                    guard try store.canonicalFolder(parent) == parent else { throw Failure(tr("Invalid path.")) }
                    return try store.document(path)
                }
                guard !Task.isCancelled, model.session === connection, !model.access.locked else { return }
                model.files.editor = DocumentDraft(doc, check: cli ? .cli : .fpm)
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
