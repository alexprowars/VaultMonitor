import Foundation

extension ContainerRow {
    var isRunning: Bool { state == "running" }
    var stateTitle: String { displayStatus.text }
    var displayStatus: StatusPresentation {
        switch state {
        case "running": .init(tr("Running"), .active)
        case "restarting": .init(tr("Restarting"), .pending)
        case "created": .init(tr("Created"), .inactive)
        case "paused": .init(tr("Paused"), .paused)
        case "exited": .init(tr("Exited"), .inactive)
        case "removing": .init(tr("Removing"), .pending)
        case "dead": .init(tr("Dead"), .failure)
        default: .init(state.capitalized, .unknown)
        }
    }

    var healthStatus: StatusPresentation? {
        health.isEmpty ? nil : .containerHealth(health)
    }

    /// Docker's CLI supplies an English relative time. Preserve any unrecognized
    /// status (including error details) verbatim.
    var uptimeTitle: String {
        guard isRunning else { return "—" }
        let text = status.replacingOccurrences(of: "Up ", with: "").components(separatedBy: " (").first ?? status
        return Self.duration(text) ?? text
    }

    private static func duration(_ text: String) -> String? {
        if text == "About a minute" { return tr("About a minute") }
        if text == "About an hour" { return tr("About an hour") }
        if text == "Less than a second" { return tr("Less than a second") }
        let parts = text.split(separator: " ")
        guard parts.count == 2, let count = Int(parts[0]), count >= 0 else { return nil }
        switch parts[1] {
        case "second", "seconds": return tr("\(count) seconds")
        case "minute", "minutes": return tr("\(count) minutes")
        case "hour", "hours": return tr("\(count) hours")
        case "day", "days": return tr("\(count) days")
        case "week", "weeks": return tr("\(count) weeks")
        case "month", "months": return tr("\(count) months")
        case "year", "years": return tr("\(count) years")
        default: return nil
        }
    }

    var exitInfo: (code: String, title: String)? {
        guard state == "exited", let match = status.wholeMatch(of: /Exited \(([0-9]+)\)(?: (.+) ago)?/) else { return nil }
        let code = tr("Exit code") + " " + match.1
        guard let raw = match.2 else { return (code, code) }
        guard let duration = Self.duration(String(raw)) else { return nil }
        return (code, code + " · " + tr("\(duration) ago"))
    }

    var runtimeTitle: String {
        isRunning ? tr("Up \(uptimeTitle)") : exitInfo?.title ?? status
    }

    var statusTitle: String {
        guard isRunning else { return status }
        return runtimeTitle + (healthStatus.map { " · " + $0.text } ?? "")
    }
}

extension StatusPresentation {
    static func containerHealth(_ status: String) -> Self {
        switch status {
        case "healthy": .init(tr("Healthy"), .healthy)
        case "unhealthy": .init(tr("Health check failed"), .failure)
        case "starting": .init(tr("Starting"), .pending)
        case "": .init(tr("No health check"), .unknown)
        default: .init(tr("Unknown"), .unknown)
        }
    }
}
