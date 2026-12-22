import Foundation
import Security

enum KeyVault {
    private static func query(_ id: UUID) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrAccount as String: id.uuidString,
         kSecAttrService as String: "com.vaultmonitor.ssh-keys"]
    }

    private static func check(_ status: OSStatus) throws {
        if status != errSecSuccess {
            let reason = SecCopyErrorMessageString(status, nil) as String? ?? "\(status)"
            throw Failure(tr("macOS Keychain — \(reason)"))
        }
    }

    @concurrent static func importData(from file: URL) async throws -> Data {
        let info = try file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard info.isRegularFile == true, (info.fileSize ?? 0) <= 65536 else {
            throw Failure(tr("Select a private key file up to 64 KB in size."))
        }
        return try Data(contentsOf: file)
    }

    @concurrent static func store(_ key: Data, id: UUID, name: String) async throws {
        var item = query(id)
        item[kSecValueData as String] = key
        item[kSecAttrLabel as String] = "VaultMonitor · \(name)"
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        try check(SecItemAdd(item as CFDictionary, nil))
    }

    @concurrent static func read(_ id: UUID) async throws -> Data {
        var item = query(id)
        item[kSecReturnData as String] = true
        var data: CFTypeRef?
        try check(SecItemCopyMatching(item as CFDictionary, &data))
        guard let key = data as? Data else { throw Failure(tr("Could not read the private key.")) }
        return key
    }

    @concurrent static func remove(_ id: UUID) async throws {
        let status = SecItemDelete(query(id) as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
    }
}

/// A private, short-lived agent, never the user's login agent. ssh-add reads the
/// original key from stdin and requests the passphrase via a one-use named pipe.
final class ImportAgent: Sendable {
    private let directory: SocketDirectory
    private let child: Command
    let environment: [String: String]
    let fingerprint: String
    let encrypted: Bool

    init(key: Data, passphrase: String) async throws {
        guard key.count <= 64 * 1024, !key.isEmpty else { throw Failure(tr("The key must be between 1 byte and 64 KB.")) }
        let directory = try SocketDirectory()
        self.directory = directory
        let socket = directory.path + "/agent"
        environment = ["SSH_AUTH_SOCK": socket]
        child = try Command("/usr/bin/ssh-agent", ["-D", "-a", socket, "-t", "180"])
        for _ in 0..<100 {
            if FileManager.default.fileExists(atPath: socket) { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        guard child.process.isRunning, FileManager.default.fileExists(atPath: socket) else {
            throw Failure(tr("Could not start the temporary SSH agent."))
        }
        var env = environment
        env["SSH_ASKPASS_REQUIRE"] = "force"
        env["SSH_ASKPASS"] = "/usr/bin/false"
        // Check the actual key, even if a phrase was entered for an unencrypted file.
        // Never label a plaintext identity as passphrase-protected.
        let args = ["-q", "-k", "-"]
        var load = try await Command("/usr/bin/ssh-add", args, environment: env, data: key).result()
        encrypted = load.code != 0
        if encrypted, !passphrase.isEmpty {
            let pipe = try PassphrasePipe(in: directory.path)
            defer { pipe.close() }
            try pipe.send(passphrase)
            env["SSH_ASKPASS"] = pipe.helper
            load = try await Command("/usr/bin/ssh-add", args, environment: env, data: key).result()
        }
        guard load.code == 0 else {
            throw Failure(tr("Could not open the key. Choose an OpenSSH or PEM private key and check the passphrase."))
        }
        let keys = try await Command("/usr/bin/ssh-add", ["-l", "-E", "sha256"], environment: environment)
            .result().checked()
        let parts = keys.split(whereSeparator: \.isWhitespace)
        guard parts.count >= 2, parts[1].hasPrefix("SHA256:") else { throw Failure(tr("Could not read the key fingerprint.")) }
        fingerprint = String(parts[1])
    }

    func stop() { child.stop() }
    deinit { child.stop() }
}

struct PassphrasePipe {
    enum Purpose { case importedKey, systemKey, guest }
    private let descriptor: Int32
    let helper: String

    var requested: Bool { FileManager.default.fileExists(atPath: helper + ".requested") }

    init(in directory: String, purpose: Purpose = .importedKey) throws {
        helper = directory + "/askpass"
        let checkPrompt = purpose == .systemKey ? """
        case "$1" in
            "Enter passphrase for key "*) ;;
            *) exit 1 ;;
        esac
        """ : ""
        // Guest SSH can first ask about a host key, then a login secret.
        // Only OpenSSH's prompt goes on disk. Replies always use the FIFO.
        let signal = purpose == .guest ? """
        umask 077
        printf '%s' "$1" > "$0.new" && /bin/mv "$0.new" "$0.requested" || exit 1
        """ : #"/bin/mkdir "$0.requested" 2>/dev/null || exit 1"#
        let script = """
        #!/bin/sh
        \(checkPrompt)
        exec 3< "$0.fifo" || exit 1
        \(signal)
        IFS= read -r phrase <&3 || exit 1
        [ -n "$phrase" ] || exit 1
        printf '%s\\n' "$phrase"
        """
        try Data(script.utf8).write(to: URL(fileURLWithPath: helper), options: .withoutOverwriting)
        guard chmod(helper, 0o700) == 0, mkfifo(helper + ".fifo", 0o600) == 0 else {
            throw Failure(tr("Could not create the passphrase channel."))
        }
        descriptor = open(helper + ".fifo", O_RDWR | O_CLOEXEC | O_NONBLOCK)
        guard descriptor >= 0 else { throw Failure(tr("Could not open the passphrase channel.")) }
    }

    func takePrompt() throws -> String {
        let url = URL(filePath: helper + ".requested")
        let prompt = try String(contentsOf: url, encoding: .utf8)
        try FileManager.default.removeItem(at: url)
        return prompt
    }

    func send(_ passphrase: String) throws {
        guard !passphrase.isEmpty, passphrase.utf8.count <= 1024, !passphrase.contains(where: \.isNewline),
              !passphrase.utf8.contains(0) else {
            throw Failure(tr("Invalid passphrase length or format."))
        }
        let bytes = Array((passphrase + "\n").utf8)
        guard write(descriptor, bytes, bytes.count) == bytes.count else {
            throw Failure(tr("Could not send the passphrase."))
        }
    }

    func close() { Darwin.close(descriptor) }
}
