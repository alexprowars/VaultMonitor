import Foundation

struct VMPhysicalCore: Decodable, Identifiable, Sendable {
    let socket, core: Int
    let threads: [Int]
    var id: Int { threads.first ?? -1 }
}

struct VMHostResources: Decodable, Sendable {
    let stamp, hostModel: String
    let models: [String]
    let cores: [VMPhysicalCore]
    let maximum: Int
    let unified, tc: Bool
    let controllers: [String]
    var threads: Set<Int> { Set(cores.flatMap(\.threads)) }
    var shareRange: ClosedRange<Int> { unified ? 1...10000 : 2...262144 }
}

struct VMResourceInfo: Decodable, Sendable {
    let host: VMHostResources
    let locked, disks, nics: [String]
    let editable: Bool
    let cpu, memory: Int?
    let tuning: VMTuning?
}

struct VMDiskLimit: Codable, Equatable, Sendable {
    enum Field: Sendable { case read, write, readIOPS, writeIOPS }
    var read = 0, write = 0, readIOPS = 0, writeIOPS = 0
    var invalidField: Field? {
        if !(0...1048576).contains(read) { return .read }
        if !(0...1048576).contains(write) { return .write }
        if !(0...Int(Int32.max)).contains(readIOPS) { return .readIOPS }
        if !(0...Int(Int32.max)).contains(writeIOPS) { return .writeIOPS }
        return nil
    }
}

struct VMNetworkLimit: Codable, Equatable, Sendable {
    enum Field: Sendable { case receive, send }
    var receive = 0, send = 0
    var invalidField: Field? {
        if !(0...Int(Int32.max)).contains(receive) { return .receive }
        if !(0...Int(Int32.max)).contains(send) { return .send }
        return nil
    }
}

struct VMTuning: Codable, Equatable, Sendable {
    var model = "host-passthrough"
    var pins: [[Int]] = []
    var shares = 0, percent = 0, softMiB = 0, weight = 0
    var disks: [VMDiskLimit] = []
    var nics: [VMNetworkLimit] = []

    var pinned: Int { pins.filter { !$0.isEmpty }.count }

    func bindingForCPU(_ index: Int) -> [Int] {
        pins.indices.contains(index) ? pins[index] : []
    }

    enum PinSelection { case none, some, all }

    func pinSelection(_ threads: [Int], at vcpu: Int, cpuCount: Int) -> PinSelection {
        guard (1...256).contains(cpuCount), (-1..<cpuCount).contains(vcpu) else { return .none }
        let cpus = vcpu < 0 ? 0..<cpuCount : vcpu..<(vcpu + 1)
        var any = false, all = true
        for i in cpus {
            let group = bindingForCPU(i)
            for thread in threads {
                if group.contains(thread) { any = true } else { all = false }
                if any && !all { return .some }
            }
        }
        return any ? .all : .none
    }

    mutating func togglePins(_ threads: [Int], at vcpu: Int, cpuCount: Int) {
        guard (1...256).contains(cpuCount), (-1..<cpuCount).contains(vcpu) else { return }
        let remove = pinSelection(threads, at: vcpu, cpuCount: cpuCount) == .all
        let cpus = vcpu < 0 ? 0..<cpuCount : vcpu..<(vcpu + 1)
        for i in cpus {
            let current = Set(bindingForCPU(i))
            let result = remove ? current.subtracting(threads) : current.union(threads)
            setPins(Array(result), at: i, cpuCount: cpuCount)
        }
    }

    mutating func setPins(_ threads: [Int], at vcpu: Int, cpuCount: Int) {
        guard (1...256).contains(cpuCount), (-1..<cpuCount).contains(vcpu) else { return }
        let sorted = Set(threads).sorted()
        if vcpu == -1 {
            pins = Array(repeating: sorted, count: cpuCount)
        } else {
            while pins.count <= vcpu { pins.append([]) }
            pins[vcpu] = sorted
        }
        trim()
    }

    mutating func trim() {
        while pins.last?.isEmpty == true { pins.removeLast() }
        while disks.last == VMDiskLimit() { disks.removeLast() }
        while nics.last == VMNetworkLimit() { nics.removeLast() }
    }

    func hasUnavailableWeightsOrLimits(_ report: VMResourceInfo) -> Bool {
        var copy = self
        copy.clearUnavailableLimits(report)
        return copy != self
    }

    mutating func clearUnavailableLimits(_ report: VMResourceInfo) {
        if !report.host.controllers.contains("cpu") {
            if !report.locked.contains("shares") { shares = 0 }
            if !report.locked.contains("percent") { percent = 0 }
        }
        if !report.host.controllers.contains("io") && !report.locked.contains("weight") { weight = 0 }
        if !report.host.controllers.contains("memory") && !report.locked.contains("softMiB") { softMiB = 0 }
    }

    func validate(cpu: Int, memory: Int, report: VMResourceInfo) throws {
        let host = report.host
        guard (1...256).contains(cpu), cpu <= host.maximum || cpu == report.cpu else {
            throw VMFieldIssue(.cpu, tr("The vCPU count exceeds the hypervisor limit."))
        }
        guard host.models.contains(model) || report.tuning?.model == model else {
            throw VMFieldIssue(.model, tr("Choose a CPU model supported by this host."))
        }
        if pins.count > cpu || (pins != report.tuning?.pins && !Set(pins.flatMap { $0 }).isSubset(of: host.threads)) {
            throw VMFieldIssue(.pins, tr("Check the CPU assignments against the online host threads."))
        }
        let before = report.tuning
        if (percent != before?.percent || cpu != report.cpu) && !(0...cpu * 100).contains(percent) {
            throw VMFieldIssue(.percent, tr("Use up to 100% per vCPU for the overall CPU limit."))
        }
        if (softMiB != before?.softMiB || memory != report.memory) && (softMiB < 0 || softMiB > memory) {
            throw VMFieldIssue(.softMiB, tr("The soft memory limit cannot exceed guest RAM."))
        }
        let rangeError = tr("Check resource weights and throughput limits. Use zero for the default.")
        guard shares == 0 || shares == before?.shares || host.shareRange.contains(shares) else {
            throw VMFieldIssue(.shares, rangeError)
        }
        guard weight == 0 || weight == before?.weight || (100...1000).contains(weight) else {
            throw VMFieldIssue(.weight, rangeError)
        }
        if disks != before?.disks {
            for (index, disk) in disks.enumerated() {
                if let field = disk.invalidField { throw VMFieldIssue(.disk(index, field), rangeError) }
            }
        }
        if nics != before?.nics {
            for (index, nic) in nics.enumerated() {
                if let field = nic.invalidField { throw VMFieldIssue(.nic(index, field), rangeError) }
            }
        }
        let unavailable = tr("A required cgroup controller is unavailable on the host.")
        if !host.controllers.contains("cpu") {
            if shares != 0 && shares != before?.shares { throw VMFieldIssue(.shares, unavailable) }
            if percent != 0 && percent != before?.percent { throw VMFieldIssue(.percent, unavailable) }
        }
        if weight != 0 && weight != before?.weight && !host.controllers.contains("io") {
            throw VMFieldIssue(.weight, unavailable)
        }
        if softMiB != 0 && softMiB != before?.softMiB && !host.controllers.contains("memory") {
            throw VMFieldIssue(.softMiB, unavailable)
        }
        if !nics.isEmpty && nics != before?.nics && !host.tc {
            throw VMFieldIssue(.nic(0, .receive), tr("Network limits require tc from iproute2 on the host."))
        }
    }

    var summary: [String] {
        var lines = [tr("CPU model") + " · " + (model == "default" ? tr("Hypervisor default") : model)]
        if pinned > 0 {
            let rows = pins.enumerated().compactMap { index, group -> String? in
                guard !group.isEmpty else { return nil }
                let ids = group.prefix(6).map(String.init).joined(separator: ",")
                return "vCPU \(index) → " + ids + (group.count > 6 ? "…" : "")
            }
            lines.append(tr("CPU pinning") + " · " + rows.prefix(4).joined(separator: " · ") + (rows.count > 4 ? " …" : ""))
        }
        var limits: [String] = []
        if shares > 0 { limits.append(tr("CPU weight") + " \(shares)") }
        if percent > 0 { limits.append(tr("CPU limit") + " \(percent)%") }
        if softMiB > 0 { limits.append(tr("Soft memory limit") + " \(softMiB) MiB") }
        if weight > 0 { limits.append(tr("I/O weight") + " \(weight)") }
        if !limits.isEmpty { lines.append(limits.joined(separator: " · ")) }
        for (i, disk) in disks.enumerated() where disk != VMDiskLimit() {
            lines.append(tr("Disk") + " \(i + 1) · " + tr("Read / write") +
                         " \(disk.read) / \(disk.write) MiB/s · \(disk.readIOPS) / \(disk.writeIOPS) IOPS")
        }
        for (i, nic) in nics.enumerated() where nic != VMNetworkLimit() {
            lines.append(tr("Network") + " \(i + 1) · ↓ \(nic.receive) KiB/s · ↑ \(nic.send) KiB/s")
        }
        return lines.count > 7 ? Array(lines.prefix(7)) + ["…"] : lines
    }
}

extension VMRequest {
    mutating func setResources(_ report: VMResourceInfo) {
        resourceStamp = report.host.stamp
        if let current = report.tuning, op == .edit {
            tuning = current
            cpu = report.cpu ?? cpu
            memory = report.memory ?? memory
        } else if template == nil && !report.host.models.contains(tuning.model) {
            tuning.model = report.host.models.contains("host-model") ? "host-model" : "default"
        }
    }

    mutating func verifyResources(_ report: VMResourceInfo, includeNetwork: Bool = true) throws {
        guard report.editable, resourceStamp == report.host.stamp else {
            throw Failure(tr("CPU availability changed. Reopen the resource editor."))
        }
        if includeNetwork && usesWizard && network.isEmpty { tuning.nics = [] }
        guard (256...4194304).contains(memory) else {
            throw VMFieldIssue(.memory, tr("Use 256 to 4194304 MiB of memory."))
        }
        var proposed = tuning
        if (1...256).contains(cpu), !report.locked.contains("pins") {
            proposed.pins = Array(proposed.pins.prefix(cpu))
        }
        proposed.trim()
        if !includeNetwork { proposed.nics = [] }
        try proposed.validate(cpu: cpu, memory: memory, report: report)
        if !includeNetwork { proposed.nics = tuning.nics }
        tuning = proposed
    }
}
