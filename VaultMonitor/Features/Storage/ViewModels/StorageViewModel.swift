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

    func partitionActions(for disk: DiskRecord) -> [PartitionAction] {
        guard disk.type == "part" else { return [] }
        let configured = (units.value ?? []).filter(\.configured)
        if disk.mounts.isEmpty {
            return configured.filter {
                $0.name.hasSuffix(".mount") && ($0.device == "/dev/" + disk.device ||
                    (!disk.uuid.isEmpty && $0.what == "UUID=" + disk.uuid))
            }.map(PartitionAction.start)
        }
        // A device can be mounted at several paths. Only stop units belonging
        // to the chosen path, including an active on-demand trigger.
        return Set(disk.mounts).sorted().map { path in
            let related = configured.filter { $0.location == path && ($0.name.hasSuffix(".mount") || $0.running) }
            return .unmount(PartitionRequest(device: disk.device, uuid: disk.uuid, filesystem: disk.filesystem,
                                             path: path, unmount: true, readOnly: true, units: related))
        }
    }

    var visibleMounts: [MountRecord] {
        (filesystems.value ?? []).filter { matches("\($0.target) \($0.source) \($0.filesystem)") }
    }

    struct DiskGroup: Identifiable {
        let id: String
        var rows: [DiskRecord] = []
    }

    var visibleDiskGroups: [DiskGroup] {
        var groups: [DiskGroup] = []
        // lsblk lists parents before their children. Establish the groups before
        // filtering, so a matching partition never moves under another drive.
        for disk in disks.value ?? [] {
            if disk.depth == 0 || groups.isEmpty { groups.append(DiskGroup(id: disk.id)) }
            if matches("\(disk.name) \(disk.model) \(disk.filesystem) \(disk.mounts.joined(separator: " "))") {
                groups[groups.count - 1].rows.append(disk)
            }
        }
        return groups.filter { !$0.rows.isEmpty }
    }
}
