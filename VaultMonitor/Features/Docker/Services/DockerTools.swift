import Foundation

struct ContainerFile: Identifiable, Codable, Sendable {
    let name, kind, mode: String
    let size: UInt64
    var id: String { name }
    var folder: Bool { kind == "directory" }
    var file: Bool { kind == "file" }
}

struct DockerCandidate: Codable, Identifiable, Hashable, Sendable {
    let kind, key, name, stamp: String
    let bytes: UInt64?
    var id: String { kind + ":" + key }
    var section: DockerSection {
        switch kind {
        case "image": .images
        case "volume": .volumes
        case "network": .networks
        default: .containers
        }
    }
}

enum DockerTools {
    static func run<T: Decodable & Sendable>(_ session: SSHSession, action: String, container: String = "",
                                             path: String = "/", as: T.Type) async throws -> T {
        if action != "scan" && action != "topology" {
            try Debian.validateContainer(container)
            guard path.hasPrefix("/"), !path.contains("\0"), !path.split(separator: "/").contains("..") else {
                throw Failure(tr("Invalid path."))
            }
        }
        let data = try JSONEncoder().encode(["action": action, "id": container, "path": path])
        let output = try await session.execute(RemoteTool.python(.docker), timeout: 150, input: data)
        return try JSONDecoder().decode(T.self, from: Data(output.utf8))
    }
    static func estimate(_ rows: [DockerCandidate]) -> String {
        let amount = Format.bytes(rows.reduce(0.0) { $0 + Double($1.bytes ?? 0) })
        return rows.contains(where: { $0.bytes == nil }) ? amount + " + ?" : amount
    }
    static func cleanup(_ rows: [DockerCandidate]) throws -> RemoteChange {
        struct Request: Encodable { let action = "cleanup"; let items: [DockerCandidate] }
        guard !rows.isEmpty, Set(rows.map(\.id)).count == rows.count else { throw Failure(tr("Select resources to remove.")) }
        let names = rows.prefix(6).map { $0.section.title + " · " + $0.name }.joined(separator: "\n")
        let warning = rows.contains { $0.kind == "volume" } ? "\n" + tr("All data in the selected volumes will be permanently deleted.") : ""
        return try RemoteChange(title: tr("Delete selected Docker resources?"),
                            detail: tr("Estimated space") + "  " + estimate(rows) + "\n" + names + (rows.count > 6 ? "\n…" : "") + warning,
                            command: RemoteTool.python(.docker), destructive: true,
                            input: JSONEncoder().encode(Request(items: rows)), success: tr("Selected resources removed."), timeout: 600)
    }
}
