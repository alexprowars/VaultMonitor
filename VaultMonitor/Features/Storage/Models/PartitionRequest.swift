import Foundation

struct PartitionRequest: Encodable, Equatable {
    let device, uuid, filesystem, path: String
    let unmount, readOnly: Bool
    var method = "temporary"
    var units: [MountUnit] = []
    static func allowed(_ path: String) -> Bool {
        let parts = path.split(separator: "/")
        return path.hasPrefix("/") && !path.hasSuffix("/") && !path.contains("//") && !parts.isEmpty &&
            !parts.contains(".") && !parts.contains("..") && path.rangeOfCharacter(from: .controlCharacters) == nil &&
            !["boot","sys","opt","usr","proc","root","bin","etc","dev","sbin","lib","lib64"].contains(String(parts[0])) &&
            !["/var","/home","/srv","/run","/tmp","/media","/mnt","/var/lib","/var/log","/var/tmp","/var/cache","/run/user"].contains(path)
    }
    func change() throws -> RemoteChange {
        guard !uuid.isEmpty, Self.allowed(path), device.wholeMatch(of: /[a-zA-Z0-9][a-zA-Z0-9_.-]{0,80}/) != nil else {
            throw Failure(tr("Choose an empty mount point outside system directories."))
        }
        var detail = "/dev/" + device + " · " + filesystem + "\n" + path + "\n\n"
        if unmount && !units.isEmpty {
            guard units.contains(where: { $0.name.hasSuffix(".mount") }),
                  units.allSatisfy({ $0.location == path && $0.running && $0.adjustable &&
                      ($0.device.isEmpty || $0.device == "/dev/" + device) }) else {
                throw Failure(tr("The mount or its systemd units changed. Refresh Storage and try again."))
            }
            detail += tr("Stop") + " · " + units.map(\.name).joined(separator: ", ") + "\n"
            detail += tr("Dependent services may stop. Unit files and startup settings will be kept.")
            if units.contains(where: { $0.name.hasSuffix(".automount") }) {
                detail += "\n" + tr("On-demand mounting will stop until the automount unit starts again.")
            }
        } else if unmount {
            detail += tr("Open files can prevent unmounting. No forced unmount will be attempted.")
        } else {
            detail += (readOnly ? tr("Read only") : tr("Read and write")) + " · nosuid, nodev"
            if method != "temporary" {
                detail += "\nsystemd · ." + method + "\n" + tr("Unit files will be created and started. Enable autostart separately.")
            }
        }
        return try RemoteChange(title: unmount ? tr("Unmount partition?") : tr("Mount partition?"),
            detail: detail,
            command: RemoteTool.python(.partition), destructive: unmount || !readOnly, input: JSONEncoder().encode(self))
    }
}

enum PartitionAction: Identifiable, Equatable {
    case unmount(PartitionRequest)
    case start(MountUnit)

    var id: String {
        switch self {
        case .unmount(let request): request.path
        case .start(let unit): unit.location
        }
    }

    var available: Bool {
        switch self {
        case .unmount(let request): !request.uuid.isEmpty && PartitionRequest.allowed(request.path)
        case .start(let unit): unit.adjustable && ["inactive", "failed"].contains(unit.status)
        }
    }

    func change() throws -> RemoteChange {
        switch self {
        case .unmount(let request): return try request.change()
        case .start(let unit):
            guard available else { throw Failure(tr("This unit is managed by the system.")) }
            return try unit.change(autostart: false)
        }
    }
}
