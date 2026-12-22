import XCTest
@testable import VaultMonitor

final class VMTemplateTests: XCTestCase {
    let source = VMPool(id: "source", stamp: "source-stamp", name: "Linux", path: "/mnt/A/images",
                        active: true, auto: true, usable: true, capacity: 1e12, available: 9e11)
    let target = VMPool(id: "target", stamp: "target-stamp", name: "SSD", path: "/mnt/B/images",
                        active: true, auto: true, usable: true, capacity: 1e12, available: 9e11)

    func inventory(_ templates: [VMTemplate] = []) -> VMInventory {
        let network = VMNetwork(id: "net", stamp: "s", name: "default", mode: "nat", bridge: "", address: "",
                                dhcp: "", active: true, auto: true)
        let file = VMFile(id: "/mnt/A/images/linux.iso", pool: "source", stamp: "file", bytes: 4096, iso: true)
        return VMInventory(machines: [], networks: [network], pools: [source, target], files: [file], mounts: [],
                           bridges: [], snapshots: [], backups: [], jobs: [], templates: templates, writable: true,
                           root: true, kvm: true, supportsClipboard: false, snapshotOwner: nil, timestamp: 0)
    }

    func testBuiltinsApplyToTheSelectedHostWithoutGuessingAnImage() throws {
        for preset in VMTemplate.builtins {
            var draft = preset.draft(.create, inventory: inventory(), preferredPool: target.id)
            XCTAssertTrue(try draft.resolveTemplate(in: inventory()).isEmpty)
            XCTAssertEqual(draft.poolStamp, target.stamp)
            XCTAssertEqual(draft.network, "net")
            XCTAssertNil(draft.template)
            XCTAssertFalse(draft.start)
            XCTAssertTrue(draft.key.isEmpty && draft.name.isEmpty && draft.image.isEmpty)
            draft.name = "new-vm"
            XCTAssertThrowsError(try draft.change())
            if preset.windows { XCTAssertTrue(draft.efi && draft.size >= 64 && draft.memory >= 4096) }
            let copy = preset.draft(.newTemplate, inventory: inventory(), preferredPool: target.id)
            XCTAssertNoThrow(try copy.change())
        }
    }

    func testVirtioVideoChoiceSurvivesDeploymentAndEditing() throws {
        let preset = VMTemplate(id: "base", name: "Linux", stamp: "original", pool: source.id, virtioVideo: true)
        let data = inventory([preset])
        for action in [VMAction.create, .editTemplate] {
            let request = preset.draft(action, inventory: data, preferredPool: target.id)
            XCTAssertTrue(request.virtioVideo)
            XCTAssertTrue(request.settingsTemplate().virtioVideo)
        }
        XCTAssertFalse(VMRequest(.create).virtioVideo)
    }

    func testSettingsDoNotContainKeysOrRunFlags() throws {
        var request = VMRequest(.create)
        request.name = "Сервер Linux"
        request.mode = "cloud"
        request.installGuestAgent = true
        request.user = "operator"
        request.key = "DO_NOT_SAVE"
        request.start = true
        request.select(target)
        let preset = request.settingsTemplate()
        let change = try preset.change()
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: change.pythonRequest(.vm)) as? [String: Any])
        XCTAssertEqual(object["op"] as? String, "newTemplate")
        XCTAssertEqual(object["user"] as? String, "operator")
        XCTAssertEqual(object["installGuestAgent"] as? Bool, true)
        XCTAssertEqual(object["key"] as? String, "")
        XCTAssertEqual(object["start"] as? Bool, false)
        XCTAssertFalse(change.command.contains(request.name))
        XCTAssertFalse(change.detail.contains(request.key))
        XCTAssertTrue(request.start)
        XCTAssertEqual(request.key, "DO_NOT_SAVE")
        for bad in ["", " ", "dir/name", "dir\\name", "a\nb", String(repeating: "я", count: 81)] {
            XCTAssertThrowsError(try VMTemplate.validateName(bad))
        }
    }

    func testMissingResourcesAreNotSilentlyReplaced() throws {
        let preset = VMTemplate(id: "base", name: "Linux", stamp: "original", pool: source.id,
                                network: "missing", image: source.path + "/linux.iso", sourcePool: source.id,
                                imageStamp: "replaced", vncClipboard: true)
        let data = inventory([preset])
        var draft = preset.draft(.create, inventory: data, preferredPool: target.id)
        XCTAssertThrowsError(try draft.resolveTemplate(in: inventory()))
        XCTAssertEqual(try draft.resolveTemplate(in: data).count, 3)
        XCTAssertTrue(draft.network.isEmpty && draft.image.isEmpty && draft.sourcePool.isEmpty)
        XCTAssertFalse(draft.vncClipboard)
        XCTAssertThrowsError(try draft.change())
        var valid = preset
        valid.imageStamp = "file"
        var next = valid.draft(.create, inventory: inventory([valid]), preferredPool: "")
        _ = try next.resolveTemplate(in: inventory([valid]))
        XCTAssertEqual(next.imageStamp, "file")
    }

    func testDiskTemplateSourceAndDestinationAreIndependent() throws {
        let item = VMTemplate(id: "template-id", name: "Debian Ready", stamp: "original", pool: source.id,
                              mode: "template", cpu: 4, memory: 8192, driveCount: 2)
        let data = inventory([item])
        var draft = item.draft(.create, inventory: data, preferredPool: "")
        draft.select(target)
        draft.name = "from-template"
        draft.cpu = 6
        XCTAssertTrue(try draft.resolveTemplate(in: data).isEmpty)
        XCTAssertTrue(draft.image.isEmpty && draft.network.isEmpty)
        let change = try draft.change()
        XCTAssertTrue(change.detail.contains(VMTemplate.identityWarning))
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: change.pythonRequest(.vm)) as? [String: Any])
        XCTAssertEqual(object["pool"] as? String, target.id)
        XCTAssertEqual((object["template"] as? [String: String])?["pool"], source.id)
        XCTAssertEqual(object["cpu"] as? Int, 6)
        XCTAssertEqual(item.cpu, 4)
        draft.template = nil
        XCTAssertThrowsError(try draft.change())
        var deletion = item.draft(.deleteTemplate, inventory: data, preferredPool: target.id)
        XCTAssertTrue(try deletion.change().destructive)
        deletion.select(target)
        XCTAssertThrowsError(try deletion.change())
    }
}
