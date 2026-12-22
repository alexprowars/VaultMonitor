import XCTest
@testable import VaultMonitor

final class VMSSHTests: XCTestCase {
    private func guest() throws -> VMGuest {
        try JSONDecoder().decode(VMGuest.self, from: Data("""
        {"id":"017fd297-0ae9-450d-bdeb-12481d869ce1","stamp":"token","name":"lab","state":"running","boot":1,
         "active":true,"persistent":true,"auto":true,"serial":true,"cpu":2,"memory":2048,
         "networks":["default"],"disks":[],"sshUser":"debian"}
        """.utf8))
    }

    func testFreshAddressesAndManualSelection() throws {
        let auto = VMSSHProfile(user: "user", port: 2222)
        XCTAssertEqual(try auto.destination(["fd00::2", "10.1.1.3"]), "10.1.1.3")
        XCTAssertEqual(try auto.destination(["10.1.1.4"]), "10.1.1.4")
        XCTAssertEqual(try auto.destination(["::1", "fd00::2"]), "fd00::2")
        XCTAssertEqual(auto.endpoint("fd00::2"), "user@[fd00::2]:2222")
        XCTAssertThrowsError(try auto.destination([]))
        let fixed = VMSSHProfile(user: "user", address: "192.168.10.2")
        XCTAssertEqual(try fixed.destination(["10.0.0.1"]), "192.168.10.2")
        XCTAssertEqual(try fixed.destination([]), "192.168.10.2")
        XCTAssertEqual(fixed.endpoint(fixed.address), "user@192.168.10.2")
    }

    func testRejectsUnusableAddressesAndShellSyntax() {
        for address in ["0.0.0.0", "127.0.0.1", "224.0.0.1", "255.255.255.255", "169.254.1.1",
                        "::", "::1", "fe80::a", "fe80::1%en0", "::ffff:7f00:1", "ff00::a",
                        "host", "-V", "192.168.1.1:22", "10.1.1.1\0", "10.1.1.1\n", "$(hostname)", "1.1.1.1;exit"] {
            XCTAssertThrowsError(try VMSSHProfile(user: "user", address: address).validate(), address)
            XCTAssertThrowsError(try VMSSHProfile(user: "user").destination([address]), address)
        }
        XCTAssertThrowsError(try VMSSHProfile(user: "test", port: 2222).destination(["127.0.0.1"]))
        for user in ["", "-oProxyCommand=test", "root@server", "a b", "a\nb", "'x'", "user;exit"] {
            XCTAssertThrowsError(try VMSSHProfile(user: user).validate())
        }
        for port in [-1, 0, 65536] { XCTAssertThrowsError(try VMSSHProfile(user: "test", port: port).validate()) }
    }

    @MainActor func testPreferencesAndHostKeysAreScopedToHostAndGuest() throws {
        let guest = try guest()
        let id = try XCTUnwrap(UUID(uuidString: guest.id))
        let host = UUID(), different = UUID()
        let suite = "GuestSettings-\(UUID().uuidString)"
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let ssh = VMSSHController(preferences: prefs, trustFile: SSHSession.trustFile)
        XCTAssertEqual(ssh.profile(for: guest, host: host).user, "debian")
        let manual = VMSSHProfile(user: "ops", port: 2202, address: "fd00::2", keyID: UUID(), encrypted: true)
        try ssh.save(manual, for: guest, host: host)
        let reopened = VMSSHController(preferences: prefs, trustFile: SSHSession.trustFile)
        XCTAssertEqual(reopened.profile(for: guest, host: host), manual)
        XCTAssertEqual(reopened.profile(for: guest, host: different), .init(user: "debian"))
        let alias = VMSSHLaunch.alias(host: host, guest: id, port: 22)
        XCTAssertNotEqual(alias, VMSSHLaunch.alias(host: different, guest: id, port: 22))
        XCTAssertNotEqual(alias, VMSSHLaunch.alias(host: host, guest: different, port: 22))
        XCTAssertNotEqual(alias, VMSSHLaunch.alias(host: host, guest: id, port: 2222))
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(manual)) as? [String: Any]
        XCTAssertEqual(Set(try XCTUnwrap(json).keys), ["user", "port", "address", "keyID", "encrypted"])
        let request = try JSONSerialization.jsonObject(with: JSONEncoder().encode(VMSSHLookup(guest, detect: true))) as? [String: Any]
        XCTAssertEqual(Set(try XCTUnwrap(request).keys), ["op", "name", "id", "detect"])
    }
}
