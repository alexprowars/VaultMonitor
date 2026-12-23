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

    func change(_ job: CronJob, in original: Crontab, deleting: Bool = false) throws -> RemoteChange {
        try original.change(job, deleting: deleting).requiring(schedule) { [text = original.text] in $0.text == text }
    }

    func change(_ action: TimerRecord.Action, for timer: TimerRecord) throws -> RemoteChange {
        try timer.change(action).requiring(units) { rows in
            guard let current = rows.first(where: { $0.id == timer.id }), current.service == timer.service else { return false }
            switch action {
            case .start: return current.state == timer.state && current.state != "active"
            case .stop: return current.state == "active"
            case .enable: return current.enabled == "disabled"
            case .disable: return current.enabled == "enabled"
            }
        }
    }

    func schedule(_ expression: String?, for timer: TimerRecord) throws -> RemoteChange {
        try timer.schedule(expression).requiring(units) { rows in
            guard let current = rows.first(where: { $0.id == timer.id }) else { return false }
            return current.service == timer.service && current.calendar == timer.calendar && current.managed == timer.managed
        }
    }

    func loadTimers(on connection: SSHSession, revision: UUID) async {
        await units.poll(every: 20, revision: revision, freshFor: 20) { try await TimerRecord.parse(connection.read(TimerRecord.command)) }
    }

    func loadSchedule(on connection: SSHSession, revision: UUID) async {
        await schedule.poll(revision: revision, freshFor: 8) { try await Crontab.read(on: connection) }
    }
}
