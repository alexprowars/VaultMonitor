import Foundation

extension Feed where Value == [RepositoryEntry] {
    func loadRepositories(on connection: SSHSession) async {
        await poll { try await RepositoryEntry.fetch(connection) }
    }
}

extension Feed where Value == String {
    func loadDependencies(on connection: SSHSession, package: PackageRow, reverse: Bool) async {
        let command = reverse ? "rdepends" : "depends"
        await poll {
            _ = try Debian.PackageAction.install(package.name).command()
            return try await connection.read("LC_ALL=C apt-cache " + command + " -- " + package.name)
        }
    }
}
