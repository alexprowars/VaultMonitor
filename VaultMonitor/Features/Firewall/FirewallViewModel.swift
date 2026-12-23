import Foundation
import Observation

@MainActor @Observable
final class FirewallViewModel {
    let feed = Feed<UFW>()
    var port = ""
    var source = ""
    var proto = "tcp"
    var policy = "allow"
    var adding = false
    var query = ""

    var hasDraft: Bool { adding && (!port.isEmpty || !source.isEmpty || proto != "tcp" || policy != "allow") }

    func clearDraft() {
        adding = false
        port = ""
        source = ""
        proto = "tcp"
        policy = "allow"
    }

    var filtered: [UFW.Rule] {
        (feed.value?.rules ?? []).filter {
            query.isEmpty || [$0.destination, $0.action, $0.source].joined(separator: " ").localizedCaseInsensitiveContains(query)
        }
    }

    func load(on connection: SSHSession, revision: UUID) async {
        await feed.poll(revision: revision, freshFor: 10) { try await UFW(connection.read(UFW.command)) }
    }

    func add(to data: UFW) throws -> RemoteChange {
        try data.add(port: port, proto: proto, action: policy, source: source)
            .requiring(feed) { $0.port == data.port && $0.active == data.active }
    }

    func remove(_ rule: UFW.Rule, in data: UFW) throws -> RemoteChange {
        try data.remove(rule).requiring(feed) { $0 == data }
    }
}
