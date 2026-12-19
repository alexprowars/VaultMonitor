import Foundation
import Observation

@MainActor @Observable
final class SecurityViewModel {
    var section = 0
    var filter = 0
    var query = ""
    var jail = "" {
        didSet { if oldValue != jail { bans.reset() } }
    }
    let logins = Feed<[SSHLogin]>()
    let jails = Feed<[String]>()
    let bans = Feed<Fail2Ban>()

    func loadHistory(on connection: SSHSession, revision: UUID) async {
        await logins.poll(every: 20, revision: revision, freshFor: 20) { try await SSHLogin.parse(connection.read(SSHLogin.command)) }
    }

    func loadJails(on connection: SSHSession, revision: UUID) async {
        await jails.poll(revision: revision, freshFor: 10) { try await Fail2Ban.jails(connection.read(Fail2Ban.command)) }
        if !Task.isCancelled, let list = jails.value, !list.contains(jail) { jail = list.first ?? "" }
    }

    func loadBans(on connection: SSHSession, revision: UUID) async {
        let name = jail
        guard !name.isEmpty else { return }
        await bans.poll(every: 15, revision: revision, freshFor: 15) {
            try await Fail2Ban(connection.read(Fail2Ban.status(name)))
        }
    }

    var visibleLogins: [SSHLogin] {
        (logins.value ?? []).filter { (filter == 0 || $0.accepted == (filter == 1)) && $0.entry.matches(query) }
    }

    var visibleBans: [BanAddress] {
        (bans.value?.blocked ?? []).filter { query.isEmpty || $0.id.localizedCaseInsensitiveContains(query) }
    }
}
