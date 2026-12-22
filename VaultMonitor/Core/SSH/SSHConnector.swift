import Foundation
import Observation

/// Owns one login attempt, including any prompts and automatic retries.
/// The workspace takes ownership of a session only after authentication.
@MainActor @Observable
final class SSHConnector {
    enum Mode {
        case manual
        case reconnect(previousBoot: String?)
    }

    private let configFile: URL?
    private let trustFile: URL
    private(set) var connecting: Server?
    private(set) var recovery: RecoveryStatus?
    var verifyHost: HostKey?
    var unlock: Server?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var confirmation: CheckedContinuation<Bool, Never>?
    @ObservationIgnored private var passphraseReply: CheckedContinuation<String?, Never>?

    init(configFile: URL?, trustFile: URL) {
        self.configFile = configFile
        self.trustFile = trustFile
    }

    func start(_ server: Server, encrypted: Bool, mode: Mode,
               completion: @escaping @MainActor (Result<SSHSession, Error>) -> Void) {
        guard task == nil else { return }
        connecting = server
        if case .reconnect(let boot) = mode {
            recovery = RecoveryStatus(reboot: boot != nil)
        }
        task = Task {
            defer { connecting = nil; recovery = nil; task = nil }
            do {
                try Task.checkCancellation()
                let phrase: String
                if encrypted {
                    guard let reply = await prompt(for: server) else { throw CancellationError() }
                    phrase = reply
                } else {
                    phrase = ""
                }
                try Task.checkCancellation()
                let key: Data? = if let id = server.keyID { try await KeyVault.read(id) } else { nil }
                try Task.checkCancellation()
                let session: SSHSession
                switch mode {
                case .manual:
                    session = try await open(server, key: key, phrase: phrase, allowTrustPrompt: true)
                case .reconnect(let previousBoot):
                    session = try await reconnect(server, key: key, phrase: phrase, previousBoot: previousBoot)
                }
                guard !Task.isCancelled else { session.close(); return }
                completion(.success(session))
            } catch is CancellationError {
                if !Task.isCancelled, recovery != nil {
                    completion(.failure(Failure(tr("Reconnect stopped. Connect manually to verify your key or login."))))
                }
            } catch {
                if !Task.isCancelled { completion(.failure(error)) }
            }
        }
    }

    func cancel() {
        task?.cancel()
        answerTrust(false)
        answerPassphrase(nil)
    }

    func answerTrust(_ accept: Bool) {
        verifyHost = nil
        confirmation?.resume(returning: accept)
        confirmation = nil
    }

    func answerPassphrase(_ phrase: String?) {
        unlock = nil
        passphraseReply?.resume(returning: phrase)
        passphraseReply = nil
    }

    private func confirm(_ key: HostKey) async -> Bool {
        guard !Task.isCancelled else { return false }
        return await withCheckedContinuation { reply in
            confirmation = reply
            verifyHost = key
        }
    }

    private func prompt(for server: Server) async -> String? {
        guard !Task.isCancelled else { return nil }
        return await withCheckedContinuation { reply in
            passphraseReply = reply
            unlock = server
        }
    }

    private func open(_ server: Server, key: Data?, phrase: String, allowTrustPrompt: Bool) async throws -> SSHSession {
        try await SSHSession.open(server, privateKey: key, passphrase: phrase,
                                  trustFile: trustFile, configFile: configFile,
                                  askPassphrase: { await self.prompt(for: $0) },
                                  verify: { host in
                                      guard allowTrustPrompt else { return false }
                                      return await self.confirm(host)
                                  })
    }

    private func reconnect(_ server: Server, key: Data?, phrase: String, previousBoot: String?) async throws -> SSHSession {
        var last = ""
        for attempt in 1...RecoveryStatus.attempts {
            try Task.checkCancellation()
            recovery?.attempt = attempt
            try await Task.sleep(for: .seconds(RecoveryStatus.delay(attempt)))
            do {
                let fresh = try await open(server, key: key, phrase: phrase, allowTrustPrompt: false)
                guard let previousBoot else { return fresh }
                do {
                    let id = try await fresh.execute(RecoveryStatus.bootCommand).trimmingCharacters(in: .whitespacesAndNewlines)
                    if UUID(uuidString: id) != nil, id != previousBoot { return fresh }
                    fresh.close()
                    last = tr("Still waiting for the boot ID to change.")
                } catch {
                    fresh.close()
                    throw error
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                last = error.localizedDescription
                if !RecoveryStatus.transient(last) { break }
            }
        }
        throw Failure(tr("Automatic reconnect stopped.") + "\n" + last)
    }
}
