import XCTest
@testable import VaultMonitor

final class VMTuningTests: XCTestCase {
    private func report(_ current: VMTuning? = nil, editable: Bool = true, unified: Bool = true,
                        controllers: [String] = ["cpu", "io", "memory"], tc: Bool = true) -> VMResourceInfo {
        let host = VMHostResources(stamp: "topology", hostModel: "EPYC",
                                   models: ["host-passthrough", "host-model", "EPYC", "default"],
                                   cores: [.init(socket: 0, core: 0, threads: [0, 4]),
                                           .init(socket: 1, core: 0, threads: [2, 6])],
                                   maximum: 8, unified: unified, tc: tc, controllers: controllers)
        return VMResourceInfo(host: host, locked: [], disks: ["vda", "vdb"], nics: ["default"],
                              editable: editable, cpu: current == nil ? nil : 2,
                              memory: current == nil ? nil : 4096, tuning: current)
    }

    func testPhysicalCoreAndIndividualThreadAssignments() {
        var settings = VMTuning()
        settings.togglePins([4, 0], at: 1, cpuCount: 2)
        XCTAssertEqual(settings.pins, [[], [0, 4]])
        XCTAssertEqual(settings.pinSelection([0, 4], at: -1, cpuCount: 2), .some)
        settings.togglePins([0], at: -1, cpuCount: 2)
        XCTAssertEqual(settings.pins, [[0], [0, 4]])
        XCTAssertEqual(settings.pinSelection([0], at: -1, cpuCount: 2), .all)
        settings.togglePins([0], at: -1, cpuCount: 2)
        XCTAssertEqual(settings.pins, [[], [4]])
        settings.togglePins([4], at: 1, cpuCount: 2)
        XCTAssertEqual(settings.pins, [])
        settings.setPins([2, 6, 2], at: -1, cpuCount: 2)
        settings.setPins([17], at: 999, cpuCount: 2)
        XCTAssertEqual(settings.pins, [[2, 6], [2, 6]])
        settings.setPins([], at: -1, cpuCount: 2)
        XCTAssertEqual(settings.pins, [])
    }

    func testVerifyHostResourcesBeforeSaving() throws {
        let host = report()
        func verify(_ tuning: VMTuning, against info: VMResourceInfo) throws {
            try tuning.validate(cpu: 2, memory: 4096, report: info)
        }
        let valid = VMTuning(model: "EPYC", pins: [[0, 4], [2, 6]], shares: 1, percent: 200, softMiB: 4096, weight: 100)
        try verify(valid, against: host)
        XCTAssertThrowsError(try verify(valid, against: report(unified: false)))
        XCTAssertThrowsError(try verify(valid, against: report(controllers: [])))
        XCTAssertThrowsError(try valid.validate(cpu: 12, memory: 4096, report: host))
        XCTAssertThrowsError(try valid.validate(cpu: 1, memory: 4096, report: host))
        for bad in [VMTuning(model: "unknown"), VMTuning(pins: [[1]]), VMTuning(shares: 10001),
                    VMTuning(percent: 201), VMTuning(weight: 99), VMTuning(softMiB: 4097),
                    VMTuning(disks: [.init(readIOPS: -1)]), VMTuning(nics: [.init(send: -1)])] {
            XCTAssertThrowsError(try verify(bad, against: host))
        }
        XCTAssertThrowsError(try verify(VMTuning(nics: [.init(send: 1)]), against: report(tc: false)))
        try verify(valid, against: report(valid, controllers: []))
    }

    func testEditReadsExistingVMAndTransmitsDeviceLimits() throws {
        let tuning = VMTuning(model: "host-model", pins: [[], [2, 6]], shares: 320, percent: 90, softMiB: 768, weight: 500,
                              disks: [.init(), .init(write: 40, readIOPS: 900)], nics: [.init(receive: 500, send: 250)])
        var edit = VMRequest(.edit, subject: "debian")
        let data = report(tuning)
        edit.setResources(data)
        XCTAssertEqual(edit.memory, 4096)
        XCTAssertEqual(edit.tuning, tuning)
        XCTAssertThrowsError(try edit.verifyResources(report(tuning, editable: false)))
        edit.resourceStamp = "stale"
        XCTAssertThrowsError(try edit.verifyResources(data))
        edit.setResources(data)
        try edit.verifyResources(data)
        let change = try edit.change()
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: change.pythonRequest(.vm)) as? [String: Any])
        XCTAssertEqual(object["resourceStamp"] as? String, "topology")
        let value = try JSONSerialization.data(withJSONObject: XCTUnwrap(object["tuning"]))
        XCTAssertEqual(try JSONDecoder().decode(VMTuning.self, from: value), tuning)
        XCTAssertTrue(change.detail.contains("90%"))
        XCTAssertTrue(change.detail.contains("vCPU 1"))
        XCTAssertTrue(change.detail.contains("900 / 0 IOPS"))
    }

    func testResizeAndResetKeepUnrelatedSettings() throws {
        let tuning = VMTuning(model: "EPYC", pins: [[0], [6]], shares: 250, percent: 75, softMiB: 500, weight: 150,
                              disks: [.init(write: 40)], nics: [.init(send: 500)])
        let data = report(tuning, controllers: ["memory"])
        var edit = VMRequest(.edit)
        edit.setResources(data)
        XCTAssertTrue(edit.tuning.hasUnavailableWeightsOrLimits(data))
        edit.tuning.clearUnavailableLimits(data)
        XCTAssertFalse(edit.tuning.hasUnavailableWeightsOrLimits(data))
        edit.cpu = 1
        try edit.verifyResources(data)
        XCTAssertEqual(edit.tuning.pins, [[0]])
        XCTAssertEqual(edit.tuning.softMiB, 500)
        XCTAssertEqual(edit.tuning.disks, tuning.disks)
        XCTAssertEqual(edit.tuning.nics, tuning.nics)
        XCTAssertEqual(edit.tuning.shares + edit.tuning.weight + edit.tuning.percent, 0)
    }

    func testTemplateCarriesLimitsAndDropsDisconnectedAdapter() throws {
        let tuning = VMTuning(model: "EPYC", pins: [[0, 4]], disks: [.init(read: 32)], nics: [.init(send: 100)])
        let item = VMTemplate(id: "id", name: "Linux", stamp: "v1", pool: "pool", network: "missing", tuning: tuning)
        let data = VMInventory(machines: [], networks: [], pools: [], files: [], mounts: [], bridges: [], snapshots: [],
                               backups: [], jobs: [], templates: [item], writable: true, root: true, kvm: true,
                               supportsClipboard: true, snapshotOwner: nil, timestamp: 0)
        var draft = item.draft(.create, inventory: data, preferredPool: "")
        XCTAssertEqual(draft.tuning, tuning)
        XCTAssertEqual(try draft.resolveTemplate(in: data).count, 1)
        XCTAssertTrue(draft.tuning.nics.isEmpty)
        draft.setResources(report())
        draft.tuning.disks.append(.init())
        try draft.verifyResources(report())
        XCTAssertEqual(draft.settingsTemplate().tuning.disks, tuning.disks)
        XCTAssertEqual(draft.tuning.pins, tuning.pins)
        XCTAssertEqual(draft.tuning.model, "EPYC")
    }
}
