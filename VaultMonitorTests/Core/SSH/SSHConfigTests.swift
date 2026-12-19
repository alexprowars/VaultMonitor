import XCTest
@testable import VaultMonitor

@MainActor
final class SSHConfigTests: XCTestCase {
    private func options(_ server: Server, file: URL? = nil) throws -> [String] {
        try SSHSession.options(for: server, socket: "/tmp/example", trustFile: SSHSession.trustFile, configFile: file)
    }

    func testAliasOnlyUsesSystemConfigurationAndIdentitySelection() throws {
        for input in ["vault", "  ssh vault  "] {
            let profile = try Server(host: input).prepared(portText: "", imported: false)
            XCTAssertEqual(profile.host, "vault")
            XCTAssertEqual(profile.name, "vault")
            XCTAssertEqual(profile.address, "vault")
            XCTAssertTrue(profile.user.isEmpty)
            XCTAssertNil(profile.port)
            XCTAssertNil(profile.keyID)
            let args = try options(profile)
            for option in ["StrictHostKeyChecking=yes", "ForwardAgent=no", "ControlPersist=no",
                           "PermitLocalCommand=no", "ClearAllForwardings=yes"] {
                XCTAssertTrue(args.contains(option))
            }
            for option in ["-F", "-l", "-p", "BatchMode=yes", "IdentityAgent=SSH_AUTH_SOCK", "IdentityFile=none"] {
                XCTAssertFalse(args.contains(option))
            }
        }
    }

    func testOpenSSHResolvesOneAliasAndRereadsSettingsAtNextLogin() async throws {
        let directory = try SocketDirectory()
        let config = URL(filePath: directory.path + "/config")
        let included = URL(filePath: directory.path + "/overrides")
        try """
        Include "\(included.path)"
        Host dev-*
          User ops
          HostName %h.internal
          Port 2222
          IdentityFile ~/.ssh/custom
        """.write(to: config, atomically: true, encoding: .utf8)
        try "Host dev-1\n  User admin".write(to: included, atomically: true, encoding: .utf8)

        let profile = try Server(name: "Рабочий", host: "dev-1").prepared(portText: "", imported: false)
        let args = try options(profile, file: config)
        let first = try await SSHConfig.resolve(profile, options: args)
        XCTAssertEqual(first.server.address, "admin@dev-1.internal:2222")
        XCTAssertTrue(first.canScanHostKey)
        XCTAssertEqual(first.server.id, profile.id)
        XCTAssertEqual(first.server.name, profile.name)
        try "Host dev-1\n  Port 2223\n  ProxyJump jump.example".write(to: included, atomically: true, encoding: .utf8)
        let second = try await SSHConfig.resolve(profile, options: args)
        XCTAssertEqual(second.server.address, "ops@dev-1.internal:2223")
        XCTAssertFalse(second.canScanHostKey)
        XCTAssertEqual(profile.host, "dev-1")
        XCTAssertNil(profile.port)
    }

    func testUserAndExplicitPortOverrideConfigIncludingPort22() async throws {
        let directory = try SocketDirectory()
        let file = URL(filePath: directory.path + "/config")
        try "Host vault\n  HostName 192.0.2.1\n  Port 2222\n  User fallback"
            .write(to: file, atomically: true, encoding: .utf8)
        let profile = try Server(host: "ssh ops@vault").prepared(portText: "22", imported: false)
        let stored = SavedServer(profile)
        XCTAssertEqual(stored.value, profile)
        XCTAssertEqual(stored.port, 22)
        let resolved = try await SSHConfig.resolve(stored.value, options: options(stored.value, file: file))
        XCTAssertEqual(resolved.server.address, "ops@192.0.2.1")
        XCTAssertEqual(resolved.server.port, 22)
        let automatic = try Server(host: "vault").prepared(portText: "", imported: false)
        stored.update(automatic)
        XCTAssertNil(stored.value.port)
        XCTAssertEqual(stored.value.user, "")
        let inherited = try await SSHConfig.resolve(stored.value, options: options(stored.value, file: file))
        XCTAssertEqual(inherited.server.address, "fallback@192.0.2.1:2222")
    }

    func testDirectAddressAlsoWorksWithoutAnyUserConfig() async throws {
        let input = try Server(host: "192.0.2.1").prepared(portText: "", imported: false)
        let args = try options(input, file: URL(filePath: "/dev/null"))
        let endpoint = try await SSHConfig.resolve(input, options: args)
        XCTAssertEqual(endpoint.server.host, input.host)
        XCTAssertEqual(endpoint.server.user, NSUserName())
        XCTAssertEqual(endpoint.server.port, 22)
    }

    func testAddressIsNotAnArbitraryCommandAndImportIsOptIn() throws {
        for text in ["", "-V", "ssh -p 2222 db", "ssh -oProxyCommand=foo db", "ops@@db", "@db",
                     "ssh db;uname", "ssh db ls", "ssh user@db\nHost other", "user:secret@db"] {
            XCTAssertThrowsError(try Server(host: text).prepared(portText: "", imported: false))
        }
        let profile = Server(host: "ops@db", user: "root")
        XCTAssertThrowsError(try profile.prepared(portText: "", imported: false))
        for port in ["0", "65536", "abc", "-1"] {
            XCTAssertThrowsError(try Server(host: "db").prepared(portText: port, imported: false))
        }
        XCTAssertThrowsError(try Server(host: "db", user: "ops").prepared(portText: "", imported: true))
        let imported = Server(host: "db", user: "ops", keyID: UUID())
        XCTAssertNil(try imported.prepared(portText: "", imported: false).keyID)
        XCTAssertEqual(try imported.prepared(portText: "", imported: true).port, 22)
        XCTAssertThrowsError(try Server(host: "db", keyID: UUID()).prepared(portText: "", imported: true))
    }
}
