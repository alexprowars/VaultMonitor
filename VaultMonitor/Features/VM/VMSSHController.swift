import Foundation
import Observation

@MainActor @Observable
final class VMSSHController {
    struct Editor: Identifiable {
        let id = UUID()
        let guest: VMGuest
        let host: UUID
        let profile: VMSSHProfile
        let tab: UUID?
        let message: String?
    }

    var editor: Editor?
    private(set) var connecting: String?
    private let preferences: UserDefaults
    private let trustFile: URL
    private var saved: [String: VMSSHProfile] = [:]
    private let readKey: @Sendable (UUID) async throws -> Data
    @ObservationIgnored private var task: Task<Void, Never>?

    init(preferences: UserDefaults, trustFile: URL,
         readKey: @escaping @Sendable (UUID) async throws -> Data = { try await KeyVault.read($0) }) {
        self.preferences = preferences
        self.trustFile = trustFile
        self.readKey = readKey
    }

    private func key(_ guest: VMGuest, _ host: UUID) -> String {
        "vm.ssh.\(host.uuidString).\(guest.id)"
    }

    func profile(for guest: VMGuest, host: UUID) -> VMSSHProfile {
        let name = key(guest, host)
        if let last = saved[name] { return last }
        if let data = preferences.data(forKey: name),
           let saved = try? JSONDecoder().decode(VMSSHProfile.self, from: data) { return saved }
        return VMSSHProfile(user: guest.sshUser ?? "")
    }

    func save(_ profile: VMSSHProfile, for guest: VMGuest, host: UUID) throws {
        try profile.validate()
        let name = key(guest, host)
        preferences.set(try JSONEncoder().encode(profile), forKey: name)
        saved[name] = profile
    }

    func edit(_ guest: VMGuest, in workspace: Workspace, tab: UUID? = nil, message: String? = nil) {
        guard let session = workspace.session, !workspace.access.locked, connecting == nil else { return }
        let host = session.profile.id
        editor = Editor(guest: guest, host: host, profile: profile(for: guest, host: host), tab: tab, message: message)
    }

    func cancel() {
        editor = nil
        task?.cancel()
        task = nil
        connecting = nil
    }

    func prepare(_ guest: VMGuest, profile: VMSSHProfile, session: SSHSession,
                 phrase: String?, service: VMGuestService? = nil, checkBoot: Bool = false) async throws -> VMSSHLaunch {
        try profile.validate()
        if let service { try service.validate(guest) }
        let lookup = VMSSHLookup(guest, detect: profile.address.isEmpty, checkBoot: checkBoot || service != nil)
        let ips = try await lookup.resolve(on: session)
        _ = try profile.destination(ips)
        try Task.checkCancellation()
        var agent: ImportAgent?
        if let keyID = profile.keyID {
            let bytes = try await readKey(keyID)
            try Task.checkCancellation()
            agent = try await ImportAgent(key: bytes, passphrase: phrase ?? "")
        }
        try Task.checkCancellation()
        return try VMSSHLaunch(profile: profile, guestID: guest.id, detected: ips,
                               session: session, trustFile: trustFile, agent: agent, service: service)
    }

    func connect(_ guest: VMGuest, in workspace: Workspace, tab: UUID? = nil, phrase: String? = nil) {
        guard let session = workspace.session, !workspace.access.locked, connecting == nil, guest.running else { return }
        let settings = profile(for: guest, host: session.profile.id)
        if settings.user.isEmpty || (settings.keyID != nil && settings.encrypted && phrase == nil) {
            edit(guest, in: workspace, tab: tab)
            return
        }

        connecting = guest.id
        task = Task { [weak workspace] in
            defer {
                if !Task.isCancelled {
                    connecting = nil
                    task = nil
                }
            }
            do {
                let launch = try await prepare(guest, profile: settings, session: session, phrase: phrase)
                guard let workspace, !workspace.access.locked, workspace.session === session else { return }
                if let tab {
                    guard let prior = workspace.terminal.tabs.first(where: { $0.id == tab }),
                          prior.shell.finished, prior.shell.guest?.id == guest.id else { return }
                    workspace.terminal.select(tab)
                } else {
                    workspace.terminal.open(title: "SSH · " + guest.name, guest: guest)
                }
                workspace.terminal.active.shell.startGuest(launch)
                if workspace.page != .terminal { workspace.setTerminalDocked(true) }
            } catch {
                guard !Task.isCancelled, let workspace, workspace.session === session, !workspace.access.locked else { return }
                connecting = nil
                edit(guest, in: workspace, tab: tab, message: error.localizedDescription)
            }
        }
    }
}
