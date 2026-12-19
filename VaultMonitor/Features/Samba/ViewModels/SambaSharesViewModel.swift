import Foundation
import Observation

@MainActor @Observable
final class SambaSharesViewModel {
    var query = ""
    var server = ""
    private(set) var volumes: [SMBVolume] = []

    func filtered(_ info: SambaInventory, machine: Bool) -> [SambaShare] {
        info.shares.filter {
            (!machine || $0.machine) && (query.isEmpty || ($0.name + " " + $0.path).localizedCaseInsensitiveContains(query))
        }
    }

    func host(_ profile: Server) -> String { server.isEmpty ? profile.host : server }

    func loadHost(_ profile: Server) {
        server = UserDefaults.standard.string(forKey: SMBAddress.hostKey(profile)) ?? ""
        scan()
    }

    func saveHost(_ profile: Server) {
        guard SMBAddress.url(host: host(profile), share: "test") != nil else { return }
        UserDefaults.standard.set(server, forKey: SMBAddress.hostKey(profile))
    }

    func scan() { volumes = SMBVolume.scan() }

    func eject(_ disk: SMBVolume) async throws {
        guard SMBVolume.scan().contains(where: { $0.id == disk.id && $0.remote == disk.remote }) else {
            throw Failure(tr("The volume changed. Refresh and try again."))
        }
        try await FileManager.default.unmountVolume(at: disk.id, options: [])
        scan()
    }
}
