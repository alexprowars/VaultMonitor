import Foundation
import WidgetKit
import Observation

@MainActor @Observable
final class WidgetPublisher {
    static let key = "shareDesktopWidgets"
    static let interval: TimeInterval = 30
    private var last: ServerSnapshot?
    private var requested: Date?
    private var background: [Reading] = []
    private let file: () -> URL?
    private let reload: () -> Void
    let hasWidgets: @MainActor () async -> Bool
    private(set) var unavailable = false

    init(file: @escaping () -> URL? = { ServerSnapshot.file },
         reload: @escaping () -> Void = { WidgetCenter.shared.reloadAllTimelines() },
         hasWidgets: @escaping @MainActor () async -> Bool = {
             guard let configurations = try? await WidgetCenter.shared.currentConfigurations() else { return false }
             return !configurations.isEmpty
         }) {
        self.file = file
        self.reload = reload
        self.hasWidgets = hasWidgets
    }

    var nextUpdate: Date { last?.date.addingTimeInterval(Self.interval) ?? .distantPast }

    // Keep compact samples in the widget timeline without replacing full dashboard readings.
    func publishBackground(server: String, sample: Reading, history: [Reading]) {
        background.append(sample)
        publish(ServerSnapshot(server: server, sample: sample), readings: history)
    }

    func publish(_ snapshot: ServerSnapshot, readings: [Reading] = []) {
        let changedServer = last?.name != snapshot.name
        let elapsed = snapshot.date.timeIntervalSince(last?.date ?? .distantPast)
        // The first observation establishes counter baselines. Refresh again
        // when actual rates arrive, even if the previous snapshot is recent.
        let firstRates = (last?.cpu == nil && snapshot.cpu != nil) || (last?.speed == nil && snapshot.speed != nil)
        guard changedServer || elapsed >= Self.interval || (elapsed >= 0 && firstRates) else { return }
        background.removeAll { snapshot.date.timeIntervalSince($0.date) >= ServerSnapshot.History.duration }
        guard let file = file() else { unavailable = true; return }
        var snapshot = snapshot
        if !readings.isEmpty || !background.isEmpty {
            snapshot.history = ServerSnapshot.History(readings: readings + background, ending: snapshot.date)
        }
        do {
            let folder = file.deletingLastPathComponent()
            let manager = FileManager.default
            try manager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let attributes = try manager.attributesOfItem(atPath: folder.path)
            guard attributes[.type] as? FileAttributeType == .typeDirectory,
                  attributes[.ownerAccountID] as? UInt32 == getuid(),
                  let mode = attributes[.posixPermissions] as? Int, mode & 0o077 == 0 else {
                unavailable = true
                return
            }
            try JSONEncoder().encode(snapshot).write(to: file, options: .atomic)
            try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            last = snapshot
            unavailable = false
            if changedServer || firstRates || snapshot.date.timeIntervalSince(requested ?? .distantPast) >= 900 {
                requested = snapshot.date
                reload()
            }
        } catch { unavailable = true }
    }

    func clear(force: Bool = false) {
        background.removeAll()
        guard force || last != nil else { return }
        last = nil
        requested = nil
        if let file = file(), FileManager.default.fileExists(atPath: file.path) {
            do { try FileManager.default.removeItem(at: file) }
            catch { unavailable = true }
        }
        reload()
    }
}

extension ServerSnapshot {
    init(server: String, sample: Reading) {
        self.init(name: String(server.prefix(90)), date: sample.date, cpu: sample.cpu,
                  memory: sample.memoryPercent, disk: sample.diskPercent, download: sample.download, upload: sample.upload,
                  memoryCapacity: sample.memoryTotal, diskCapacity: sample.diskTotal)
    }
}

extension ServerSnapshot.History {
    // Keep the latest reading separate so the end of the line matches the
    // headline even if the previous interval had a higher peak.
    init(readings: [Reading], ending end: Date) {
        var cpu = [Double?](repeating: nil, count: Self.intervals + 1)
        var network = cpu
        var sum = 0.0, count = 0
        let step = Self.duration / Double(Self.intervals)
        for reading in readings {
            let age = end.timeIntervalSince(reading.date)
            guard age >= 0, age < Self.duration else { continue }
            let index = Self.intervals - Int(ceil(age / step))
            if let value = reading.cpu {
                cpu[index] = max(cpu[index] ?? 0, value)
                sum += value
                count += 1
            }
            if let down = reading.download, let up = reading.upload {
                network[index] = max(network[index] ?? 0, down + up)
            }
        }
        self.init(cpu: cpu, network: network, averageCPU: count > 0 ? sum / Double(count) : nil)
    }
}
