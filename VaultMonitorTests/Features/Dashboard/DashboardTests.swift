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
