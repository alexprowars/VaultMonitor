import Foundation
import Observation

@MainActor @Observable
final class DashboardViewModel {
    let history: DashboardHistory
    var layouts: DashboardLayouts
    var period = ActivityRange.fiveMinutes
    var monitoring = false
    let machines = Feed<DashboardMachines>()
    let agent = Feed<AgentWindow>()

    struct AgentPlan: Equatable {
        let start: Date?
        let powerRevision: UUID?
    }

    struct AgentWindow {
        let start: Date?
        let response: MonitorResponse
        let recent: [MonitorSample]
    }

    var recent: [MonitorSample] {
        guard let window = agent.value, window.start == backfillStart else { return [] }
        return window.recent
    }

    // Keep the request stable while live readings arrive. After a reboot or a long
    // sleep the first reading changes and the previous agent trace no longer applies.
    var backfillStart: Date? {
        guard let last = history.latest, last.hasAgentHistory, let first = history.value?.first else { return nil }
        // The baseline has counters but no rates. Keep the agent's last point until
        // the first actual live rate has reached the left edge.
        if first.hasActivityRates && last.date.timeIntervalSince(first.date) >= ActivityRange.retention { return nil }
        return first.date
    }

    func agentPlan(revision: UUID) -> AgentPlan? {
        guard history.latest?.hasAgentHistory == true else { return nil }
        let power = layouts.current.contains(.power)
        let start = backfillStart
        guard power || (layouts.current.hasCharts && start != nil) else { return nil }
        return AgentPlan(start: start, powerRevision: power ? revision : nil)
    }

    // Both the power sensors and the initial chart history come from one hourly report.
    func pollAgent(_ plan: AgentPlan, on connection: SSHSession, revision: UUID) async {
        guard let first = history.value?.first else { return }
        let power = plan.powerRevision != nil
        if !power, !recent.isEmpty { return }
        let fresh = agent.value?.start == plan.start ? 60 : 0
        await agent.poll(every: power ? 60 : nil, revision: revision, freshFor: fresh) {
            let before = Date.now
            let response = try await MonitorRequest(series: "host", period: .hour).send(connection)
            // Align the agent's clock to the midpoint of the request.
            let midpoint = before.addingTimeInterval(-before.timeIntervalSinceNow / 2)
            let tail = plan.start.flatMap {
                response.history?.tail(before: $0, uptime: first.uptime, received: midpoint)
            }
            return AgentWindow(start: plan.start, response: response, recent: tail ?? [])
        }
    }

    func pollMachines(on connection: SSHSession, revision: UUID) async {
        var request = VMRequest(.inventory)
        request.section = "machines"
        request.readOnly = true
        await machines.poll(every: 10, revision: revision, freshFor: 10) {
            let inventory = try await request.send(connection, as: VMInventory.self)
            return DashboardMachines(inventory, previous: self.machines.value)
        }
    }

    init(history: DashboardHistory = DashboardHistory(), server: UUID? = nil, preferences: UserDefaults = .standard) {
        self.history = history
        layouts = DashboardLayouts(server: server, defaults: preferences)
    }
}
