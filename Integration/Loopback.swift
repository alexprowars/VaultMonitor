import Foundation

@main
struct Loopback {
    static func main() async {
        do { try await exercise() }
        catch { print("FAIL: \(error.localizedDescription)"); exit(1) }
    }

    static func exercise() async throws {
        let path = URL(filePath: CommandLine.arguments[1], directoryHint: .isDirectory)
        let key = try Data(contentsOf: path.appending(path: "client"))
        let hosts = path.appending(path: "known_hosts")
        var server = Server(name: "Loopback", host: "127.0.0.1", user: NSUserName(),
                            port: Int(CommandLine.arguments[2])!, keyID: UUID())
        let expected = CommandLine.arguments[3]
        let password = "test-passphrase"
        do {
            _ = try await ImportAgent(key: key, passphrase: "incorrect")
            throw Failure("Accepted an incorrect passphrase")
        } catch let failure as Failure where failure.message.contains("open the key") {
            print("Wrong passphrase rejected")
        }
        let session = try await SSHSession.open(server, privateKey: key, passphrase: password, trustFile: hosts) {
            $0.fingerprint == expected
        }
        defer { session.close() }
        guard try await session.execute("printf connected") == "connected" else { throw Failure("SSH output") }
        let pty = try await Command("/usr/bin/ssh", session.arguments(tty: true) + ["test -t 0 && printf terminal"]).result()
        guard try pty.checked().contains("terminal") else { throw Failure("PTY check") }
        print("Verified host key, imported key, SSH command and PTY")
        session.close()
        try await checkConfig(in: path, port: server.effectivePort, fingerprint: expected)
        server.keyID = nil
        let agent = try await ImportAgent(key: key, passphrase: password)
        defer { agent.stop() }
        let next = try await SSHSession.open(server, trustFile: hosts, systemAgentSocket: agent.environment["SSH_AUTH_SOCK"],
                                             configFile: URL(filePath: "/dev/null")) { _ in false }
        defer { next.close() }
        guard try await next.execute("printf agent") == "agent" else { throw Failure("Agent check") }
        print("Agent authentication and saved host key OK")
        next.close()
        let otherKey = try String(contentsOf: path.appending(path: "client.pub"), encoding: .utf8)
        let mismatch = try HostKey.parse("placeholder " + otherKey.split(separator: " ").prefix(2).joined(separator: " "), server: server)
        try mismatch.line.write(to: hosts, atomically: true, encoding: .utf8)
        do {
            _ = try await SSHSession.open(server, trustFile: hosts, systemAgentSocket: agent.environment["SSH_AUTH_SOCK"],
                                             configFile: URL(filePath: "/dev/null")) { _ in true }
            throw Failure("Changed host key accepted")
        } catch let failure as Failure where failure.message.contains("has changed") {
            print("Changed host key rejected")
        }
    }

    private static func checkConfig(in path: URL, port: Int, fingerprint: String) async throws {
        let config = path.appending(path: "config")
        let hosts = path.appending(path: "config_known_hosts")
        let settings = """
        Host plain-test
          IdentityFile "\(path.path)/plain"
        Host locked-test
          IdentityFile "\(path.path)/client"
        Host *-test
          HostName 127.0.0.1
          User \(NSUserName())
          Port \(port)
          IdentityAgent none
          IdentitiesOnly yes
          ControlMaster auto
          ControlPersist 1m
          RemoteCommand echo unavailable
        """
        try settings.write(to: config, atomically: true, encoding: .utf8)
        let plain = try Server(host: "ssh plain-test").prepared(portText: "", imported: false)
        let locked = try Server(name: "Encrypted", host: "locked-test").prepared(portText: "", imported: false)
        let session = try await SSHSession.open(plain, trustFile: hosts, configFile: config) {
            $0.server.host == "127.0.0.1" && $0.server.port == port && $0.fingerprint == fingerprint
        }
        defer { session.close() }
        guard try await session.execute("printf connected") == "connected" else { throw Failure("Config command") }
        let pty = try await Command("/usr/bin/ssh", session.arguments(tty: true) + ["test -t 0 && printf terminal"]).result()
        guard try pty.checked().contains("terminal") else { throw Failure("Config PTY") }
        session.close()
        print("Automatic SSH: alias only, host verification, plain IdentityFile without agent, command and PTY OK")
        do {
            _ = try await SSHSession.open(locked, trustFile: hosts, configFile: config, askPassphrase: { _ in nil }) { _ in false }
            throw Failure("Cancelled prompt proceeded")
        } catch is CancellationError {}
        do {
            _ = try await SSHSession.open(locked, trustFile: hosts, configFile: config,
                                          askPassphrase: { _ in "incorrect" }) { _ in false }
            throw Failure("Wrong passphrase accepted")
        } catch let failure as Failure where failure.message.contains("passphrase") {}
        let unlocked = try await SSHSession.open(locked, trustFile: hosts, configFile: config, askPassphrase: { target in
            try? await Task.sleep(for: .milliseconds(250))
            return target.id == locked.id ? "test-passphrase" : nil
        }) { _ in false }
        defer { unlocked.close() }
        guard try await unlocked.execute("printf connected") == "connected" else { throw Failure("Locked key") }
        print("Automatic SSH: encrypted IdentityFile, passphrase prompt, incorrect and correct passphrases OK")
    }
}
