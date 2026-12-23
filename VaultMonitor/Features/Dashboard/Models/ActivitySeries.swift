import Foundation

enum ActivityRange: Int, CaseIterable, Sendable {
    case minute = 1, fiveMinutes = 5, fifteenMinutes = 15

    var duration: TimeInterval { Double(rawValue * 60) }
    static let retention = fifteenMinutes.duration

    var title: String {
        switch self {
        case .minute: tr("Last minute")
        case .fiveMinutes: tr("Last 5 min")
        case .fifteenMinutes: tr("Last 15 min")
        }
    }
}

/// Clip the combined agent and live traces to the selected time range.
struct ActivitySeries {
    struct Sample: Identifiable {
        var id: Date { date }
        let date: Date
        let primary: Double
        let secondary: Double?

        func interpolated(at date: Date, toward next: Self) -> Self {
            let fraction = date.timeIntervalSince(self.date) / next.date.timeIntervalSince(self.date)
            func value(_ a: Double, _ b: Double) -> Double { a + (b - a) * fraction }
            let other = secondary.flatMap { a in next.secondary.map { value(a, $0) } }
            return Self(date: date, primary: value(primary, next.primary), secondary: other)
        }
    }

    let range: ClosedRange<Date>
    let samples: [Sample]

    init(history: [Reading], recent: [MonitorSample], period: ActivityRange, network: Bool) {
        let end = history.last?.date ?? .now
        let start = end.addingTimeInterval(-period.duration)
        range = start...end
        let first = history.first?.date ?? end
        var previous: Sample?
        var visible: [Sample] = []

        func append(_ date: Date, _ primary: Double?, _ secondary: Double?) {
            guard let primary else { previous = nil; return }
            let point = Sample(date: date, primary: primary, secondary: secondary)
            if date < start { previous = point; return }
            // Never stretch a lone sample back to the axis or bridge a break in collection.
            if visible.isEmpty, date > start, let previous,
               date.timeIntervalSince(previous.date) < MonitorHistory.gapThreshold {
                visible.append(previous.interpolated(at: start, toward: point))
            }
            visible.append(point)
        }

        for point in recent where point.date < first {
            append(point.date, point[network ? .received : .cpu], network ? point[.sent] : nil)
        }
        for reading in history {
            // The very first counter snapshot establishes a baseline, not a missing interval.
            if reading.date == first && !reading.hasActivityRates { continue }
            append(reading.date, network ? reading.download : reading.cpu, network ? reading.upload : nil)
        }
        samples = visible
    }
}
