import XCTest
@testable import VaultMonitor

final class SSHTests: XCTestCase {
    func testHostValidationAndImportedKeyIsolation() throws {
        var server = Server(name: "Web", host: "2001:db8::1", user: "ops", port: 2222, keyID: UUID())
        XCTAssertEqual(server.address, "ops@[2001:db8::1]:2222")
        let args = try SSHSession.options(for: server, socket: "/tmp/example", trustFile: SSHSession.trustFile)
        for option in ["BatchMode=yes", "IdentityAgent=SSH_AUTH_SOCK", "IdentityFile=none",
                       "ForwardAgent=no", "StrictHostKeyChecking=yes"] {
            XCTAssertTrue(args.contains(option))
        }
        for host in ["-V", "example.com\nHost *", "x;id", "ops@host", "host:80", "10.0.0.0/8", "a,b", ""] {
            server.host = host
            XCTAssertThrowsError(try server.validate())
        }
        server.host = "db-01.example.net"
        server.port = 0
        XCTAssertThrowsError(try server.validate())
        server.port = 22
        server.user = "-oProxyCommand"
        XCTAssertThrowsError(try server.validate())
    }

    func testTrustOnlySelectedKeyAndDestination() throws {
        let server = Server(name: "DB", host: "Db.internal", user: "ops", port: 2202)
        let key = try HostKey.parse("* ssh-rsa ZGVm\nunrelated ssh-ed25519 YWJj\n", server: server)
        XCTAssertEqual(key.fingerprint, "SHA256:ungWv48Bz+pBQUDeXa4iI7ADYaOWF3qctBD/YfIAFa0")
        XCTAssertEqual(key.line, "[db.internal]:2202 ssh-ed25519 YWJj\n")
        XCTAssertThrowsError(try HostKey.parse("invalid output", server: server))
        let temporary = try SocketDirectory()
        let file = URL(filePath: temporary.path + "/known_hosts")
        try key.trust(in: file)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), key.line)
    }
}
