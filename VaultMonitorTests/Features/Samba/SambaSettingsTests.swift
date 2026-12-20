import XCTest
@testable import VaultMonitor

final class SambaSettingsTests: XCTestCase {
    private var options: [String:String] {
        ["ea support":"yes", "fruit:aapl":"yes", "fruit:veto_appledouble":"no",
         "fruit:resource":"file", "server smb encrypt":"if_required", "delete veto files":"yes",
         "veto files":"/.DS_Store/._*/", "valid users":"@smbgroup", "vfs objects":"catia fruit streams_xattr"]
    }

    private func share(overrides: [String]) -> SambaShare {
        SambaShare(name: "Media", options: ["path":"/srv/Media", "read only":"yes",
                   "valid users":"@smbgroup", "force user":"alex", "force group":"+smbgroup"],
                   editable: true, days: 0, overrides: overrides)
    }

    private var info: SambaInventory {
        SambaInventory(revision: "42", guest: "nobody", admin: true, running: true, mdns: false,
                       system: ["alex", "anna"], groups: ["smbgroup", "staff"], users: [],
                       shares: [share(overrides: ["force user","force group"])],
                       serverOptions: options, settingsEditable: true)
    }

    func testNewShareDefaultsToMacAndRespectsServerList() throws {
        var draft = SambaDraft(path: "/srv/Docs", serverUsers: info.setting("valid users"))
        XCTAssertTrue(draft.fruit)
        XCTAssertEqual(draft.accessMode, .inherit)
        var request = try draft.request(info)
        XCTAssertNil(request.fields?["valid users"])
        XCTAssertNil(request.fields?["force user"])
        XCTAssertEqual(request.fruit, true)
        XCTAssertEqual(request.fields?["fruit:metadata"], "stream")
        draft.fruit = false
        draft.accessMode = .everyone
        request = try draft.request(info)
        XCTAssertEqual(request.fruit, false)
        XCTAssertEqual(request.fields?["valid users"], "")
        draft.accessMode = .list
        draft.lists["valid users"] = "@unknown"
        XCTAssertThrowsError(try draft.request(info))
        draft.lists["valid users"] = "@staff, anna"
        XCTAssertEqual(try draft.request(info).fields?["valid users"], "@staff anna")
    }

    func testIdentityAndAccessInheritanceAreIndependent() throws {
        var draft = SambaDraft(share: info.shares[0])
        XCTAssertFalse(draft.fruit)
        XCTAssertEqual(draft.accessMode, .inherit)
        XCTAssertEqual(draft.forceGroup, "+smbgroup")
        XCTAssertThrowsError(try draft.request(info))
        draft.forceUser = nil
        draft.forceGroup = ""
        draft.accessMode = .list
        let request = try draft.request(info)
        XCTAssertNil(request.fruit)
        XCTAssertEqual(request.inherit, ["force user"])
        XCTAssertEqual(request.fields, ["valid users":"@smbgroup", "force group":""])
        draft.forceUser = "root"
        XCTAssertThrowsError(try draft.request(info))
        draft.forceUser = "anna"
        draft.forceGroup = "+unknown"
        XCTAssertThrowsError(try draft.request(info))
        draft.forceGroup = "+staff"
        XCTAssertEqual(try draft.request(info).fields?["force group"], "+staff")
        draft = SambaDraft(share: share(overrides: ["valid users"]))
        XCTAssertEqual(draft.accessMode, .list)
        XCTAssertNil(draft.forceUser)
        draft.accessMode = .inherit
        XCTAssertEqual(try draft.request(info).inherit, ["valid users"])
    }

    @MainActor func testServerValidUsers() throws {
        let vm = SambaSettingsViewModel(info: info)
        XCTAssertTrue(vm.changes.isEmpty)
        XCTAssertEqual(vm.inheritedShares, ["Media"])
        vm.validUsers = ""
        XCTAssertNotNil(vm.warning)
        vm.unrestricted = true
        XCTAssertEqual(vm.changes, ["valid users":""])
        vm.addPrincipal("@smbgroup")
        vm.addPrincipal("@smbgroup")
        vm.addPrincipal("anna")
        XCTAssertEqual(vm.changes, ["valid users":"@smbgroup anna"])
        let change = try vm.change()
        XCTAssertTrue(change.detail.contains("Media"))
        XCTAssertTrue(change.detail.contains("@smbgroup anna"))
        XCTAssertFalse(change.command.contains("@smbgroup anna"))
        vm.validUsers = "@missing"
        XCTAssertThrowsError(try vm.change())
    }

    @MainActor func testServerSettingsDiffAndValidation() throws {
        let vm = SambaSettingsViewModel(info: info)
        XCTAssertTrue(vm.appleDoubleConflict)
        vm.patterns.removeAll()
        XCTAssertEqual(vm.changes, ["veto files":""])
        vm.input = "/Thumbs.db/*.tmp/Thumbs.db/"
        vm.addPatterns()
        XCTAssertEqual(vm.changes, ["veto files":"/Thumbs.db/*.tmp/"])
        vm.input = "a\n[section]"
        vm.addPatterns()
        XCTAssertNotNil(vm.issue)
        XCTAssertThrowsError(try vm.change())
        vm.input = ""
        vm.encryption = "required"
        vm.maximum = "SMB2_10"
        XCTAssertThrowsError(try vm.change())
        vm.maximum = "SMB3_11"
        vm.appleDouble = true
        XCTAssertEqual(vm.changes["fruit:veto_appledouble"], "yes")
        XCTAssertNoThrow(try vm.change())
        var locked = info
        locked.settingsEditable = false
        let readOnly = SambaSettingsViewModel(info: locked)
        readOnly.apple.toggle()
        XCTAssertThrowsError(try readOnly.change())
    }
}
