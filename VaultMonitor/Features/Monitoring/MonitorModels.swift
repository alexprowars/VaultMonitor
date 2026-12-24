import Foundation

enum MonitorPeriod: Int, CaseIterable, Identifiable, Sendable {
    case live = 0, hour = 1, day = 24, week = 168, month = 720
    var id: Int { rawValue }
    var duration: TimeInterval { self == .live ? 300 : Double(rawValue) * 3600 }
    var refresh: Int {
        switch self {
        case .live, .hour: 15
        case .day: 60
        case .week, .month: 180
        }
    }
    var title: String {
        switch self {
        case .live: tr("Now")
        case .hour: tr("1 hour")
        case .day: tr("24 hours")
        case .week: tr("7 days")
        case .month: tr("30 days")
        }
    }
}

// Matches the positional, nullable fields sent by Agent/metrics.go.
enum MonitorField: Int, CaseIterable, Sendable {
    case cpu, ram, capacity, read, write, received, sent, readOps, writeOps, temperature, watts

    var title: String {
        switch self {
        case .cpu: "CPU"
        case .ram: "RAM"
        case .capacity: tr("Capacity")
        case .read, .readOps: tr("Read")
        case .write, .writeOps: tr("Write")
        case .received: tr("Download")
        case .sent: tr("Upload")
        case .temperature: tr("Temperature")
        case .watts: tr("Power draw")
        }
    }

    func formatted(_ amount: Double?) -> String {
        guard let amount else { return "—" }
        switch self {
        case .cpu: return Format.percent(amount)
        case .temperature: return Format.number(amount) + " °C"
        case .watts: return Format.number(amount) + " W"
        case .ram, .capacity: return Format.bytes(amount)
        case .readOps, .writeOps: return Format.number(amount) + " IOPS"
        default: return Format.rate(amount)
        }
    }
}

struct MonitorSample: Decodable, Identifiable, Sendable {
    let time, segment: Int64
    let values: [Double?]
    var id: Int64 { time }
    var date: Date { Date(timeIntervalSince1970: Double(time) / 1000) }

    init(date: Date, segment: Int64 = 0, values: [Double?]) {
        time = Int64(date.timeIntervalSince1970 * 1000)
        self.segment = segment
        self.values = values
    }

    init(_ reading: Reading) {
        self.init(date: reading.date, values: [
            reading.cpu, reading.memoryUsed, reading.memoryTotal, reading.diskRead, reading.diskWrite,
            reading.download, reading.upload, reading.readOps, reading.writeOps
        ])
    }

    subscript(_ field: MonitorField) -> Double? {
        guard values.indices.contains(field.rawValue), let n = values[field.rawValue],
              n.isFinite, n >= (field == .temperature ? -50 : 0), n <= 1e24 else { return nil }
        return n
    }
}

struct MonitorHistory: Decodable, Sendable {
    // Separate optional fields keep the v1.1 wire format and legacy VM rows valid.
    var sensors: [SensorTrace]?
    var traffic: NetworkVolume?
    var truncated: Bool?
    let now, step: Int64
    let points: [MonitorSample]
    var end: Date { Date(timeIntervalSince1970: Double(now) / 1000) }

    // The host's hourly trace has minute summaries. Allow two steps plus timestamp jitter.
    static let gapThreshold: TimeInterval = 121

    func tail(before first: Date, uptime: Double, received: Date) -> [MonitorSample] {
        let offset = received.timeIntervalSince(end)
        let boot = first.addingTimeInterval(-uptime)
        let cutoff = first.addingTimeInterval(-ActivityRange.retention)
        var result: [MonitorSample] = []
        var next = first
        for sample in points.reversed() {
            let date = sample.date.addingTimeInterval(offset)
            if date >= first { continue }
            guard sample.segment == points.last?.segment, date >= boot,
                  next.timeIntervalSince(date) < Self.gapThreshold else { break }
            result.append(MonitorSample(date: date, segment: sample.segment, values: sample.values))
            // Minute summaries rarely land on the exact left edge of the rolling window.
            if date <= cutoff { break }
            next = date
        }
        return result.reversed()
    }

    func valid(period: MonitorPeriod) -> Bool {
        guard (1...32_503_680_000_000).contains(now), (1...7_200_000).contains(step), points.count <= 361 else { return false }
        if let sensors {
            guard sensors.count <= 48, Set(sensors.map(\.name)).count == sensors.count,
                  sensors.allSatisfy({ $0.name.utf8.count <= 256 && $0.values.count == points.count }) else { return false }
        }
        if let traffic, traffic.observed < 0 || traffic.rx < 0 || traffic.tx < 0 { return false }
        var previous = now - Int64(period.duration * 1000) - 1
        for point in points {
            guard point.time > previous, point.time <= now, point.values.count == MonitorField.writeOps.rawValue + 1 else { return false }
            previous = point.time
        }
        return true
    }
}

struct MonitorResponse: Decodable, Sendable {
    let series, state: String
    let hours, retention: Int
    let vmStatus: String?
    let history: MonitorHistory?

    var message: String? {
        switch state {
        case "absent": return tr("Install the optional agent to keep history while disconnected.")
        case "upgrade": return tr("Update VaultMonitor Agent to use metric history.")
        case "denied": return tr("Open history as root or as the user who installed the running agent.")
        case "failed", "inactive": return tr("Collection is stopped. Only previously saved data is available.")
        case "active":
            if series != "host", vmStatus != "ready" {
                return tr("VM sampling is unavailable. Check python3-libvirt and access to the read-only libvirt socket.")
            }
            return nil
        default: return tr("Refresh the agent status and try again.")
        }
    }
}

struct MonitorRequest: Encodable, Sendable {
    let action = "history"
    let series: String
    let hours: Int

    init(series: String, period: MonitorPeriod) {
        self.series = series
        self.hours = period.rawValue
    }

    func input() throws -> Data {
        guard series == "host" || UUID(uuidString: series)?.uuidString.lowercased() == series,
              let period = MonitorPeriod(rawValue: hours), period != .live else { throw Failure(tr("Invalid operation.")) }
        return try JSONEncoder().encode(self) + Data([10])
    }

    func decode(_ text: String) throws -> MonitorResponse {
        let response = try JSONDecoder().decode(MonitorResponse.self, from: Data(text.utf8))
        guard let period = MonitorPeriod(rawValue: hours), response.hours == hours, response.series == series,
              response.history?.valid(period: period) != false else { throw Failure(tr("Invalid metric history.")) }
        return response
    }

    func send(_ connection: SSHSession) async throws -> MonitorResponse {
        let output = try await connection.execute(RemoteTool.python(.agent), timeout: 18, input: input())
        return try decode(output)
    }
}
