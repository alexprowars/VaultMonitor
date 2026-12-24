import Foundation

/// Only count intervals with two comparable counter samples. A boundary inside
/// an interval receives its share of the bytes, even with irregular polling.
struct DashboardTraffic {
    private(set) var received = 0.0
    private(set) var sent = 0.0
    private(set) var seconds: TimeInterval = 0
    var total: Double { received + sent }

    init(history: [Reading], period: ActivityRange) {
        guard let last = history.last else { return }
        let start = last.date.addingTimeInterval(-period.duration)
        var newer = last
        for older in history.dropLast().reversed() {
            guard newer.date > start, newer.uptime > older.uptime, newer.date > older.date else { break }
            let interval = newer.date.timeIntervalSince(older.date)
            let overlap = newer.date.timeIntervalSince(max(older.date, start))
            if interval < MonitorHistory.gapThreshold, newer.bytesIn >= older.bytesIn, newer.bytesOut >= older.bytesOut {
                received += (newer.bytesIn - older.bytesIn) * overlap / interval
                sent += (newer.bytesOut - older.bytesOut) * overlap / interval
                seconds += overlap
            }
            newer = older
        }
    }
}

struct DeviceActivity: Identifiable {
    let id: String
    let read, write, readOps, writeOps: Double?
    var iops: Double? {
        guard let readOps, let writeOps else { return nil }
        return readOps + writeOps
    }

    static func rows(_ latest: Reading, after previous: Reading?) -> [Self] {
        let names = Set(latest.disks.keys.map { String($0.dropFirst(3)) })
            .union(latest.operations.keys.map { String($0.dropFirst(4)) })
        let elapsed = latest.uptime - (previous?.uptime ?? latest.uptime)
        return names.sorted().map { name in
            let bytes = latest.disks["io-" + name]?.delta(from: previous?.disks["io-" + name])
            let ops = latest.operations["ops-" + name]?.delta(from: previous?.operations["ops-" + name])
            func rate(_ delta: Double?) -> Double? { elapsed > 0 ? delta.map { $0 / elapsed } : nil }
            return Self(id: name, read: rate(bytes?.first), write: rate(bytes?.second),
                        readOps: rate(ops?.first), writeOps: rate(ops?.second))
        }
    }
}

/// Keep the dashboard's read-only samples separate from the VM editor and its selection.
struct DashboardMachines {
    let guests: [VMGuest]
    let usage: [String: VMPoint]
    private let timestamp: Double

    init(_ inventory: VMInventory, previous: Self?) {
        guests = inventory.machines
        timestamp = inventory.timestamp
        let elapsed = inventory.timestamp - (previous?.timestamp ?? inventory.timestamp)
        var prior: [String: VMGuest] = [:]
        if elapsed > 0, elapsed < 60, let previous {
            for guest in previous.guests where guest.active { prior[guest.id] = guest }
        }
        var values: [String: VMPoint] = [:]
        for guest in inventory.machines where guest.active {
            values[guest.id] = VMPoint(guest, previous: prior[guest.id], seconds: elapsed)
        }
        usage = values
    }
}

extension MonitorHistory {
    var powerSensors: [SensorTrace] { (sensors ?? []).filter { $0.field == .watts } }
}
