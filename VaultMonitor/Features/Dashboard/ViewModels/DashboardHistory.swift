import Foundation

/// One feed per session supplies the dashboard, services and menu bar.
typealias DashboardHistory = Feed<[Reading]>

extension Feed where Value == [Reading] {
    var latest: Reading? { error == nil ? value?.last : nil }

    func monitor(on connection: SSHSession, every interval: Int) async {
        await poll(every: interval) {
            let text = try await connection.execute(Debian.snapshot)
            let sample = try Reading(text, previous: value?.last)
            try Task.checkCancellation()
            let start = sample.date.addingTimeInterval(-300)
            return (value ?? []).suffix(300).filter { $0.date >= start } + [sample]
        }
    }
}
