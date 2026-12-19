import Foundation

enum Format {
    static func cores(_ count: Int) -> String { tr("\(count) cores") }

    static func number(_ value: Double, precision: Int = 1) -> String {
        value.formatted(.number.precision(.fractionLength(0...precision)).locale(Localization.shared.selection.locale))
    }

    static func loadAverage(_ text: String) -> String {
        text.split(separator: " ").map { field in
            Double(field).map { number($0, precision: 2) } ?? String(field)
        }.joined(separator: "   ")
    }

    private static func unit(_ index: Int, speed: Bool = false) -> String {
        switch index {
        case 0: speed ? tr("B/s") : tr("B")
        case 1: speed ? tr("KB/s") : tr("KB")
        case 2: speed ? tr("MB/s") : tr("MB")
        case 3: speed ? tr("GB/s") : tr("GB")
        case 4: speed ? tr("TB/s") : tr("TB")
        default: tr("PB")
        }
    }

    private static func scaled(_ amount: Double, speed: Bool) -> String {
        var value = max(0, amount), index = 0
        while value >= 1024 && index < (speed ? 4 : 5) { value /= 1024; index += 1 }
        return number(value) + " " + unit(index, speed: speed)
    }

    static func bytes(_ amount: Double) -> String { scaled(amount, speed: false) }

    static func percent(_ value: Double?) -> String {
        guard let value else { return "—" }
        return number(value) + "%"
    }

    static func elapsed(_ seconds: Double, compact: Bool = false) -> String {
        let mins = Int(min(1e15, max(0, seconds))) / 60
        let days = mins / 1440, hours = mins / 60 % 24
        let space = compact ? "" : " "
        if days > 0 { return "\(days)\(space)\(tr("d")) \(hours)\(space)\(tr("h"))" }
        if hours > 0 { return "\(hours)\(space)\(tr("h")) \(mins % 60)\(space)\(tr("min"))" }
        return mins < 1 ? tr("< 1 min") : "\(mins) \(tr("min"))"
    }

    static func capacity(_ used: Double, _ total: Double) -> String {
        let index = total >= 1_099_511_627_776 ? 4 : total >= 1_073_741_824 ? 3 : 2
        let scale = pow(1024, Double(index))
        return number(used / scale) + " / " + number(total / scale) + " " + unit(index)
    }

    static func rate(_ value: Double?) -> String {
        guard let value else { return "—" }
        return scaled(value, speed: true)
    }

    static func uptime(_ seconds: Double) -> String {
        let total = Int(min(1e15, max(0, seconds))) / 60
        let days = total / 1440, hours = total / 60 % 24, minutes = total % 60
        var parts: [String] = []
        if days > 0 { parts.append(tr("\(days) days")) }
        if hours > 0 { parts.append(tr("\(hours) hours")) }
        if minutes > 0 { parts.append(tr("\(minutes) minutes")) }
        return parts.isEmpty ? tr("< 1 minute") : parts.joined(separator: ", ")
    }

    static func unitState(_ status: String) -> String {
        switch status {
        case "enabled": tr("Enabled")
        case "disabled": tr("Disabled")
        case "static": tr("Static")
        case "masked": tr("Masked")
        case "active": tr("Active timer")
        case "inactive": tr("Inactive timer")
        case "failed": tr("Failed")
        default: status
        }
    }

    static func diskType(_ raw: String) -> String {
        switch raw {
        case "disk": tr("Drive")
        case "part": tr("Partition")
        case "loop": tr("Loop device")
        default: raw
        }
    }
}
