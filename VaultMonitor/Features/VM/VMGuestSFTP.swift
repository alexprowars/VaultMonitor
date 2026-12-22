import Foundation

/// Questions originate in the local OpenSSH client. Never submit a login
/// secret to a confirmation prompt or to an arbitrary server challenge.
enum VMFilePrompt: Hashable {
    case trust(String)
    case passphrase(String)
    case password

    init(_ raw: String) throws {
        let prompt = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if prompt.hasPrefix("The authenticity of host "),
           let key = prompt.firstMatch(of: /SHA256:[A-Za-z0-9+\/]{43}/) {
            self = .trust(String(key.output))
        } else if prompt.hasPrefix("Enter passphrase for key ") {
            self = .passphrase(String(prompt.dropFirst("Enter passphrase for key ".count).dropLast()))
        } else if prompt.hasSuffix("'s password:") {
            self = .password
        } else {
            throw Failure(tr("Unsupported SSH prompt. Check the guest SSH settings."))
        }
    }
}

extension VMSSHController {
    /// A separate master for one guest. No shell is started, so an account
    /// restricted to the SFTP subsystem also works. The only route to the VM
    /// is the current host connection, shared with the guest terminal.
    @MainActor
    func openSFTP(_ guest: VMGuest, profile: VMSSHProfile, host: SSHSession, phrase: String?,
                  ask: (VMFilePrompt, String) async -> String?) async throws -> SSHSession {
        let launch = try await prepare(guest, profile: profile, session: host, phrase: phrase, checkBoot: true)
        defer { launch.agent?.stop() }
        let target = Server(name: guest.name, host: launch.address, user: profile.user,
                            port: profile.port, keyID: profile.keyID)
        let directory = try SocketDirectory()
        let pipe = try PassphrasePipe(in: directory.path, purpose: .guest)
        defer { pipe.close() }
        let socket = directory.path + "/master"
        var environment = launch.environment
        environment["SSH_ASKPASS_REQUIRE"] = "force"
        environment["SSH_ASKPASS"] = pipe.helper
        var arguments = launch.transport + ["-M", "-N", "-T", "-S", socket,
            "-o", "ControlPersist=no", "-o", "NumberOfPasswordPrompts=1", "-o", "KbdInteractiveAuthentication=no"]
        if profile.keyID == nil { arguments += ["-o", "PreferredAuthentications=publickey,password"] }
        let master = try Command("/usr/bin/ssh", arguments + ["--", launch.address], environment: environment)
        var handedOff = false
        defer { if !handedOff { master.stop() } }
        for _ in 0..<500 {
            try Task.checkCancellation()
            guard host.connected else { throw Failure(tr("The SSH connection is closed.")) }
            if !master.process.isRunning {
                let detail = try await master.result().error
                if detail.contains("HOST IDENTIFICATION HAS CHANGED") || detail.contains("REVOKED HOST KEY") {
                    throw Failure(tr("The guest SSH host key has changed. Verify the VM identity before reconnecting."))
                }
                if detail.contains("Permission denied") {
                    throw Failure(tr("The guest rejected the login. Check the account, password or SSH key."))
                }
                throw Failure(detail.isEmpty ? tr("Could not open the SSH session.") : detail)
            }
            if pipe.requested {
                let prompt = try VMFilePrompt(pipe.takePrompt())
                guard let response = await ask(prompt, launch.endpoint) else { throw CancellationError() }
                try Task.checkCancellation()
                if case .trust = prompt, response != "yes" { throw CancellationError() }
                try pipe.send(response)
            }
            if FileManager.default.fileExists(atPath: socket) {
                let guestSession = SSHSession(server: target, profile: target, needsPhrase: false,
                                              directory: directory, master: master)
                handedOff = true
                return guestSession
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw Failure(tr("The SSH connection timed out."))
    }
}
