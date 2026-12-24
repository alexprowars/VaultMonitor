import Foundation
import Observation

/// Only connection preferences are stored. Automatic addresses are resolved at each login.
struct VMSSHProfile: Codable, Equatable, Sendable {
    var user = ""
    var port = 22
    var address = ""
    var keyID: UUID?
    var encrypted = false

    static func validIP(_ value: String, forwardedPort: Bool = false) -> Bool {
        guard !value.utf8.contains(0) else { return false }
        var ipv4 = in_addr()
        if inet_pton(AF_INET, value, &ipv4) == 1 {
            let ip = UInt32(bigEndian: ipv4.s_addr)
            let first = ip >> 24
            if first == 127 { return forwardedPort && value == "127.0.0.1" }
            return first != 0 && first < 224 && ip >> 16 != 0xa9fe
        }
        var ipv6 = in6_addr()
        guard inet_pton(AF_INET6, value, &ipv6) == 1 else { return false }
        let bytes = withUnsafeBytes(of: ipv6) { Array($0) }
        guard bytes[0] != 0xff, !(bytes[0] == 0xfe && bytes[1] & 0xc0 == 0x80) else { return false }
        if bytes.prefix(12).allSatisfy({ $0 == 0 }) { return forwardedPort && value == "::1" }
        return !(bytes.prefix(10).allSatisfy { $0 == 0 } && bytes[10] == 255 && bytes[11] == 255)
    }

    func validate() throws {
        guard !user.isEmpty else { throw Failure(tr("Enter the guest account name.")) }
        try Server(name: "VM", host: "guest", user: user, port: port).validate()
        guard address.isEmpty || Self.validIP(address, forwardedPort: port != 22) else {
            throw Failure(tr("Enter an IPv4 or IPv6 address reachable from the host."))
        }
    }

    func destination(_ detected: [String]) throws -> String {
        try validate()
        if !address.isEmpty { return address }
        let candidates = detected.filter { Self.validIP($0) }
        guard let ip = candidates.first(where: { !$0.contains(":") }) ?? candidates.first else {
            throw Failure(tr("No guest IP found. Enter it manually or check DHCP and QEMU Guest Agent."))
        }
        return ip
    }

    func endpoint(_ ip: String) -> String {
        user + "@" + (ip.contains(":") ? "[\(ip)]" : ip) + (port == 22 ? "" : ":\(port)")
    }
}

struct VMSSHLookup: Encodable, Sendable {
    let op = "sshInfo"
    let id, name: String
    let detect: Bool
    let stamp: String?

    init(_ guest: VMGuest, detect: Bool, checkBoot: Bool = false) {
        id = guest.id
        name = guest.name
        self.detect = detect
        stamp = checkBoot ? guest.stamp : nil
    }

    func resolve(on session: SSHSession) async throws -> [String] {
        let reply = try await session.execute(RemoteTool.python(.vm), timeout: 30, input: JSONEncoder().encode(self))
        return try JSONDecoder().decode([String].self, from: Data(reply.utf8)).filter { VMSSHProfile.validIP($0) }
    }
}

/// OpenSSH runs locally in the terminal. The inner ssh can only use the
/// current master's control socket, even if the host disconnects mid-login.
struct VMSSHLaunch {
    let arguments: [String]
    let transport: [String]
    let address: String
    let agent: ImportAgent?
    let endpoint: String

    static func alias(host: UUID, guest: UUID, port: Int) -> String {
        "vaultmonitor-\(host.uuidString)-\(guest.uuidString)-\(port)".lowercased()
    }

    init(profile: VMSSHProfile, guestID: String, detected: [String], session: SSHSession,
         trustFile: URL, agent: ImportAgent?, service: VMGuestService? = nil) throws {
        try session.requireWrite()
        let ip = try profile.destination(detected)
        guard let uuid = UUID(uuidString: guestID), guestID == uuid.uuidString.lowercased() else {
            throw Failure(tr("Invalid VM identifier."))
        }
        guard session.connected else { throw Failure(tr("The SSH connection is closed.")) }
        guard (profile.keyID != nil) == (agent != nil) else { throw Failure(tr("Key unavailable")) }
        let target = (ip.contains(":") ? "[\(ip)]" : ip) + ":\(profile.port)"
        let proxy = ["/usr/bin/ssh", "-W", target] + session.arguments(tty: false)
        let alias = Self.alias(host: session.profile.id, guest: uuid, port: profile.port)
        try FileManager.default.createDirectory(at: trustFile.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        var args = ["-F", "/dev/null", "-p", String(profile.port), "-l", profile.user,
                    "-o", "ProxyCommand=" + proxy.map(RemoteTool.quoted).joined(separator: " "),
                    "-o", "HostKeyAlias=" + alias, "-o", "UserKnownHostsFile=\"\(trustFile.path)\"",
                    "-o", "StrictHostKeyChecking=ask", "-o", "UpdateHostKeys=no", "-o", "CheckHostIP=no",
                    "-o", "ForwardAgent=no", "-o", "ClearAllForwardings=yes", "-o", "EscapeChar=none",
                    "-o", "ConnectTimeout=12", "-o", "ServerAliveInterval=15", "-o", "ServerAliveCountMax=2"]
        if agent != nil {
            args += ["-o", "IdentityAgent=SSH_AUTH_SOCK", "-o", "IdentityFile=none",
                     "-o", "PreferredAuthentications=publickey"]
        }
        transport = args
        address = ip
        args += ["-tt", "--", ip]
        if let service { args.append(try service.command(for: guestID)) }
        arguments = args
        endpoint = profile.endpoint(ip)
        self.agent = agent
    }

    var environment: [String: String] {
        var env = agent?.environment ?? [:]
        if agent == nil { env["SSH_AUTH_SOCK"] = ProcessInfo.processInfo.environment["SSH_AUTH_SOCK"] }
        env["SSH_ASKPASS_REQUIRE"] = "never"
        return env
    }
}
