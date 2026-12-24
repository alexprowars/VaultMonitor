import XCTest
@testable import VaultMonitor

final class ExtensionsTests: XCTestCase {
    func testSensorHistoryDoesNotChangeTheNineFieldMetricProtocol() throws {
        let request = MonitorRequest(series: "host", period: .day)
        let json = """
        {"series":"host","state":"active","hours":24,"retention":30,
          "history":{"now":1800000000000,"step":300000,
           "points":[{"time":1799999999000,"segment":4,"values":[33,12,16,1040,512,600,700,7,null]}],
           "traffic":{"rx":1024,"tx":2048,"observed":1000},
           "sensors":[{"name":"GPU 1","values":[50.5]},{"name":"W GPU","values":[9.25]}]}}
        """
        let data = try XCTUnwrap(request.decode(json).history)
        XCTAssertEqual(data.traffic?.tx, 2048)
        XCTAssertEqual(data.traffic?.observed, 1000)
        let sensors = try XCTUnwrap(data.sensors)
        XCTAssertEqual(sensors.count, 2)
        XCTAssertEqual(sensors[0].samples(data.points).first?[.temperature], 50.5)
        XCTAssertEqual(sensors[1].samples(data.points).first?[.watts], 9.25)
        XCTAssertEqual(sensors[1].samples(data.points).first?.segment, 4)
        XCTAssertThrowsError(try request.decode(json.replacingOccurrences(of: "50.5", with: "1,2")))
        XCTAssertThrowsError(try request.decode(json.replacingOccurrences(of: "W GPU", with: "GPU 1")))
        XCTAssertThrowsError(try request.decode(json.replacingOccurrences(of: "1024", with: "-1")))
    }

    func testArchiveSelectionExcludesUnavailableSources() throws {
        let data = Data(#"{"stamp":"stamp","database":null,"root":"/srv/shop","configs":["nginx"],"archives":{"path":"/private","files":[]}}"#.utf8)
        let plan = try JSONDecoder().decode(SiteArchivePlan.self, from: data)
        XCTAssertEqual(plan.components(files: true, sql: true, config: true), ["files", "config"])
        XCTAssertTrue(plan.components(files: false, sql: true, config: false).isEmpty)
        XCTAssertEqual(plan.components(files: false, sql: false, config: true), ["config"])
    }

    func testProblemClassifications() throws {
        func sample(_ i: Int, disk: Int = 95) throws -> Reading {
            try Reading("""
            uptime 245
            MemTotal 100
            MemAvailable 2
            SwapTotal 0
            SwapFree 0
            disk 100 \(disk)
            cpu 10 5
            net 100 200
            """, date: Date(timeIntervalSince1970: Double(1000 + i)))
        }
        let first = try sample(0)
        XCTAssertEqual(ServerProblem.resources([first]).map(\.page), [.storage])
        XCTAssertEqual(try ServerProblem.resources([first, sample(3), sample(6)]).map(\.page), [.storage, .processes])
        XCTAssertEqual(try ServerProblem.resources([first, sample(3), sample(300, disk: 98)]).map(\.level), [.failure])
        func item(_ state: String, _ status: String) -> ContainerRow {
            ContainerRow(id: "1", name: "test", image: "app", state: state, status: status, ports: "")
        }
        XCTAssertNil(ServerProblem.container(item("exited", "Exited (0)")))
        XCTAssertEqual(ServerProblem.container(item("exited", "Exited (1)"))?.level, .warning)
        XCTAssertEqual(ServerProblem.container(item("running", "Up 3 minutes (unhealthy)"))?.level, .failure)
        XCTAssertEqual(ServerProblem.container(item("dead", "Dead"))?.level, .failure)
    }

    @MainActor func testWidgetsExportLimitedDataAndExpire() throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let file = root.appending(path: "ServerSnapshot.json")
        defer { try? FileManager.default.removeItem(at: root) }
        var reloads = 0
        let publisher = WidgetPublisher(file: { file }, reload: { reloads += 1 })
        let date = Date(timeIntervalSince1970: 123000)
        let data = ServerSnapshot(name: "Server", date: date, cpu: 20, memory: 30, disk: 10, download: 40, upload: 30)
        publisher.publish(data)
        publisher.publish(data)
        XCTAssertFalse(publisher.unavailable)
        XCTAssertEqual(ServerSnapshot.load(from: file), data)
        XCTAssertEqual(reloads, 1)
        XCTAssertTrue(data.current(at: date))
        XCTAssertFalse(data.current(at: date.addingTimeInterval(ServerSnapshot.lifetime)))
        let attrs = try FileManager.default.attributesOfItem(atPath: file.path)
        XCTAssertEqual(attrs[.posixPermissions] as? Int, 0o600)
        let keys = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String:Any])
        XCTAssertEqual(Set(keys.keys), ["name", "date", "cpu", "disk", "memory", "download", "upload"])
        publisher.clear()
        XCTAssertEqual(reloads, 2)
        XCTAssertNil(ServerSnapshot.load(from: file))
    }

    @MainActor func testWidgetHistoryPreservesGapsAndComputesPeaksFromTheCurrentSession() throws {
        let end = Date(timeIntervalSince1970: 123000)
        func reading(age: Int, cpu: Int, download: Int, upload: Int, previous: Reading? = nil) throws -> Reading {
            try Reading("""
            uptime \(2000 - age)
            MemTotal 100
            MemAvailable 70
            SwapTotal 0
            SwapFree 0
            disk 1000 200
            cpu \(Int(previous?.cpuTicks ?? 0) + 100) \(Int(previous?.idleTicks ?? 0) + 100 - cpu)
            net \(download) \(upload)
            """, previous: previous, date: end.addingTimeInterval(-Double(age)))
        }
        let baseline = try reading(age: 910, cpu: 0, download: 0, upload: 0)
        let old = try reading(age: 900, cpu: 100, download: 10000, upload: 20000, previous: baseline)
        let idle = try reading(age: 70, cpu: 0, download: 10000, upload: 20000, previous: old)
        let spike = try reading(age: 10, cpu: 90, download: 16000, upload: 23000, previous: idle)
        let latest = try reading(age: 0, cpu: 30, download: 16100, upload: 23200, previous: spike)
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let file = root.appending(path: "ServerSnapshot.json")
        defer { try? FileManager.default.removeItem(at: root) }
        var reloads = 0
        let publisher = WidgetPublisher(file: { file }, reload: { reloads += 1 })
        let start = try reading(age: 5, cpu: 0, download: 0, upload: 0)
        publisher.publish(ServerSnapshot(server: "Vault", sample: start), readings: [start])
        publisher.publish(ServerSnapshot(server: "Vault", sample: latest), readings: [baseline, old, idle, spike, latest])
        XCTAssertEqual(reloads, 2)
        let snapshot = try XCTUnwrap(ServerSnapshot.load(from: file))
        XCTAssertEqual(snapshot.speed, 30)
        XCTAssertEqual(snapshot.memoryCapacity, 100 * 1024)
        XCTAssertEqual(snapshot.diskCapacity, 1000 * 1024)
        let history = try XCTUnwrap(snapshot.history)
        XCTAssertEqual(history.cpu.count, 31)
        XCTAssertEqual(history.network.count, 31)
        XCTAssertEqual(history.cpu.compactMap { $0 }, [0, 90, try XCTUnwrap(latest.cpu)])
        XCTAssertEqual(history.network.compactMap { $0 }, [0, 150, 30])
        XCTAssertNil(history.network[28])
        XCTAssertEqual(history.averageCPU, 40)
        XCTAssertLessThan(try Data(contentsOf: file).count, 8192)
        publisher.clear()
        XCTAssertNil(ServerSnapshot.load(from: file))
    }

    @MainActor func testIndependentFingerprintsAndCancellation() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let auth = TestOwner()
        let access = AppLock(defaults: defaults) { auth }
        try await access.verifyChange("disabled")
        XCTAssertTrue(auth.requests.isEmpty)
        auth.allow = true
        await access.setChangeProtection(true)
        XCTAssertTrue(AppLock(defaults: defaults).protectsChanges)
        XCTAssertFalse(access.enabled)
        try await access.verifyChange("first")
        try await access.verifyChange("second")
        auth.allow = false
        do {
            try await access.verifyChange("rejected")
            XCTFail("Denied change proceeded")
        } catch is CancellationError {}
        await access.setChangeProtection(false)
        XCTAssertTrue(access.protectsChanges)
        XCTAssertEqual(auth.requests, [true, true, true, true, true])
        auth.touchIDAvailable = false
        do {
            try await access.verifyChange("unavailable")
            XCTFail("No fallback to password for changes")
        } catch { XCTAssertFalse(access.busy) }
    }

    func testReadOnlyRequestsFailClosed() throws {
        XCTAssertTrue(RemoteTool.Script.agent.permitsRead(try AgentRequest().input()))
        XCTAssertTrue(RemoteTool.Script.agent.permitsRead(try MonitorRequest(series: "host", period: .week).input()))
        XCTAssertTrue(RemoteTool.Script.vm.permitsRead(try JSONEncoder().encode(VMRequest(.inventory))))
        XCTAssertTrue(RemoteTool.Script.web.permitsRead(try JSONEncoder().encode(WebRequest(action: "backupPlan"))))
        XCTAssertFalse(RemoteTool.Script.web.permitsRead(try JSONEncoder().encode(WebRequest(action: "backup"))))
        XCTAssertFalse(RemoteTool.Script.vm.permitsRead(Data(#"{"op":"shutdown","action":"inventory"}"#.utf8)))
        for script in RemoteTool.Script.allCases {
            XCTAssertFalse(script.permitsRead(Data()))
            XCTAssertFalse(script.permitsRead(Data(#"{"op":"unknown","action":"unknown"}"#.utf8)))
        }
    }
}
