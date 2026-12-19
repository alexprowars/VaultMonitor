import Foundation

extension ContainerRow {
    var stateTitle: String {
        switch state {
        case "running": tr("Running")
        case "restarting": tr("Restarting")
        case "created": tr("Created")
        case "paused": tr("Paused")
        case "exited": tr("Exited")
        case "removing": tr("Removing")
        case "dead": tr("Dead")
        default: state.capitalized
        }
    }

    /// Docker's CLI supplies an English relative time. Preserve any unrecognized
    /// status (including error details) verbatim.
    var uptimeTitle: String {
        guard state == "running" else { return "—" }
        let text = status.replacingOccurrences(of: "Up ", with: "").components(separatedBy: " (").first ?? status
        if text == "About a minute" { return tr("About a minute") }
        if text == "About an hour" { return tr("About an hour") }
        if text == "Less than a second" { return tr("Less than a second") }
        let parts = text.split(separator: " ")
        guard parts.count == 2, let count = Int(parts[0]), count >= 0 else { return text }
        switch parts[1] {
        case "second", "seconds": return tr("\(count) seconds")
        case "minute", "minutes": return tr("\(count) minutes")
        case "hour", "hours": return tr("\(count) hours")
        case "day", "days": return tr("\(count) days")
        case "week", "weeks": return tr("\(count) weeks")
        case "month", "months": return tr("\(count) months")
        case "year", "years": return tr("\(count) years")
        default: return text
        }
    }

    var statusTitle: String {
        guard state == "running" else { return status }
        let health: String
        if status.hasSuffix("(healthy)") { health = " · " + tr("Healthy") }
        else if status.hasSuffix("(unhealthy)") { health = " · " + tr("Unhealthy") }
        else if status.hasSuffix("(health: starting)") { health = " · " + tr("Starting") }
        else { health = "" }
        return tr("Up \(uptimeTitle)") + health
    }
}
