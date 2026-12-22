import Foundation
import Observation

/// One VNC connection owns its guest's SFTP session and queue. Hiding the
/// sheet keeps transfers alive. Disconnecting the viewer invalidates both.
@MainActor @Observable
final class VNCFiles: Identifiable {
    let guest: VMGuest
    let host: SSHSession
    private let ssh: VMSSHController
    private(set) var editor: VMSSHController.Editor?
    private(set) var prompt: VMFilePrompt?
    private(set) var endpoint = ""
    private(set) var session: SSHSession?
    private(set) var browser: FileBrowser?
    var pending: Int { browser?.transfers.pending ?? 0 }
    var failed: Bool { browser?.transfers.jobs.contains { $0.status == .failed } == true || editor?.message != nil }
    @ObservationIgnored private var answer: CheckedContinuation<String?, Never>?
    @ObservationIgnored private var login: Task<Void, Never>?
    @ObservationIgnored private var watcher: Task<Void, Never>?
    @ObservationIgnored private var stopped = false

    init(guest: VMGuest, host: SSHSession, ssh: VMSSHController) {
        self.guest = guest
        self.host = host
        self.ssh = ssh
    }

    private var profile: VMSSHProfile { ssh.profile(for: guest, host: host.profile.id) }

    func present() {
        guard !stopped, session == nil, login == nil, editor == nil else { return }
        let saved = profile
        if saved.user.isEmpty || (saved.keyID != nil && saved.encrypted) {
            edit()
        } else {
            connect(saved, phrase: nil)
        }
    }

    func edit(message: String? = nil) {
        guard !stopped, message != nil || pending == 0 else { return }
        disconnect()
        editor = .init(guest: guest, host: host.profile.id, profile: profile, tab: nil, message: message)
    }

    func save(_ settings: VMSSHProfile, phrase: String?) throws {
        guard !stopped, host.connected, editor != nil else { throw Failure(tr("The SSH connection is closed.")) }
        try ssh.save(settings, for: guest, host: host.profile.id)
        connect(settings, phrase: phrase)
    }

    func respond(_ response: String?) {
        let reply = answer
        answer = nil
        prompt = nil
        reply?.resume(returning: response)
    }

    private func connect(_ settings: VMSSHProfile, phrase: String?) {
        editor = nil
        login = Task { [weak self, host, ssh, guest] in
            do {
                let connection = try await ssh.openSFTP(guest, profile: settings, host: host, phrase: phrase) {
                    [weak self] question, destination in
                    guard let self, !Task.isCancelled else { return nil }
                    return await withCheckedContinuation { reply in
                        self.endpoint = destination
                        self.answer = reply
                        self.prompt = question
                    }
                }
                guard let self, !Task.isCancelled else {
                    connection.close()
                    return
                }
                self.session = connection
                guard host.connected else { throw Failure(tr("The SSH connection is closed.")) }
                let home = try await FileStore.perform(connection) { try $0.canonicalFolder(".") }
                guard self.session === connection, !Task.isCancelled else { return }
                let browser = FileBrowser()
                browser.remote.current.navigate(home)
                self.browser = browser
                self.endpoint = settings.endpoint(connection.server.host)
                self.login = nil
                self.watch(connection)
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.edit(message: error is CancellationError ? nil : error.localizedDescription)
            }
        }
    }

    private func watch(_ connection: SSHSession) {
        watcher = Task { [weak self] in
            while connection.connected {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
            guard let self, self.session === connection, !Task.isCancelled else { return }
            self.edit(message: tr("SFTP disconnected. Check the SSH subsystem on the server."))
        }
    }

    func hide() {
        if browser == nil { disconnect() }
    }

    func stop() {
        stopped = true
        disconnect()
    }

    func disconnect() {
        login?.cancel()
        login = nil
        watcher?.cancel()
        watcher = nil
        respond(nil)
        editor = nil
        browser?.shutdown()
        browser = nil
        session?.close()
        session = nil
        endpoint = ""
    }
}
