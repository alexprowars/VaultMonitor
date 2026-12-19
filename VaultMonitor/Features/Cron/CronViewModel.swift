import Foundation
import Observation

@MainActor @Observable
final class CronViewModel {
    var timers = false
    var query = ""
    let schedule = Feed<Crontab>()
    let units = Feed<[TimerRecord]>()

    private func matches(_ text: String) -> Bool { query.isEmpty || text.localizedCaseInsensitiveContains(query) }

    var visibleTimers: [TimerRecord] {
        (units.value ?? []).filter { matches($0.id + " " + $0.service) }
    }
    var visibleJobs: [CronJob] {
        (schedule.value?.jobs ?? []).filter { matches($0.schedule + " " + $0.command) }
    }

    func loadTimers(on connection: SSHSession, revision: UUID) async {
        await units.poll(every: 20, revision: revision, freshFor: 20) { try await TimerRecord.parse(connection.read(TimerRecord.command)) }
    }

    func loadSchedule(on connection: SSHSession, revision: UUID) async {
        await schedule.poll(revision: revision, freshFor: 8) { try await Crontab.read(on: connection) }
    }
}
