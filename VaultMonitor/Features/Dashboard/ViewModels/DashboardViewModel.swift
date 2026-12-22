import Foundation
import Observation

@MainActor @Observable
final class DashboardViewModel {
    let history: DashboardHistory
    var minutes = 5
    var monitoring = false
    private(set) var recent: [MonitorSample] = []

    func fillRecent(on connection: SSHSession) async {
        guard history.latest?.hasAgentHistory == true else { recent = []; return }
        guard recent.isEmpty, let first = history.value?.first, first.date.timeIntervalSinceNow > -300 else { return }
        // The dashboard uses Mac timestamps, the agent uses the server clock.
        // Only add the uninterrupted tail from this boot, before SSH began.
        let before = Date.now
        let response = try? await MonitorRequest(series: "host", period: .hour).send(connection)
        guard !Task.isCancelled, let data = response?.history else { return }
        let midpoint = before.addingTimeInterval(-before.timeIntervalSinceNow / 2)
        recent = data.tail(before: first.date, uptime: first.uptime, received: midpoint)
    }

    init(history: DashboardHistory = DashboardHistory()) {
        self.history = history
    }
}
