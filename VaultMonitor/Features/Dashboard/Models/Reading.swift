import Foundation

struct CounterPair: Sendable {
    let first, second: Double
    func delta(from old: Self?) -> Self? {
        guard let old, first >= old.first, second >= old.second else { return nil }
        return CounterPair(first: first - old.first, second: second - old.second)
    }
}

struct CoreLoad: Identifiable, Sendable {
    let id: Int
    let percent: Double?
}

struct Reading: Sendable, Identifiable {
    let date: Date
    var id: Date { date }
    let os, kernel, host, load: String
    let hasAgentHistory: Bool
    let cores, tasks: Int
    let uptime: Double
    let memoryTotal, memoryUsed, swapTotal, swapUsed, diskTotal, diskUsed: Double
    let cpuTicks, idleTicks, bytesIn, bytesOut: Double
    let cpu, download, upload: Double?
    let coreTicks, disks, operations: [String: CounterPair]
    let readOps, writeOps: Double?
    let coreUsage: [CoreLoad]
    let graphics: [GraphicsSample]
    let diskRead, diskWrite, temperature: Double?

    var memoryPercent: Double { memoryUsed / memoryTotal * 100 }
    var diskPercent: Double { diskUsed / diskTotal * 100 }
    var hasActivityRates: Bool { cpu != nil || download != nil }

    init(_ text: String, previous: Reading? = nil, date: Date = .now) throws {
        self.date = date
        graphics = GraphicsSample.parse(text)
        var fields: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let pair = line.split(separator: " ", maxSplits: 1)
            if pair.count == 2 { fields[String(pair[0])] = String(pair[1]) }
        }
        func value(_ key: String, _ index: Int = 0) throws -> Double {
            let parts = fields[key]?.split(separator: " ") ?? []
            guard parts.indices.contains(index), let n = Double(parts[index]), n.isFinite,
                  n >= 0, n <= 1e24 else { throw Failure(tr("Could not read \(key). Check access to /proc and df.")) }
            return n
        }
        os = fields["os"] ?? "Linux"
        kernel = fields["kernel"] ?? "—"
        host = fields["hostname"] ?? "—"
        hasAgentHistory = fields["agentHistory"] == "1"
        load = fields["load"] ?? "—"
        cores = Int(fields["cores"] ?? "") ?? 0
        tasks = Int(fields["tasks"] ?? "") ?? 0
        uptime = try value("uptime")
        memoryTotal = try value("MemTotal") * 1024
        memoryUsed = max(0, try memoryTotal - value("MemAvailable") * 1024)
        swapTotal = try value("SwapTotal") * 1024
        swapUsed = max(0, try swapTotal - value("SwapFree") * 1024)
        diskTotal = try value("disk") * 1024
        diskUsed = try value("disk", 1) * 1024
        guard memoryTotal > 0, diskTotal > 0 else { throw Failure(tr("Invalid disk or memory size.")) }
        cpuTicks = try value("cpu")
        idleTicks = try value("cpu", 1)
        bytesIn = try value("net")
        bytesOut = try value("net", 1)
        temperature = try? value("temperature")
        var perCPU: [String: CounterPair] = [:], io: [String: CounterPair] = [:], ops: [String: CounterPair] = [:]
        for key in fields.keys where key.hasPrefix("cpu") || key.hasPrefix("io-") || key.hasPrefix("ops-") {
            guard let first = try? value(key), let second = try? value(key, 1) else { continue }
            let pair = CounterPair(first: first, second: second)
            if key.hasPrefix("io-") { io[key] = pair }
            else if key.hasPrefix("ops-") { ops[key] = pair }
            else if Int(key.dropFirst(3)) != nil { perCPU[key] = pair }
        }
        coreTicks = perCPU
        disks = io
        operations = ops
        let currentUptime = uptime
        let prior = previous.flatMap { $0.uptime < currentUptime ? $0 : nil }
        coreUsage = perCPU.compactMap { key, pair -> CoreLoad? in
            guard let number = Int(key.dropFirst(3)) else { return nil }
            let delta = pair.delta(from: prior?.coreTicks[key])
            let load = delta.flatMap { $0.first > 0 ? min(100, max(0, 100 * (1 - $0.second / $0.first))) : nil }
            return CoreLoad(id: number, percent: load)
        }.sorted { $0.id < $1.id }
        if let previous = prior {
            let differences = io.compactMap { $0.value.delta(from: previous.disks[$0.key]) }
            diskRead = differences.isEmpty ? nil : differences.reduce(0) { $0 + $1.first } / (uptime - previous.uptime)
            diskWrite = differences.isEmpty ? nil : differences.reduce(0) { $0 + $1.second } / (uptime - previous.uptime)
            let elapsed = uptime - previous.uptime
            let counts = ops.compactMap { $0.value.delta(from: previous.operations[$0.key]) }
            readOps = counts.isEmpty ? nil : counts.reduce(0) { $0 + $1.first } / elapsed
            writeOps = counts.isEmpty ? nil : counts.reduce(0) { $0 + $1.second } / elapsed
            let ticks = cpuTicks - previous.cpuTicks
            let idle = idleTicks - previous.idleTicks
            cpu = ticks > 0 && idle >= 0 ? max(0, min(100, (1 - idle / ticks) * 100)) : nil
            download = bytesIn >= previous.bytesIn ? (bytesIn - previous.bytesIn) / elapsed : nil
            upload = bytesOut >= previous.bytesOut ? (bytesOut - previous.bytesOut) / elapsed : nil
        } else {
            diskRead = nil
            diskWrite = nil
            readOps = nil
            writeOps = nil
            cpu = nil
            download = nil
            upload = nil
        }
    }
}
