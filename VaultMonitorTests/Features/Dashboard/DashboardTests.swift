import XCTest
@testable import VaultMonitor

final class DashboardTests: XCTestCase {
    private let baseline = """
    os Debian GNU/Linux 13 (trixie)
    kernel 6.12.0
    hostname db
    cpu 1000 500
    cores 4
    MemTotal 4096
    MemAvailable 1024
    SwapTotal 2048
    SwapFree 2048
    uptime 200
    load 0.6 0.8 1.0
    tasks 79
    net 1000 2000
    disk 10240 5120
    """

    func testAgentSamplesCoverAllDashboardRangesBetweenMinuteBoundaries() throws {
        let end = Date(timeIntervalSince1970: 12_000)
        let first = try Reading(baseline + "\nuptime 43200", date: end)
        let server = end.addingTimeInterval(-3600)
        let points = stride(from: 1004, through: 44, by: -60).map { seconds -> MonitorSample in
            let age = Double(seconds)
            return MonitorSample(date: server.addingTimeInterval(-age), segment: 7,
                                 values: [age / 20, nil, nil, nil, nil, age * 10, age * 2, nil, nil])
        }
        let history = MonitorHistory(now: 8_400_000, step: 60_000, points: points)
        let recent = history.tail(before: end, uptime: first.uptime, received: end)
        XCTAssertEqual(recent.first?.date, end.addingTimeInterval(-944))
        XCTAssertEqual(ActivityRange.allCases.map(\.rawValue), [1, 5, 15])
        for period in ActivityRange.allCases {
            let cpu = ActivitySeries(history: [first], recent: recent, period: period, metric: .cpu)
            let net = ActivitySeries(history: [first], recent: recent, period: period, metric: .network)
            XCTAssertEqual(cpu.range, end.addingTimeInterval(-period.duration)...end)
            XCTAssertEqual(cpu.samples.first?.date, cpu.range.lowerBound)
            XCTAssertEqual(net.samples.map(\.date), cpu.samples.map(\.date))
            XCTAssertEqual(try XCTUnwrap(cpu.samples.first?.primary), period.duration / 20, accuracy: 0.0001)
            XCTAssertEqual(try XCTUnwrap(net.samples.first?.primary), period.duration * 10, accuracy: 0.0001)
            XCTAssertEqual(try XCTUnwrap(net.samples.first?.secondary), period.duration * 2, accuracy: 0.0001)
            XCTAssertTrue(cpu.samples.allSatisfy { cpu.range.contains($0.date) })
        }
    }

    func testDashboardDoesNotInventValuesBeforeCollectionOrAcrossAGap() throws {
        let end = Date(timeIntervalSince1970: 2000)
        let first = try Reading(baseline + "\nuptime 7200", date: end)
        func point(_ age: Double, _ value: Double? = 10, segment: Int64 = 1) -> MonitorSample {
            MonitorSample(date: end.addingTimeInterval(-age), segment: segment, values: [value])
        }
        func chart(_ points: [MonitorSample], uptime: Double = 7200) -> [ActivitySeries.Sample] {
            let recent = MonitorHistory(now: 2_000_000, step: 60_000, points: points)
                .tail(before: end, uptime: uptime, received: end)
            return ActivitySeries(history: [first], recent: recent, period: .minute, metric: .cpu).samples
        }
        let visible = point(14)
        XCTAssertTrue(chart([]).isEmpty)
        XCTAssertEqual(chart([visible]).first?.date, visible.date)
        XCTAssertEqual(chart([visible]).first?.isolated, true)
        let split = chart([point(55), point(45), point(40, nil), visible])
        XCTAssertEqual(split.map(\.isolated), [false, false, true])
        XCTAssertNotEqual(split.first?.segment, split.last?.segment)
        XCTAssertEqual(chart([point(74), visible], uptime: 50).first?.date, visible.date)
        XCTAssertEqual(chart([point(74, segment: 8), visible]).first?.date, visible.date)
        XCTAssertEqual(chart([point(170), visible]).first?.date, visible.date)
        XCTAssertEqual(chart([point(74, nil), visible]).first?.date, visible.date)
        let exact = chart([point(120), point(60, 0), visible])
        XCTAssertEqual(exact.count, 2)
        XCTAssertEqual(exact.first?.primary, 0)
    }

    @MainActor func testDashboardBackfillIsStableUntilLiveDataCoversTheWindowOrTheHostRestarts() throws {
        let vm = DashboardViewModel()
        let start = Date(timeIntervalSince1970: 12_000)
        func read(_ seconds: Int, uptime: Int) throws {
            let text = baseline + "\nagentHistory 1\nuptime \(uptime)\ncpu \(1000 + seconds * 5) \(500 + seconds * 4)"
            let point = try Reading(text, previous: vm.history.latest,
                                    date: start.addingTimeInterval(Double(seconds)))
            vm.history.value = DashboardHistory.window(vm.history.value ?? [], adding: point)
        }
        XCTAssertNil(vm.backfillStart)
        try read(0, uptime: 10_000)
        try read(3, uptime: 10_003)
        try read(301, uptime: 10_301)
        XCTAssertEqual(vm.backfillStart, start)
        try read(900, uptime: 10_900)
        XCTAssertEqual(vm.backfillStart, start)
        let recent = [MonitorSample(date: start.addingTimeInterval(-3), values: [40])]
        let series = ActivitySeries(history: try XCTUnwrap(vm.history.value), recent: recent,
                                    period: .fifteenMinutes, metric: .cpu)
        XCTAssertEqual(try XCTUnwrap(series.samples.first?.primary), 30, accuracy: 0.0001)
        XCTAssertEqual(series.samples.first?.date, start)
        try read(903, uptime: 10_903)
        XCTAssertNil(vm.backfillStart)
        try read(906, uptime: 2)
        XCTAssertEqual(vm.backfillStart, start.addingTimeInterval(906))
        XCTAssertEqual(vm.history.value?.count, 1)
        try read(2200, uptime: 1299)
        XCTAssertEqual(vm.backfillStart, start.addingTimeInterval(2200))
        XCTAssertEqual(vm.history.value?.count, 1)
    }

    @MainActor func testPowerUsesTheSharedReportEvenAfterLiveHistoryIsFull() throws {
        let suite = "PowerTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let vm = DashboardViewModel(server: UUID(), preferences: defaults)
        let revision = UUID()
        let start = Date(timeIntervalSince1970: 14000)
        let first = try Reading(baseline, date: start)
        let agent = baseline + "\nagentHistory 1"
        let second = try Reading(agent + "\nuptime 201", previous: first, date: start.addingTimeInterval(1))
        vm.history.value = [first, second]
        XCTAssertEqual(vm.agentPlan(revision: revision)?.start, start)
        let last = try Reading(agent + "\nuptime 1101", previous: second, date: start.addingTimeInterval(901))
        vm.history.value = [second, last]
        XCTAssertNil(vm.agentPlan(revision: revision))
        vm.layouts.begin(.server)
        vm.layouts.update { $0.widgets = [.power, .power].map(DashboardWidget.init) }
        XCTAssertNil(vm.agentPlan(revision: revision))
        try vm.layouts.save()
        let plan = try XCTUnwrap(vm.agentPlan(revision: revision))
        XCTAssertNil(plan.start)
        XCTAssertEqual(plan.powerRevision, revision)
        vm.history.value = [first]
        XCTAssertNil(vm.agentPlan(revision: revision))
        vm.layouts.begin(.server)
        vm.layouts.update { $0.widgets = [DashboardWidget(.traffic)] }
        try vm.layouts.save()
        vm.history.value = [first, second]
        XCTAssertNil(vm.agentPlan(revision: revision))
    }

    @MainActor func testDashboardKeepsPrecedingLiveSampleForFifteenMinutes() throws {
        let end = Date(timeIntervalSince1970: 12_000)
        let history = DashboardHistory()
        for age in stride(from: 940, through: 0, by: -4) {
            let text = baseline + "\nuptime \(43000 - age)\ncpu \(30000 - age * 10) \(12000 - age * 5)"
            let reading = try Reading(text, previous: history.latest, date: end.addingTimeInterval(-Double(age)))
            history.value = DashboardHistory.window(history.value ?? [], adding: reading)
        }
        let last = try Reading(baseline + "\nuptime 43002\ncpu 30020 12010", previous: history.latest,
                               date: end.addingTimeInterval(2))
        history.value = DashboardHistory.window(history.value ?? [], adding: last)
        let readings = try XCTUnwrap(history.value)
        XCTAssertEqual(readings.first?.date, end.addingTimeInterval(-900))
        XCTAssertEqual(history.live.first?.date, end.addingTimeInterval(-296))
        let series = ActivitySeries(history: readings, recent: [], period: .fifteenMinutes, metric: .cpu)
        XCTAssertEqual(series.samples.first?.date, end.addingTimeInterval(-898))
        XCTAssertEqual(series.samples.first?.primary, 50)
        XCTAssertEqual(series.samples.last?.date, last.date)
    }

    func testBackgroundCommandsSkipHardwareAndMenuNeedsOnlyCPUAndMemory() throws {
        for command in [Debian.menuSnapshot, Debian.widgetSnapshot] {
            XCTAssertFalse(command.contains("nvidia-smi"))
            XCTAssertFalse(command.contains("/proc/diskstats"))
            XCTAssertFalse(command.contains("/sys/"))
        }
        XCTAssertFalse(Debian.menuSnapshot.contains("df -Pk"))
        XCTAssertFalse(Debian.menuSnapshot.contains("/proc/net/dev"))
        XCTAssertTrue(Debian.widgetSnapshot.contains("df -Pk"))
        XCTAssertTrue(Debian.widgetSnapshot.contains("/proc/net/dev"))
        let fields = SnapshotFields("cpu 1100 575\nMemTotal 4096\nMemAvailable 1024\nuptime 202")
        let menu = try SystemUsage(fields, previous: Reading(baseline).usage)
        XCTAssertEqual(menu.cpu, 25)
        XCTAssertEqual(menu.memoryPercent, 75)
    }

    func testCountersUseServerElapsedTime() throws {
        let first = try Reading(baseline)
        XCTAssertNil(first.cpu)
        XCTAssertNil(first.download)
        XCTAssertEqual(first.memoryPercent, 75)
        XCTAssertEqual(first.diskPercent, 50)
        XCTAssertEqual(first.memoryUsed, 3 * 1024 * 1024)
        XCTAssertEqual(first.swapUsed, 0)
        let next = try Reading(baseline + "\ncpu 1100 575\nnet 5000 4000\nuptime 202", previous: first)
        XCTAssertEqual(next.cpu, 25)
        XCTAssertEqual(next.download, 2000)
        XCTAssertEqual(next.upload, 1000)
        XCTAssertEqual(next.networkRate, 3000)
        let reset = try Reading(baseline, previous: next)
        XCTAssertNil(reset.cpu)
        XCTAssertNil(reset.download)
        XCTAssertThrowsError(try Reading(baseline + "\ndisk 0 0"))
        XCTAssertThrowsError(try Reading(baseline + "\nuptime nan"))
        XCTAssertThrowsError(try Reading("some banner"))
    }

    func testLiveDiskOperationsAndHistoryMarker() throws {
        let first = try Reading(baseline + "\nops-nvme0n1 100 200")
        let second = try Reading(baseline + "\nuptime 202\nagentHistory 1\nops-nvme0n1 110 230", previous: first)
        XCTAssertFalse(first.hasAgentHistory)
        XCTAssertTrue(second.hasAgentHistory)
        XCTAssertEqual(MonitorSample(second)[.readOps], 5)
        XCTAssertEqual(MonitorSample(second)[.writeOps], 15)
        let reset = try Reading(baseline + "\nuptime 203\nops-nvme0n1 1 1", previous: second)
        XCTAssertNil(reset.readOps)
    }

    func testMemoryDiskAndIOPSShareReadingsAndRespectMissingValues() throws {
        let start = Date(timeIntervalSince1970: 14000)
        let first = try Reading(baseline + "\nio-vda 400 500\nops-vda 40 20", date: start)
        let last = try Reading(baseline + "\nuptime 202\nio-vda 800 600\nops-vda 60 24",
                               previous: first, date: start.addingTimeInterval(2))
        let backfill = MonitorSample(date: start.addingTimeInterval(-30),
                                     values: [14, 1024, 4096, 70, 50, 100, 110, 30, 20])
        func series(_ metric: ActivityMetric) -> [ActivitySeries.Sample] {
            ActivitySeries(history: [first, last], recent: [backfill], period: .minute, metric: metric).samples
        }
        XCTAssertEqual(series(.memory).map(\.primary), [1024, first.memoryUsed, last.memoryUsed])
        XCTAssertEqual(series(.disk).map(\.primary), [70, 200])
        XCTAssertEqual(series(.disk).compactMap(\.secondary), [50, 50])
        XCTAssertEqual(series(.iops).map(\.primary), [30, 10])
        XCTAssertEqual(series(.iops).compactMap(\.secondary), [20, 2])
        let empty = ActivitySeries(history: [first], recent: [], period: .fiveMinutes, metric: .disk)
        XCTAssertTrue(empty.samples.isEmpty)
    }

    func testTrafficCountsOnlyObservedTimeAndClipsTheFirstInterval() throws {
        let start = Date(timeIntervalSince1970: 14000)
        func read(_ t: Int, _ rx: Int, _ tx: Int) throws -> Reading {
            try Reading(baseline + "\nuptime \(200 + t)\nnet \(rx) \(tx)", date: start.addingTimeInterval(Double(t)))
        }
        let samples = try [read(0, 0, 0), read(20, 200, 400), read(70, 300, 450)]
        let total = DashboardTraffic(history: samples, period: .minute)
        XCTAssertEqual(total.seconds, 60)
        XCTAssertEqual(total.received, 200)
        XCTAssertEqual(total.sent, 250)
        let partial = DashboardTraffic(history: samples, period: .fiveMinutes)
        XCTAssertEqual(partial.total, 750)
        XCTAssertEqual(partial.seconds, 70)
        let reset = try [read(80, 0, 0), read(81, 20, 10), read(220, 1000, 1000)]
        let gapped = DashboardTraffic(history: samples + reset, period: .fiveMinutes)
        XCTAssertEqual(gapped.total, 780)
        XCTAssertEqual(gapped.seconds, 71)
        XCTAssertEqual(DashboardTraffic(history: [samples[0]], period: .minute).seconds, 0)
        XCTAssertEqual(DashboardTraffic(history: samples + [samples[0]], period: .minute).seconds, 0)
    }

    func testDeviceActivitySeparatesDisksAndHandlesMissingOrResetCounters() throws {
        let first = try Reading(baseline + "\nio-vda 400 500\nops-vda 40 20\nio-sdb 90 100")
        let next = try Reading(baseline + "\nuptime 202\nio-vda 800 600\nops-vda 60 24\nio-sdb 1 3\nops-nvme0n1 2 3")
        let rows = DeviceActivity.rows(next, after: first)
        XCTAssertEqual(rows.map(\.id), ["nvme0n1", "sdb", "vda"])
        XCTAssertNil(rows[0].iops)
        XCTAssertNil(rows[1].read)
        XCTAssertEqual(rows[2].read, 200)
        XCTAssertEqual(rows[2].write, 50)
        XCTAssertEqual(rows[2].iops, 12)
        XCTAssertTrue(DeviceActivity.rows(next, after: nil).allSatisfy { $0.read == nil && $0.iops == nil })
        XCTAssertTrue(DeviceActivity.rows(next, after: next).allSatisfy { $0.read == nil && $0.iops == nil })
        XCTAssertTrue(try DeviceActivity.rows(Reading(baseline), after: first).isEmpty)
    }

    func testCoreAndIOCounters() throws {
        let baseline = """
        cpu 1040 630
        cores 2
        cpu10 400 200
        cpu0 200 100
        io-vda 100 200
        io-vdb 200 200
        MemTotal 4096
        MemAvailable 2048
        SwapTotal 0
        SwapFree 0
        uptime 200
        net 0 0
        disk 10240 5000
        """
        let first = try Reading(baseline)
        XCTAssertNil(first.temperature)
        XCTAssertNil(first.diskRead)
        XCTAssertEqual(first.coreUsage.map(\.id), [0, 10])
        XCTAssertNil(first.coreUsage[0].percent)
        let next = try Reading(baseline + "\nuptime 202\ncpu0 300 125\ncpu10 410 210\nio-vda 300 300\nio-vdb 400 400\ntemperature 50.5", previous: first)
        XCTAssertEqual(next.coreUsage[0].percent, 75)
        XCTAssertEqual(next.coreUsage[1].percent, 0)
        XCTAssertEqual(next.diskRead, 200)
        XCTAssertEqual(next.diskWrite, 150)
        XCTAssertEqual(next.temperature, 50.5)
        let reset = try Reading(baseline, previous: next)
        XCTAssertNil(reset.diskRead)
        XCTAssertNil(reset.coreUsage[0].percent)
    }

    func testGraphicsDrivers() throws {
        let samples = GraphicsSample.parse("""
        gpu nvidia-0|NVIDIA RTX|18|1024|8192|45
        gpu card1|amdgpu card1|42|1048576|2097152|58000
        gpu card2|amdgpu|N/A||0|
        gpu card2|unknown|77|45|0|0
        """)
        XCTAssertEqual(samples.count, 3)
        XCTAssertEqual(samples.first?.used, 1073741824)
        XCTAssertEqual(samples[1].temperature, 58)
        XCTAssertEqual(samples[1].used, 1048576)
        XCTAssertNil(samples.last?.percent)
        XCTAssertNil(samples.last?.total)
    }
}
