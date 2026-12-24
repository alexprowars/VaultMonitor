import CryptoKit
import Foundation

struct HostKey: Identifiable, Sendable {
    let server: Server
    let type: String
    let encoded: String
    let fingerprint: String
    var id: String { fingerprint }
    var line: String {
        let host = server.host.lowercased()
        return (server.effectivePort == 22 ? host : "[\(host)]:\(server.effectivePort)") + " \(type) \(encoded)\n"
    }

    static func parse(_ response: String, server: Server) throws -> HostKey {
        try server.validate()
        let rows = response.split(whereSeparator: \.isNewline).map { $0.split(whereSeparator: \.isWhitespace) }
        for kind in ["ssh-ed25519", "ecdsa-sha2-nistp256", "ssh-rsa"] {
            guard let row = rows.first(where: { $0.count == 3 && $0[1] == kind }),
                  let data = Data(base64Encoded: String(row[2])), !data.isEmpty else { continue }
            let digest = Data(SHA256.hash(data: data)).base64EncodedString().replacingOccurrences(of: "=", with: "")
            return HostKey(server: server, type: kind, encoded: String(row[2]), fingerprint: "SHA256:" + digest)
        }
        throw Failure(tr("Could not retrieve the server’s public key."))
    }

    static func request(for server: Server) async throws -> HostKey {
        try server.validate()
        let scan = try await Command("/usr/bin/ssh-keyscan", ["-T", "6", "-p", String(server.effectivePort),
                                                                 "-t", "ed25519,ecdsa,rsa", server.host]).result()
        return try parse(scan.checked(), server: server)
    }

    func trust(in file: URL) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])
        var contents = Data()
        if manager.fileExists(atPath: file.path) { contents = try Data(contentsOf: file) }
        contents.append(contentsOf: line.utf8)
        try contents.write(to: file, options: .atomic)
    }
}

/// One authenticated master per active profile. All operations, including the PTY,
/// use the same local control socket. A child must never reconnect by itself.
final class SSHSession: Identifiable, Sendable {
    let id = UUID()
    let server: Server
    let profile: Server
    let needsPhrase: Bool
    private let directory: SocketDirectory
    private let master: Command
    private let requests = SSHRequests()
    private var socket: String { directory.path + "/master" }
    var connected: Bool { master.process.isRunning }

    static var trustFile: URL {
        URL.applicationSupportDirectory.appending(path: "VaultMonitor/known_hosts")
    }

    static func options(for server: Server, socket: String, trustFile: URL, configFile: URL? = nil) throws -> [String] {
        try server.validate()
        let hosts = "UserKnownHostsFile=\"\(trustFile.path)\" ~/.ssh/known_hosts ~/.ssh/known_hosts2"
        let common = ["-S", socket, "-o", "ServerAliveInterval=15", "-o", "ServerAliveCountMax=2",
                      "-o", "PreferredAuthentications=publickey", "-o", "StrictHostKeyChecking=yes",
                      "-o", "UpdateHostKeys=no", "-o", "ForwardAgent=no", "-o", "ClearAllForwardings=yes",
                      "-o", hosts]
        if server.keyID != nil {
            // Imported identities live in a private agent and must stay isolated.
            return common + ["-F", "/dev/null", "-p", String(server.effectivePort), "-l", server.user,
                             "-o", "ConnectTimeout=10", "-o", "BatchMode=yes",
                             "-o", "IdentityAgent=SSH_AUTH_SOCK", "-o", "IdentityFile=none"]
        }

        // Without -F, system SSH reads its normal user and system config files.
        // Explicit -l/-p win over config. Never force an identity or agent here.
        var args = common
        if let configFile { args += ["-F", configFile.path] }
        if !server.user.isEmpty { args += ["-l", server.user] }
        if let port = server.port { args += ["-p", String(port)] }
        return args + ["-o", "BatchMode=no", "-o", "NumberOfPasswordPrompts=1",
                       "-o", "PasswordAuthentication=no", "-o", "KbdInteractiveAuthentication=no",
                       "-o", "ControlPersist=no", "-o", "StdinNull=no", "-o", "ForkAfterAuthentication=no",
                       "-o", "PermitLocalCommand=no", "-o", "RemoteCommand=none", "-o", "SessionType=default"]
    }

    init(server: Server, profile: Server, needsPhrase: Bool, directory: SocketDirectory, master: Command) {
        self.profile = profile
        self.needsPhrase = needsPhrase
        self.server = server
        self.directory = directory
        self.master = master
    }

    static func open(_ server: Server, privateKey: Data? = nil, passphrase: String = "",
                     trustFile: URL = trustFile, systemAgentSocket: String? = nil, configFile: URL? = nil,
                     askPassphrase: @Sendable (Server) async -> String? = { _ in nil },
                     verify: @Sendable (HostKey) async -> Bool) async throws -> SSHSession {
        try server.validate()
        guard (server.keyID != nil) == (privateKey != nil) else {
            throw Failure(tr("The profile’s private key is unavailable."))
        }
        let directory = try SocketDirectory()
        let socket = directory.path + "/master"
        let args = try options(for: server, socket: socket, trustFile: trustFile, configFile: configFile)
        var destination = server
        var direct = true
        var agent: ImportAgent?
        var pipe: PassphrasePipe?
        defer { agent?.stop(); pipe?.close() }
        var env: [String: String] = [:]
        if let privateKey {
            let temporary = try await ImportAgent(key: privateKey, passphrase: passphrase)
            agent = temporary
            env = temporary.environment
        } else {
            if let systemAgentSocket { env["SSH_AUTH_SOCK"] = systemAgentSocket }
            let resolved = try await SSHConfig.resolve(server, options: args, environment: env)
            destination = resolved.server
            direct = resolved.canScanHostKey
            let prompt = try PassphrasePipe(in: directory.path, purpose: .systemKey)
            pipe = prompt
            env["SSH_ASKPASS_REQUIRE"] = "force"
            env["SSH_ASKPASS"] = prompt.helper
        }

        for attempt in 0...1 {
            try Task.checkCancellation()
            // The input pipe closes on app exit, even after a crash. This also ends the master.
            let master = try Command("/usr/bin/ssh", args + ["-M", "-T", "--", server.host, "exec cat >/dev/null"],
                                     environment: env, keepInput: true)
            var suppliedPhrase = false
            for _ in 0..<400 {
                try Task.checkCancellation()
                if !master.process.isRunning { break }
                if let pipe, !suppliedPhrase, pipe.requested {
                    // Pause the same authentication attempt while the sheet is visible.
                    guard let phrase = await askPassphrase(destination) else { throw CancellationError() }
                    try Task.checkCancellation()
                    try pipe.send(phrase)
                    suppliedPhrase = true
                }
                if FileManager.default.fileExists(atPath: socket) {
                    return SSHSession(server: destination, profile: server, needsPhrase: !passphrase.isEmpty, directory: directory, master: master)
                }
                try await Task.sleep(for: .milliseconds(50))
            }
            guard !master.process.isRunning else {
                master.stop()
                throw Failure(tr("The SSH connection timed out."))
            }
            let failure = try await master.result()
            let detail = failure.error
            if detail.contains("REMOTE HOST IDENTIFICATION HAS CHANGED") || detail.contains("REVOKED HOST KEY") {
                throw Failure(tr("SSH blocked the connection. The host key has changed or been revoked. Check with your administrator.\n\n\(detail)"))
            }
            if attempt == 0 && detail.contains("is known for") && detail.contains("strict checking") {
                guard direct else {
                    throw Failure(tr("Before connecting through a proxy or HostKeyAlias, verify the host key by running “ssh \(server.host)” in Terminal."))
                }
                let key = try await HostKey.request(for: destination)
                guard await verify(key) else { throw CancellationError() }
                try Task.checkCancellation()
                try key.trust(in: trustFile)
                continue
            }
            if suppliedPhrase {
                throw Failure(tr("SSH login failed. Check your passphrase and server access.\n\n\(detail)"))
            }
            if server.keyID == nil && detail.contains("Permission denied (publickey") {
                throw Failure(tr("The server rejected the SSH keys. If you connect using an alias in Terminal, enter the same alias in Address. Check the user and port.\n\n\(detail)"))
            }
            throw Failure(detail.isEmpty ? tr("Could not open the SSH session.") : detail)
        }
        throw Failure(tr("Could not verify the host key."))
    }

    func arguments(tty: Bool) -> [String] {
        ["-F", "/dev/null", "-S", socket, "-p", String(server.effectivePort), "-l", server.user,
         "-o", "ProxyCommand=/usr/bin/false", "-o", "BatchMode=yes", "-o", "ForwardAgent=no",
         "-o", "IdentityAgent=none", "-o", "IdentityFile=none", "-o", "StrictHostKeyChecking=yes",
         tty ? "-tt" : "-T", "--", server.host]
    }

    /// Only call this for read-only lists with no secrets or stdin.
    func read(_ command: String, timeout: TimeInterval = 20, cacheFor seconds: Int = 3) async throws -> String {
        try await perform(command, timeout: timeout, input: nil,
                          read: .init(command: command, timeout: timeout, seconds: seconds))
    }

    func requireWrite() throws {
        guard !profile.readOnly else { throw Failure(tr("This connection is read only.")) }
    }

    /// Uncached, audited observations such as counters, process information and SQL listings.
    func inspect(_ command: String, timeout: TimeInterval = 20, input: Data? = nil) async throws -> String {
        try await perform(command, timeout: timeout, input: input, read: nil)
    }

    /// New commands default to requiring write access.
    func execute(_ command: String, timeout: TimeInterval = 20, input: Data? = nil) async throws -> String {
        try requireWrite()
        return try await perform(command, timeout: timeout, input: input, read: nil)
    }

    private func perform(_ command: String, timeout: TimeInterval, input: Data?, read: SSHRequests.Read?) async throws -> String {
        guard connected else { throw Failure(tr("The SSH connection is closed.")) }
        let args = arguments(tty: false) + [command]
        return try await requests.run(read: read) {
            let result = try await Command("/usr/bin/ssh", args, data: input).result(timeout: timeout)
            return try result.checked()
        }
    }

    func invalidateReads() { requests.invalidate() }

    func close() {
        requests.close()
        master.stop()
    }
    deinit { close() }
}
