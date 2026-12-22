import Foundation

struct VMShareSupport: Decodable, Sendable {
    let virtiofs, nineP, virtioReadonly: Bool

    func supports(_ method: String, readonly: Bool) -> Bool {
        switch method {
        case "virtiofs": virtiofs && (!readonly || virtioReadonly)
        case "9p": nineP
        default: false
        }
    }
}

struct VMShare: Decodable, Identifiable, Sendable {
    let id, path, tag, method: String
    let readonly, managed, live: Bool

    static func validTag(_ tag: String) -> Bool {
        tag.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9_.-]{0,35}/) != nil
    }

    var driver: String { method == "virtiofs" ? "VirtioFS" : method }
    var access: String { readonly ? tr("Read only") : tr("Read and write") }
    var destination: String { "/mnt/" + tag }

    // Only copy commands for a recognised driver and a literal, shell-safe mount tag.
    var mountOptions: String? {
        guard managed, Self.validTag(tag), ["virtiofs", "9p"].contains(method) else { return nil }
        let prefix = method == "9p" ? "trans=virtio,version=9p2000.L," : ""
        return prefix + "nodev,nosuid," + (readonly ? "ro" : "rw")
    }

    var mountCommand: String? {
        guard let mountOptions else { return nil }
        return "sudo mkdir -p -- \(destination) && sudo mount -t \(method) -o \(mountOptions) \(tag) \(destination)"
    }

    var fstab: String? {
        guard let mountOptions else { return nil }
        return "\(tag) \(destination) \(method) \(mountOptions),nofail 0 0"
    }

    func canMount(in guest: VMGuest) -> Bool {
        guest.running && guest.guestAgent == true && live && mountOptions != nil
    }
}

extension VMMount {
    var shareRoot: String { id == "/" ? "/srv" : id }

    func shareDirectory(_ path: String) -> Bool {
        path.hasPrefix(shareRoot + "/") && path == poolDirectory(path) &&
            !path.split(separator: "/").contains { $0.hasPrefix(".") }
    }
}

struct VMShareRequest: Encodable, Equatable, Sendable {
    enum Operation: String, Encodable, Sendable {
        case checkShare, saveShare, detachShare, mountShare, unmountShare, shareFolder
    }

    var op: Operation
    let id, stamp, ref: String
    var path, tag, method: String
    var readonly: Bool
    var mount = "", mountDevice = "", token = ""

    init(_ op: Operation, guest: VMGuest, share: VMShare? = nil) {
        self.op = op
        id = guest.id
        stamp = guest.stamp
        ref = share?.id ?? ""
        path = share?.path ?? ""
        tag = share?.tag ?? ""
        method = share?.method ?? "virtiofs"
        readonly = share?.readonly ?? true
    }

    func send(_ connection: SSHSession) async throws -> [String: String] {
        let reply = try await connection.execute(RemoteTool.python(.vm), timeout: 30, input: JSONEncoder().encode(self))
        return try JSONDecoder().decode([String: String].self, from: Data(reply.utf8))
    }

    func change(for guest: VMGuest) throws -> RemoteChange {
        let title, note, success: String
        guard id == guest.id, stamp == guest.stamp, VMShare.validTag(tag) else {
            throw Failure(tr("The VM or one of its resources changed. Refresh and retry."))
        }
        switch op {
        case .saveShare:
            guard !token.isEmpty, guest.off else { throw Failure(tr("Invalid operation.")) }
            title = ref.isEmpty ? tr("Share folder") : tr("Edit shared folder")
            note = readonly ? tr("The guest can read the contents of this folder.") :
                tr("The guest can change and delete files on the host. Share only with a trusted VM.")
            success = tr("Shared folder saved")
        case .detachShare:
            title = tr("Detach folder")
            note = tr("The files will remain on the host.")
            success = tr("Folder detached")
        case .mountShare:
            title = tr("Mount in Linux")
            note = tr("QEMU Guest Agent will mount the folder until the guest restarts. The destination must be empty.")
            success = tr("Folder mounted in the guest")
        case .unmountShare:
            title = tr("Unmount in Linux")
            note = tr("Close open files first. The folder will remain attached to the VM.")
            success = tr("Folder unmounted in the guest")
        default:
            throw Failure(tr("Invalid operation."))
        }
        let detail = "\(guest.name) · \(method == "virtiofs" ? "VirtioFS" : "9p")\n\(path) → /mnt/\(tag)\n\(note)"
        return try RemoteChange(title: title + "?", detail: detail, command: RemoteTool.python(.vm),
                                destructive: op == .detachShare || (op == .saveShare && !readonly),
                                input: JSONEncoder().encode(self), success: success)
    }
}

struct VMShareDraft: Identifiable {
    let id = UUID()
    let guest: VMGuest
    let mounts: [VMMount]
    let support: VMShareSupport
    var request: VMShareRequest

    init(guest: VMGuest, mounts: [VMMount], support: VMShareSupport, share: VMShare? = nil) {
        self.guest = guest
        self.mounts = mounts
        self.support = support
        request = VMShareRequest(.checkShare, guest: guest, share: share)
        if let share {
            let location = mounts.filter { $0.shareDirectory(share.path) }.max { $0.id.count < $1.id.count }
            request.mount = location?.id ?? ""
            request.mountDevice = location?.device ?? ""
        } else {
            request.method = support.virtioReadonly || !support.nineP ? "virtiofs" : "9p"
            let names = Set((guest.shares ?? []).map(\.tag))
            request.tag = (1...).lazy.map { $0 == 1 ? "shared" : "shared-\($0)" }.first { !names.contains($0) }!
            if let location = mounts.first(where: { $0.id != "/" }) ?? mounts.first { select(location) }
        }
    }

    var location: VMMount? { mounts.first { $0.id == request.mount && $0.device == request.mountDevice } }

    mutating func select(_ location: VMMount) {
        request.mount = location.id
        request.mountDevice = location.device
        request.path = location.shareRoot + "/"
    }
}
