import Foundation
import Observation

@MainActor @Observable
final class StorageViewModel {
    var mounts = 0
    let units = Feed<[MountUnit]>()
    var query = ""
    let disks = Feed<[DiskRecord]>()
    let filesystems = Feed<[MountRecord]>()
    var includeTransient = false

    private func matches(_ text: String) -> Bool { query.isEmpty || text.localizedCaseInsensitiveContains(query) }

    func loadMounts(on connection: SSHSession, revision: UUID) async {
        await filesystems.poll(every: 30, revision: revision, freshFor: 30) { try await MountRecord.parse(connection.read(MountRecord.command)) }
    }

    func loadDisks(on connection: SSHSession, revision: UUID) async {
        await disks.poll(revision: revision, freshFor: 15) { try await DiskRecord.parse(connection.read(DiskRecord.command)) }
    }

    func loadUnits(on connection: SSHSession, revision: UUID) async {
        await units.poll(every: 25, revision: revision, freshFor: 25) { try await MountUnit.fetch(connection) }
    }

    var visibleMounts: [MountRecord] {
        (filesystems.value ?? []).filter { matches("\($0.target) \($0.source) \($0.filesystem)") }
    }

    var visibleDisks: [DiskRecord] {
        (disks.value ?? []).filter { matches("\($0.name) \($0.model) \($0.filesystem) \($0.mounts.joined())") }
    }
}
