import Foundation
import Observation

@MainActor @Observable
final class DashboardViewModel {
    let history: DashboardHistory
    var period = ActivityRange.fiveMinutes
    var monitoring = false
    private(set) var recent: [MonitorSample] = []
    @ObservationIgnored private var loadedFor: Date?

    // Keep the request stable while live readings arrive. After a reboot or a long
    // sleep the first reading changes and the previous agent trace no longer applies.
    var backfillStart: Date? {
        guard let last = history.latest, last.hasAgentHistory, let first = history.value?.first else { return nil }
        // The baseline has counters but no rates. Keep the agent's last point until
        // the first actual live rate has reached the left edge.
        if first.hasActivityRates && last.date.timeIntervalSince(first.date) >= ActivityRange.retention { return nil }
        return first.date
    }

    func fillRecent(on connection: SSHSession) async {
        guard let start = backfillStart, let first = history.value?.first else {
            recent = []
            loadedFor = nil
            return
        }
        guard loadedFor != start else { return }
        recent = []
        // The dashboard uses Mac timestamps, the agent uses the server clock.
        // Only add the uninterrupted tail from this boot, before SSH began.
        let before = Date.now
        let response = try? await MonitorRequest(series: "host", period: .hour).send(connection)
        guard !Task.isCancelled, backfillStart == start, let data = response?.history else { return }
        let midpoint = before.addingTimeInterval(-before.timeIntervalSinceNow / 2)
        recent = data.tail(before: start, uptime: first.uptime, received: midpoint)
        loadedFor = recent.isEmpty ? nil : start
    }

    init(history: DashboardHistory = DashboardHistory()) {
        self.history = history
    }
}
