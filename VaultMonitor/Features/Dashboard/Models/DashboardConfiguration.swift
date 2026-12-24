import Foundation

enum DashboardKind: String, CaseIterable, Codable {
    case cpu, memory, disk, network, swap, temperature, load
    case processor, cores, gpu
    case cpuChart, networkChart, memoryChart, diskChart, iops
    case serverInfo, traffic, diskActivity, cpuHeatmap, summary, power
    case services, docker, machines

    var title: String {
        switch self {
        case .cpu: "CPU"
        case .memory: tr("Memory")
        case .disk: tr("Disk")
        case .network: tr("Network")
        case .swap: tr("Swap")
        case .temperature: tr("CPU Temp")
        case .load: tr("Load average")
        case .processor: tr("Processor and disk I/O")
        case .cores: tr("Logical CPU usage")
        case .gpu: "GPU"
        case .cpuChart: tr("CPU Usage")
        case .networkChart: tr("Network Throughput")
        case .memoryChart: tr("Memory usage")
        case .diskChart: tr("Disk I/O")
        case .iops: "IOPS"
        case .serverInfo: tr("Server information")
        case .traffic: tr("Traffic totals")
        case .diskActivity: tr("Disk activity")
        case .cpuHeatmap: tr("CPU heatmap")
        case .summary: tr("Resource summary")
        case .power: tr("Power draw")
        case .machines: tr("Virtual machines")
        case .services: tr("Services")
        case .docker: tr("Docker Containers")
        }
    }

    var symbol: String {
        switch self {
        case .cpu, .cpuChart: "cpu"
        case .memory, .memoryChart: "memorychip"
        case .disk, .diskChart: "internaldrive"
        case .network, .networkChart: "arrow.up.arrow.down"
        case .swap: "arrow.left.arrow.right"
        case .temperature: "thermometer.medium"
        case .load: "gauge.with.dots.needle.67percent"
        case .processor: "rectangle.split.3x1"
        case .cores: "square.grid.3x3"
        case .gpu: "display"
        case .iops: "waveform.path.ecg"
        case .serverInfo: "server.rack"
        case .traffic: "arrow.up.arrow.down.circle"
        case .diskActivity: "externaldrive"
        case .cpuHeatmap: "square.grid.3x3.fill"
        case .summary: "chart.bar.fill"
        case .power: "bolt.fill"
        case .machines: "desktopcomputer"
        case .services: "square.3.layers.3d"
        case .docker: "cube"
        }
    }

    var chart: ActivityMetric? {
        switch self {
        case .cpuChart: .cpu
        case .networkChart: .network
        case .memoryChart: .memory
        case .diskChart: .disk
        case .iops: .iops
        default: nil
        }
    }

    var sizes: [DashboardSize] {
        switch self {
        case .processor, .gpu: [.large]
        case .serverInfo, .traffic, .summary: [.medium, .large]
        case .cpu, .memory, .disk, .network, .swap, .temperature, .load: [.small, .medium]
        default: [.medium, .large, .extraLarge]
        }
    }

    var isTable: Bool { self == .services || self == .docker || self == .machines }
    var usesPeriod: Bool { chart != nil || self == .traffic }
}

enum DashboardSize: String, Codable {
    case small = "S", medium = "M", large = "L", extraLarge = "XL"

    var columns: Int {
        switch self {
        case .small: 1
        case .medium: 2
        case .large, .extraLarge: 4
        }
    }
}

struct DashboardFilter: Codable, Equatable {
    enum Mode: String, Codable, CaseIterable {
        case all, running, problems, favorites

        var title: String {
            switch self {
            case .all: tr("All")
            case .running: tr("Running")
            case .problems: tr("Problems")
            case .favorites: tr("Favorites")
            }
        }
    }

    var mode: Mode = .all
    var favorites: Set<String> = []

    func title(_ name: String) -> String {
        mode == .all ? name : name + " · " + mode.title
    }

    func matches(_ item: ServiceRow) -> Bool {
        switch mode {
        case .all: true
        case .running: item.running
        case .problems: item.failed
        case .favorites: favorites.contains(item.id)
        }
    }

    func matches(_ item: ContainerRow) -> Bool {
        switch mode {
        case .all: true
        case .running: item.isRunning
        case .problems: ServerProblem.container(item) != nil
        case .favorites: favorites.contains(item.name)
        }
    }

    func matches(_ item: VMGuest) -> Bool {
        switch mode {
        case .all: true
        case .running: item.running
        case .problems: item.state == "crashed" || item.state == "blocked"
        case .favorites: favorites.contains(item.name)
        }
    }
}

struct DashboardWidget: Identifiable, Codable, Equatable {
    let id: UUID
    let kind: DashboardKind
    var size: DashboardSize
    var period: ActivityRange?
    var gpuID: String?
    var powerSensor: String?
    var filter = DashboardFilter()
    var showCores = false
    var showPercent = false
    var showSwap = false

    init(_ kind: DashboardKind) {
        id = UUID()
        self.kind = kind
        size = kind.sizes[0]
    }

    func graphics(in reading: Reading?) -> [GraphicsSample] {
        (reading?.graphics ?? []).filter { gpuID == nil || $0.id == gpuID }
    }
}

struct DashboardConfiguration: Codable, Equatable {
    private(set) var version = 1
    var widgets: [DashboardWidget]

    static let standard = DashboardConfiguration(widgets: [
        .cpu, .memory, .disk, .network, .processor, .gpu, .cpuChart, .networkChart
    ].map(DashboardWidget.init))

    var valid: Bool {
        version == 1 && Set(widgets.map(\.id)).count == widgets.count &&
            widgets.allSatisfy { $0.kind.sizes.contains($0.size) }
    }

    func contains(_ kind: DashboardKind) -> Bool { widgets.contains { $0.kind == kind } }
    var hasCharts: Bool { widgets.contains { $0.kind.chart != nil } }

    mutating func move(_ source: UUID, to target: UUID) {
        guard source != target, let from = widgets.firstIndex(where: { $0.id == source }),
              let to = widgets.firstIndex(where: { $0.id == target }) else { return }
        let item = widgets.remove(at: from)
        widgets.insert(item, at: to)
    }
}
