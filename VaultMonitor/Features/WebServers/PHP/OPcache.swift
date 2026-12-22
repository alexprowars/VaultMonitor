import Foundation
import Observation

struct PHPDestination: Codable, Hashable, Identifiable, Sendable {
    let version, name, endpoint: String
    let live: Bool?
    var id: String { version + "|" + name + "|" + endpoint }
    var title: String { "PHP " + version + " · " + name }
}

struct OPcacheSnapshot: Decodable, Sendable {
    let enabled: Bool
    var used, free, wasted, ratio: Double?
    var scripts, keys, capacity, hits, misses: Int?
    var full, pending: Bool?
}

struct OPcacheRequest: Encodable, Sendable {
    let action, version, pool, endpoint: String
    init(_ target: PHPDestination, reset: Bool = false) {
        action = reset ? "reset" : "status"
        version = target.version
        pool = target.name
        endpoint = target.endpoint
    }

    func reset() throws -> RemoteChange {
        guard action == "reset", PHPInstallation.valid(version) else { throw Failure(tr("Invalid PHP version.")) }
        return try RemoteChange(title: tr("Reset OPcache?"),
            detail: "PHP " + version + " · " + pool + "\n" + endpoint + "\n\n" +
                tr("This clears the shared bytecode cache for all pools of this PHP-FPM instance. Scripts will be compiled again."),
            command: RemoteTool.python(.opcache), destructive: true, input: JSONEncoder().encode(self),
            success: tr("PHP-FPM accepted the OPcache reset."))
    }
}

@MainActor @Observable
final class OPcacheModel {
    let snapshot = Feed<OPcacheSnapshot>()
    var selected = ""
    var endpoints = Feed<[PHPDestination]>()
    private var current = ""

    func select(_ pool: PHPDestination) {
        if current != pool.version {
            endpoints.reset()
            current = pool.version
        }
        selected = pool.id
    }

    func loadTargets(_ version: String, on connection: SSHSession, revision: UUID) async {
        if current != version {
            endpoints.reset()
            selected = ""
            current = version
        }
        await endpoints.poll(revision: revision, freshFor: 15) {
            let input = try JSONEncoder().encode(["action":"targets", "version": version])
            let output = try await connection.execute(RemoteTool.python(.opcache), input: input)
            return try JSONDecoder().decode([PHPDestination].self, from: Data(output.utf8))
        }
    }

    func monitor(_ destination: PHPDestination, on connection: SSHSession, revision: UUID) async {
        guard !Task.isCancelled else { return }
        snapshot.reset()
        await snapshot.poll(every: 10, revision: revision) {
            let input = try JSONEncoder().encode(OPcacheRequest(destination))
            let output = try await connection.execute(RemoteTool.python(.opcache), input: input)
            return try JSONDecoder().decode(OPcacheSnapshot.self, from: Data(output.utf8))
        }
    }
}
