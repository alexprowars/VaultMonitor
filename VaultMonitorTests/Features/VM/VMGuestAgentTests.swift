import XCTest
@testable import VaultMonitor

final class VMGuestAgentTests: XCTestCase {
    let id = "017fd297-0ae9-450d-bdeb-12481d869ce1"

    private func guest(_ state: String = "running") throws -> VMGuest {
        try JSONDecoder().decode(VMGuest.self, from: Data("""
        {"id":"\(id)","stamp":"token","name":"lab","state":"\(state)","boot":1,
         "active":true,"persistent":true,"auto":false,"serial":true,"cpu":2,"memory":2048,
         "networks":[],"disks":[],"agentChannel":"missing","agentConfig":"missing"}
        """.utf8))
    }

    func testChannelRequirementsAndPowerState() throws {
        var running = try guest()
        XCTAssertFalse(running.canAddAgentChannel)
        for action in [VMGuestService.install, .start, .restart] {
            XCTAssertThrowsError(try action.validate(running))
        }
        XCTAssertNoThrow(try VMGuestService.diagnose.validate(running))
        XCTAssertNoThrow(try VMGuestService.remove.validate(running))
        running.agentChannel = .ready
        for action in VMGuestService.allCases { XCTAssertNoThrow(try action.validate(running)) }
        running.guestAgent = true
        XCTAssertEqual(running.agentStatus, tr("Connected"))
        var off = try guest("off")
        XCTAssertTrue(off.canAddAgentChannel)
        off.agentConfig = .conflict
        XCTAssertFalse(off.canAddAgentChannel)
        for action in VMGuestService.allCases { XCTAssertThrowsError(try action.validate(off)) }
    }

    func testServiceCommandAndLookupAreScopedToOneGuestBoot() throws {
        let vm = try guest()
        let lookup = VMSSHLookup(vm, detect: false, checkBoot: true)
        XCTAssertEqual(lookup.stamp, vm.stamp)
        XCTAssertEqual(lookup.id, id)
        for action in VMGuestService.allCases {
            let cmd = try action.command(for: id)
            XCTAssertTrue(cmd.hasSuffix(" vaultmonitor " + action.rawValue + " " + id))
            XCTAssertTrue(cmd.contains("/sys/class/dmi/id/product_uuid"))
            XCTAssertTrue(cmd.contains("org.qemu.guest_agent.0"))
            XCTAssertThrowsError(try action.command(for: id + " ; id"))
            XCTAssertThrowsError(try action.command(for: ""))
        }
        XCTAssertThrowsError(try VMRequest(.agentInfo, vm).change())
        XCTAssertTrue(VMGuestService.remove.destructive)
        XCTAssertTrue(VMGuestService.stop.destructive)
    }

    func testCloudInitIsOptInAndNeedsNetwork() throws {
        var r = VMRequest(.create)
        r.mode = "cloud"
        r.name = "linux"
        r.pool = "pool"
        r.image = "/mnt/SSD/cloud.img"
        r.key = "ssh-ed25519 " + Data(repeating: 1, count: 51).base64EncodedString()
        XCTAssertFalse(r.installGuestAgent)
        XCTAssertNoThrow(try r.change())
        r.installGuestAgent = true
        XCTAssertThrowsError(try r.change())
        r.network = "default"
        let change = try r.change()
        XCTAssertTrue(change.detail.contains("QEMU Guest Agent"))
        XCTAssertFalse(change.detail.contains(r.key))
        r.mode = "import"
        let clean = try XCTUnwrap(JSONSerialization.jsonObject(with: r.change().pythonRequest(.vm)) as? [String: Any])
        XCTAssertEqual(clean["installGuestAgent"] as? Bool, false)
    }

    func testCapabilitiesAndWindowsImageSelection() throws {
        let partial = VMGuestAgentInfo(version: "9", commands: ["guest-exec", "guest-fstrim"])
        XCTAssertEqual(partial.capabilities, ["TRIM"])
        XCTAssertNotNil(ISORequest.link(VMGuestAgentInfo.virtioISO))
        let vm = try guest("off")
        var request = VMRequest(.agentISO, vm)
        XCTAssertThrowsError(try request.change())
        request.select(VMFile(id: "/mnt/data/virtio-win.iso", pool: "pool", stamp: "hash", bytes: 42, iso: true))
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: request.change().pythonRequest(.vm)) as? [String: Any])
        XCTAssertEqual(payload["op"] as? String, "agentISO")
        XCTAssertEqual(payload["stamp"] as? String, "token")
        XCTAssertEqual(payload["sourcePool"] as? String, "pool")
        XCTAssertEqual(payload["imageStamp"] as? String, "hash")
    }
}
