import Foundation

/// One feed per session supplies the dashboard, services and menu bar.
typealias DashboardHistory = Feed<[Reading]>

extension Feed where Value == [Reading] {
    var latest: Reading? { error == nil ? value?.last : nil }

    // The mini charts and the separate monitoring view still show five minutes.
    var live: [Reading] {
        guard let value, let last = value.last else { return [] }
        let start = last.date.addingTimeInterval(-MonitorPeriod.live.duration)
        guard let prior = value.lastIndex(where: { $0.date < start }) else { return value }
        return Array(value[(prior + 1)...])
    }

    func monitor(on connection: SSHSession, every interval: Int) async {
        await poll(every: interval) {
            let text = try await connection.execute(Debian.snapshot)
            let sample = try Reading(text, previous: value?.last)
            try Task.checkCancellation()
            return Self.window(value ?? [], adding: sample)
        }
    }

    static func window(_ readings: [Reading], adding sample: Reading) -> [Reading] {
        let start = sample.date.addingTimeInterval(-ActivityRange.retention)
        guard let last = readings.last, last.date >= start, last.date < sample.date,
              last.uptime < sample.uptime else { return [sample] }
        let recent = readings.suffix(Int(ActivityRange.retention))
        // Keep one preceding observation for the same boundary calculation as agent history.
        let first = recent.lastIndex { $0.date <= start } ?? recent.startIndex
        var result = Array(recent[first...])
        result.append(sample)
        return result
    }
}
