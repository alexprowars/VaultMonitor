import Foundation

enum ActivityRange: Int, CaseIterable, Codable, Sendable {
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

enum ActivityMetric: Sendable {
    case cpu, memory, network, disk, iops

    var primary: MonitorField {
        switch self {
        case .cpu: .cpu
        case .memory: .ram
        case .network: .received
        case .disk: .read
        case .iops: .readOps
        }
    }

    var secondary: MonitorField? {
        switch self {
        case .cpu, .memory: nil
        case .network: .sent
        case .disk: .write
        case .iops: .writeOps
        }
    }

    func values(_ reading: Reading) -> (Double?, Double?) {
        switch self {
        case .cpu: (reading.cpu, nil)
        case .memory: (reading.memoryUsed, nil)
        case .network: (reading.download, reading.upload)
        case .disk: (reading.diskRead, reading.diskWrite)
        case .iops: (reading.readOps, reading.writeOps)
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
        let segment: Int
        var isolated = true

        func interpolated(at date: Date, toward next: Self) -> Self {
            let fraction = date.timeIntervalSince(self.date) / next.date.timeIntervalSince(self.date)
            func value(_ a: Double, _ b: Double) -> Double { a + (b - a) * fraction }
            let other = secondary.flatMap { a in next.secondary.map { value(a, $0) } }
            return Self(date: date, primary: value(primary, next.primary), secondary: other, segment: segment)
        }
    }

    let range: ClosedRange<Date>
    let samples: [Sample]

    init(history: [Reading], recent: [MonitorSample], period: ActivityRange, metric: ActivityMetric) {
        let end = history.last?.date ?? .now
        let start = end.addingTimeInterval(-period.duration)
        range = start...end
        let first = history.first?.date ?? end
        var previous: Sample?
        var visible: [Sample] = []
        var segment = 0

        func append(_ date: Date, _ primary: Double?, _ secondary: Double?) {
            guard let primary else { previous = nil; return }
            let continuous = previous.map { date.timeIntervalSince($0.date) < MonitorHistory.gapThreshold } ?? false
            if !continuous { segment += 1 }
            var point = Sample(date: date, primary: primary, secondary: secondary, segment: segment)
            defer { previous = point }
            guard date >= start else { return }
            // Never stretch a lone sample back to the axis or bridge a break in collection.
            if visible.isEmpty, date > start, let previous, continuous {
                visible.append(previous.interpolated(at: start, toward: point))
            }
            if visible.last?.segment == segment {
                visible[visible.count - 1].isolated = false
                point.isolated = false
            }
            visible.append(point)
        }

        for point in recent where point.date < first {
            append(point.date, point[metric.primary], metric.secondary.flatMap { point[$0] })
        }
        for reading in history {
            // The very first counter snapshot establishes a baseline, not a missing interval.
            let values = metric.values(reading)
            if values.0 == nil && reading.date == first && !reading.hasActivityRates { continue }
            append(reading.date, values.0, values.1)
        }
        samples = visible
    }
}
