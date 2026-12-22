import XCTest
import Network
@testable import VaultMonitor

final class SambaTests: XCTestCase {
    let user = SambaUser(name: "alex", uid: 1000, groups: ["team"], locked: false)
    var inventory: SambaInventory {
        SambaInventory(revision: "42", guest: "nobody", admin: true, running: true, mdns: false,
                       system: ["alex"], groups: ["team"], users: [user], shares: [])
    }

    func testSidebarPositionAndAddress() throws {
        let pages = SidebarPreferences.pages
        XCTAssertEqual(pages[try XCTUnwrap(pages.firstIndex(of: .storage)) + 1], .samba)
        XCTAssertEqual(SMBAddress.url(host: "vault", share: "Media")?.absoluteString, "smb://vault/Media")
        let target = try XCTUnwrap(SMBAddress.url(host: "vault", share: "My #1"))
        XCTAssertEqual(target.absoluteString, "smb://vault/My%20%231")
        XCTAssertTrue(SMBAddress.matches(try XCTUnwrap(URL(string: "smb://alex@Vault/My%20%231/")), target))
        XCTAssertFalse(SMBAddress.matches(try XCTUnwrap(URL(string: "smb://other/My%20%231")), target))
        XCTAssertFalse(SMBAddress.matches(try XCTUnwrap(URL(string: "smb://vault/My%20%231/sub")), target))
        XCTAssertNotNil(SMBAddress.url(host: "2001:db8::1", share: "Музыка"))
        XCTAssertNil(SMBAddress.url(host: "user:secret@vault", share: "Media"))
        XCTAssertNil(SMBAddress.url(host: "vault", share: "../Private"))
    }

    func testAccessRulesAndFilesystem() {
        var fields = ["valid users":"@team","available":"yes","read list":"alex","write list":"@team"]
        func share() -> SambaShare { SambaShare(name: "Media", options: fields, editable: true, days: 0) }
        XCTAssertEqual(share().access(user, guestName: "nobody"), .write)
        fields["write list"] = ""
        XCTAssertEqual(share().access(user, guestName: "nobody"), .read)
        fields["invalid users"] = "@team"
        if case .blocked = share().access(user, guestName: "nobody") {} else { XCTFail("Deny must take priority") }
        fields["invalid users"] = ""
        fields["valid users"] = "%S"
        XCTAssertEqual(share().access(user, guestName: "nobody"), .unknown)
        let check = SMBCheck(identity: "alex", modes: 5, directory: true, user: user, groups: user.groups)
        XCTAssertTrue(check.result(for: .write).contains("ACL"))
        XCTAssertEqual(check.result(for: .blocked("denied")), "denied")
    }

    func testShareDraftIsRestrictedAndDetectsInvalidInput() throws {
        var draft = SambaDraft(path: "/srv/Media")
        XCTAssertThrowsError(try draft.request(inventory))
        draft.lists["valid users"] = "@team"
        draft.fruit = true
        draft.recycle = true
        draft.days = "12"
        let req = try draft.request(inventory)
        XCTAssertEqual(req.fields?["read only"], "yes")
        XCTAssertEqual(req.fields?["guest ok"], "no")
        XCTAssertEqual(req.days, 12)
        draft.days = "-1"
        XCTAssertThrowsError(try draft.request(inventory))
        draft.days = "0"
        draft.path = "/srv/media\n[Injected]"
        XCTAssertThrowsError(try draft.request(inventory))
        draft.path = "/srv/Media"
        draft.name = "global"
        XCTAssertThrowsError(try draft.request(inventory))
    }

    @MainActor func testBonjourShareNames() {
        let record = NWTXTRecord(["dk0":"adVN=My Mac,adVF=0x82", "dk1":"adVF=0x82,adVN=Backup", "sys":"adVF=0x100"])
        XCTAssertEqual(SambaBonjourView.shares(record), ["Backup", "My Mac"])
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "NSBonjourServices") as? [String], ["_adisk._tcp"])
    }

    func testTimeMachineAndSecretTransport() throws {
        var draft = SambaDraft(machine: true)
        XCTAssertThrowsError(try draft.request(inventory))
        draft.user = "alex"
        draft.limit = "2t"
        XCTAssertEqual(try draft.request(inventory).fields?["fruit:time machine max size"], "2T")
        draft.limit = "-5G"
        XCTAssertThrowsError(try draft.request(inventory))
        let secret = "sample-value-567"
        let request = SambaRequest(action: "password", user: "alex", password: secret)
        let change = try request.change("Reset", "alex")
        XCTAssertFalse((change.command + change.detail + change.title).contains(secret))
        XCTAssertTrue(String(decoding: try change.pythonRequest(.samba), as: UTF8.self).contains(secret))
    }
}
