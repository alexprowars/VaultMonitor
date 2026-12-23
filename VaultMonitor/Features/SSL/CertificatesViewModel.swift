import Foundation
import Observation

@MainActor @Observable
final class CertificatesViewModel {
    let feed = Feed<[Certificate]>()
    var query = ""
    var creating = false
    var domains = ""
    var email = ""

    var hasDraft: Bool { creating && (!domains.isEmpty || !email.isEmpty) }

    func clearDraft() {
        creating = false
        domains = ""
        email = ""
    }

    var filtered: [Certificate] {
        (feed.value ?? []).filter { query.isEmpty || ($0.domains + " " + $0.id).localizedCaseInsensitiveContains(query) }
    }

    func load(on connection: SSHSession, revision: UUID) async {
        await feed.poll(revision: revision, freshFor: 30) { try await Certificate.parse(connection.read(Certificate.command, timeout: 60)) }
    }

    func issue(accepted: Bool) throws -> RemoteChange {
        try Certificate.issue(domains, email: email, accepted: accepted)
    }
}
