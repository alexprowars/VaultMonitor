import Foundation

extension Feed where Value == ContainerResources {
    func monitor(on connection: SSHSession, item: ContainerRow) async {
        await poll(every: 10) {
            try await DockerTools.run(connection,action: "resources", container: item.id, as: ContainerResources.self)
        }
    }
}

extension Feed where Value == [DockerNode] {
    func loadTopology(on connection: SSHSession) async {
        await poll { try await DockerTools.run(connection,action: "topology", as: [DockerNode].self) }
    }
}

extension Feed where Value == [DockerCandidate] {
    func scan(on connection: SSHSession) async {
        await poll { try await DockerTools.run(connection, action: "scan", as: [DockerCandidate].self) }
    }
}

extension Feed where Value == String {
    func preview(on connection: SSHSession, item: ContainerRow, file: String) async {
        await poll { try await DockerTools.run(connection, action: "read", container: item.id, path: file, as: String.self) }
    }
}

extension Feed where Value == [ContainerFile] {
    func loadDirectory(on connection: SSHSession, item: ContainerRow, path: String) async {
        await poll {
            let rows = try await DockerTools.run(connection, action: "list", container: item.id, path: path, as: [ContainerFile].self)
            return rows.sorted { $0.folder == $1.folder ? $0.name.localizedStandardCompare($1.name) == .orderedAscending : $0.folder }
        }
    }
}
