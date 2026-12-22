import Foundation

enum VMSection: String, CaseIterable, Identifiable {
    case machines, monitoring, images, templates, storage, shares, usb, pci, networks, snapshots, backups, agent, console
    var id: String { rawValue }
    var title: String {
        switch self {
        case .machines: tr("Machines")
        case .monitoring: tr("Monitoring")
        case .images: tr("Images")
        case .templates: tr("Templates")
        case .storage: tr("Storage")
        case .shares: tr("Shared folders")
        case .usb: "USB"
        case .pci: "GPU / PCIe"
        case .networks: tr("Networks")
        case .snapshots: tr("Snapshots")
        case .backups: tr("Backups")
        case .agent: tr("Guest Agent")
        case .console: tr("Console")
        }
    }
}

struct VMDisplay: Codable, Equatable, Sendable {
    let kind: String
    let port: Int
}

struct VMDrive: Decodable, Identifiable, Sendable {
    let device, kind, path: String
    var discard: Bool?
    var id: String { device }
}

struct VMGuest: Decodable, Identifiable, Sendable {
    let id, stamp, name, state: String
    let active, persistent, auto, serial: Bool
    let boot, cpu, memory: Int
    let rss, cpuTime, disk, net: Double?
    let readBytes, writeBytes, rxBytes, txBytes, readOps, writeOps: Double?
    let disks: [VMDrive]
    let networks: [String]
    let display: VMDisplay?
    let vncClipboard: Bool?
    var videoModel: String?
    var sshUser: String?
    var shares: [VMShare]?
    var guestAgent: Bool?
    var agentChannel, agentConfig: VMGuestChannel?
    var windowsHint: Bool?
    var usbReady, usbAssigned: Bool?
    var pciAssigned, pciManaged, pciGuest: Bool?
    var usbSaved: Int?
    var usesUSB: Bool { usbAssigned == true || (usbSaved ?? 0) > 0 }
    var off: Bool { state == "off" }
    var running: Bool { state == "running" }
    var status: String {
        switch state {
        case "running": tr("Running")
        case "off": tr("Powered off")
        case "paused": tr("Paused")
        case "shutdown": tr("Shutting down")
        case "crashed": tr("Crashed")
        case "suspended": tr("Suspended")
        case "blocked": tr("Blocked")
        default: state
        }
    }
    var allocation: String { "\(cpu) vCPU · " + Format.bytes(Double(memory) * 1024 * 1024) }
    var power: [VMAction] {
        guard persistent else { return [] }
        if off { return [.start] }
        if running { return [.pause, .reboot, .shutdown] }
        if state == "paused" { return [.resume] }
        return []
    }
}

struct VMMount: Decodable, Identifiable, Sendable {
    let id, device: String
    let available: Double
    var imageDir: String { id == "/" ? "/var/lib/libvirt/images" : id + "/VirtualMachines/images" }
    var backupDir: String { id == "/" ? "/var/lib/vaultmonitor/backups" : id + "/VirtualMachines/backups" }

    func canCreateFolder(in parent: String) -> Bool {
        if id == "/" && (parent == "/srv" || parent == "/var/lib/libvirt") { return true }
        return (id != "/" && parent == id) || poolDirectory(parent) == parent
    }

    /// Resolve a typed subfolder against the selected filesystem, never the Mac.
    func poolDirectory(_ input: String) -> String? {
        guard !input.isEmpty, input.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        let absolute = input.hasPrefix("/") ? input : FilePath.join(id, input)
        let parts = absolute.split(separator: "/")
        guard parts.allSatisfy({ $0 != ".." && $0 != "." && $0.utf8.count <= 255 }) else { return nil }
        let path = "/" + parts.joined(separator: "/")
        if id == "/" {
            guard path.hasPrefix("/var/lib/libvirt/") || path.hasPrefix("/srv/") else { return nil }
        } else if !path.hasPrefix(id + "/") { return nil }
        return path
    }

    var pathHint: String {
        id == "/" ? tr("Choose a subfolder of /var/lib/libvirt or /srv on the system disk.") :
            tr("Choose a subfolder on the selected filesystem.")
    }
}

struct VMPool: Decodable, Identifiable, Sendable {
    let id, stamp, name, path: String
    let active, auto, usable: Bool
    let capacity, available: Double
}

struct VMFile: Decodable, Identifiable, Sendable {
    let id, pool, stamp: String
    let bytes: Double
    let iso: Bool
    var allocated: Double?
    var name: String { (id as NSString).lastPathComponent }
}

struct VMNetwork: Decodable, Identifiable, Sendable {
    let id, stamp, name, mode, bridge, address, dhcp: String
    let active, auto: Bool
}

struct VMSnapshot: Decodable, Identifiable, Sendable {
    let id, stamp: String
    let date: Double
    let current, internalSnapshot: Bool
    enum CodingKeys: String, CodingKey { case id, stamp, date, current, internalSnapshot = "internal" }
}

struct VMBackup: Decodable, Identifiable, Sendable {
    let id, stamp, name, mount, device: String
    let date, bytes: Double
    var path: String { (mount == "/" ? "/var/lib/vaultmonitor" : mount + "/VirtualMachines") + "/backups/" + id }
}

struct VMJob: Decodable, Identifiable, Sendable {
    let id, stamp, name, mount: String
    let hour: Int
}

struct VMInventory: Decodable, Sendable {
    let machines: [VMGuest], networks: [VMNetwork], pools: [VMPool], files: [VMFile]
    let mounts: [VMMount], bridges: [String], snapshots: [VMSnapshot], backups: [VMBackup], jobs: [VMJob]
    let templates: [VMTemplate]
    let writable, root, kvm: Bool
    let supportsClipboard: Bool?
    let snapshotOwner: String?
    let timestamp: Double
    var resourceInfo: VMResourceInfo?
    var shareSupport: VMShareSupport?
    var usb: [VMUSBDevice]?
    var pci: VMPCIInventory?
    var availablePools: [VMPool] { pools.filter(\.usable) }
}

struct VMPoint {
    let cpu, memory, disk, net: Double?
    let sample: MonitorSample

    init(_ guest: VMGuest, previous: VMGuest?, seconds: Double) {
        func rate(_ value: Double?, _ prior: Double?) -> Double? {
            guard seconds > 0, previous?.boot == guest.boot, previous?.id == guest.id,
                  let value, let prior, value >= prior else { return nil }
            return (value - prior) / seconds
        }
        cpu = guest.cpu == previous?.cpu ? rate(guest.cpuTime, previous?.cpuTime).map { min(100, $0 / 10_000_000 / Double(max(1, guest.cpu))) } : nil
        memory = guest.rss.map { $0 * 1024 }
        disk = rate(guest.disk, previous?.disk)
        net = rate(guest.net, previous?.net)
        sample = MonitorSample(date: .now, values: [
            cpu, memory, Double(guest.memory) * 1024 * 1024,
            rate(guest.readBytes, previous?.readBytes), rate(guest.writeBytes, previous?.writeBytes),
            rate(guest.rxBytes, previous?.rxBytes), rate(guest.txBytes, previous?.txBytes),
            rate(guest.readOps, previous?.readOps), rate(guest.writeOps, previous?.writeOps)
        ])
    }
}

enum VMAction: String, Codable, Identifiable {
    case inventory, addresses, display, guestInfo, agentInfo, screen, addAgentChannel, agentISO
    case start, shutdown, reboot, pause, resume, forceOff, auto, undefine
    case create, clone, edit, adapter, clipboard, video, migrate, attach, detach, media, resize
    case trim, discard
    case newTemplate, editTemplate, captureTemplate, deleteTemplate
    case newFolder, newPool, poolStart, poolStop, poolAuto, poolRemove, refreshPool, newDisk, grow, removeFile
    case newNetwork, netStart, netStop, netAuto, netRemove
    case snapshot, revert, deleteSnapshot, backup, restore, deleteBackup, schedule, unschedule
    var id: String { rawValue }

    var title: String {
        switch self {
        case .start, .poolStart, .netStart: tr("Start")
        case .shutdown: tr("Shut down")
        case .reboot: tr("Reboot")
        case .pause: tr("Pause")
        case .resume: tr("Resume")
        case .forceOff: tr("Force power off")
        case .auto, .poolAuto, .netAuto: tr("Toggle autostart")
        case .undefine: tr("Remove VM definition")
        case .create: tr("New VM")
        case .newTemplate: tr("New template")
        case .editTemplate: tr("Edit template")
        case .captureTemplate: tr("Save VM as template")
        case .deleteTemplate: tr("Delete template")
        case .clone: tr("Clone VM")
        case .edit: tr("VM resources")
        case .adapter: tr("Network adapter")
        case .clipboard: tr("VNC clipboard")
        case .video: tr("Change video adapter")
        case .migrate: tr("Live migration")
        case .attach: tr("Attach disk")
        case .detach: tr("Detach disk")
        case .media: tr("Change CD/DVD")
        case .resize, .grow: tr("Expand disk")
        case .trim: tr("Reclaim space with TRIM")
        case .discard: tr("Disk TRIM")
        case .newPool: tr("New storage pool")
        case .newFolder: tr("New folder")
        case .poolStop, .netStop: tr("Stop")
        case .poolRemove: tr("Remove pool definition")
        case .newDisk: tr("New disk")
        case .removeFile: tr("Move to quarantine")
        case .newNetwork: tr("New network")
        case .netRemove: tr("Delete network")
        case .snapshot: tr("Take snapshot")
        case .revert: tr("Revert to snapshot")
        case .deleteSnapshot: tr("Delete snapshot")
        case .backup: tr("Back up now")
        case .restore: tr("Restore as new VM")
        case .deleteBackup: tr("Delete backup")
        case .schedule: tr("Daily backup")
        case .unschedule: tr("Remove schedule")
        case .display: tr("Graphical console")
        case .addAgentChannel: tr("Add agent channel")
        case .agentISO: tr("Attach VirtIO ISO")
        case .inventory, .addresses, .refreshPool, .guestInfo, .agentInfo, .screen: tr("Refresh")
        }
    }

    var warning: String? {
        switch self {
        case .forceOff: tr("Power will be cut immediately. Unsaved data may be lost.")
        case .undefine: tr("The VM definition will be removed. Disk files are kept.")
        case .revert: tr("Disk and configuration changes since this snapshot will be lost.")
        case .deleteBackup: tr("All disks in this backup will be permanently deleted.")
        case .deleteSnapshot: tr("This recovery point will be permanently deleted.")
        case .removeFile: tr("The file will move to .vaultmonitor-trash. Check dependent images first.")
        case .migrate: tr("Requires shared storage, matching networks and trusted SSH from the source host. The source definition will be removed on success.")
        case .adapter: tr("Changing or removing the adapter can interrupt guest connectivity.")
        case .video: tr("The guest needs a compatible graphics driver. If the screen stays blank, shut down the VM and switch back.")
        case .schedule: tr("Installs a daily systemd timer on this server. Backups accumulate until deleted.")
        case .backup: tr("Copies guest disks only. Live copies are crash-consistent. TPM state and UEFI variables are not included.")
        case .clone, .restore: tr("Creates a new VM from disk copies with a new UUID and MAC. Review guest identity and network settings before boot.")
        case .captureTemplate: tr("Copies the current disks, including guest data and credentials. Snapshots, attached ISOs, TPM state and UEFI variables are excluded.")
        case .deleteTemplate: tr("The template and its own disk copies will be deleted permanently. Existing VMs and source images will be kept.")
        case .resize, .grow: tr("Expansion cannot be undone. Extend the filesystem inside the guest separately.")
        case .trim: tr("QEMU Guest Agent will discard unused blocks on all supported guest filesystems. Deleted data may become unrecoverable.")
        case .addAgentChannel: tr("Adds a VirtIO serial channel to the powered-off VM. Install QEMU Guest Agent inside the guest after startup.")
        case .agentISO: tr("This ISO will replace any disc in the selected drive. If the VM has no drive, a SATA CD/DVD drive will be added.")
        case .discard: tr("This controls whether the guest can return unused blocks to the host. The setting takes effect at the next boot.")
        case .netStop, .poolStop: tr("This may interrupt related applications.")
        default: nil
        }
    }
}

struct VMRequest: Encodable, Identifiable {
    var op: VMAction
    var template: VMTemplate.Reference?
    var id = "", stamp = "", token = "", name = "", section = ""
    var pool = "", poolPath = "", poolStamp = "", sourcePool = "", image = "", imageStamp = ""
    var mount = "", mountDevice = "", network = "", mode = "iso", address = ""
    var user = "debian", key = "", graphics = "vnc", device = ""
    var cpu = 2, memory = 2048, size = 32, hour = 3
    var tuning = VMTuning(), resourceStamp = ""
    var windows = false, efi = false, start = false, dhcp = true, vncClipboard = false
    var virtioVideo = false
    var installGuestAgent = false
    var subject: String
    private var connectsUSB = false
    private var connectsPCI = false

    enum CodingKeys: String, CodingKey {
        case op, template, id, stamp, token, name, section, pool, poolPath, poolStamp, sourcePool, image, imageStamp
        case mount, mountDevice, network, mode, address, user, key, graphics, device
        case cpu, memory, size, hour, windows, efi, start, dhcp, vncClipboard, virtioVideo, installGuestAgent
        case tuning, resourceStamp
    }

    init(_ op: VMAction, _ guest: VMGuest? = nil, subject: String = "") {
        self.op = op
        self.subject = guest?.name ?? subject
        if let guest {
            id = guest.id
            stamp = guest.stamp
            connectsUSB = op == .start && (guest.usbSaved ?? 0) > 0
            connectsPCI = op == .start && guest.pciManaged == true
            if op == .edit { cpu = guest.cpu; memory = guest.memory }
            if op == .clipboard { vncClipboard = guest.vncClipboard == false }
            if op == .video { virtioVideo = guest.videoModel == "vga" }
        }
        if op == .newNetwork { mode = "nat"; address = "192.168.150.0/24" }
    }

    mutating func select(_ file: VMFile) {
        image = file.id
        sourcePool = file.pool
        imageStamp = file.stamp
    }

    mutating func select(_ object: VMPool) {
        pool = object.id
        poolPath = object.path
        poolStamp = object.stamp
    }

    mutating func selectMount(_ location: VMMount?) {
        mount = location?.id ?? ""
        mountDevice = location?.device ?? ""
        if op == .newPool { poolPath = location?.imageDir ?? "" }
    }

    func change(networkName: String? = nil) throws -> RemoteChange {
        guard ![.inventory, .addresses, .display, .guestInfo, .agentInfo, .screen, .newFolder].contains(op) else { throw Failure(tr("Invalid operation.")) }
        let preset = op == .newTemplate || op == .editTemplate
        if preset || op == .captureTemplate { try VMTemplate.validateName(name) }
        if [.editTemplate, .deleteTemplate].contains(op) || (op == .create && mode == "template") {
            guard let template, op == .create || template.pool == pool else { throw Failure(tr("The VM or one of its resources changed. Refresh and retry.")) }
        }
        if [.create, .clone, .restore, .newPool, .newDisk, .newNetwork, .snapshot].contains(op) {
            guard name.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9_.-]{0,62}/) != nil else {
                throw Failure(tr("Use 1–63 letters, digits, dots, underscores or hyphens. Start with a letter or digit."))
            }
        }
        if [.create, .clone, .restore, .newDisk, .newTemplate, .captureTemplate, .editTemplate, .deleteTemplate].contains(op) && pool.isEmpty {
            throw Failure(tr("Choose an active directory pool in Storage."))
        }
        if [.newPool, .backup, .schedule].contains(op) && mount.isEmpty { throw Failure(tr("Choose a mounted filesystem.")) }
        if (op == .attach || op == .agentISO || (op == .create && mode != "template")) && image.isEmpty { throw Failure(tr("Choose an image or disk.")) }
        if (op == .create || preset) && mode == "cloud" {
            guard !windows, user.wholeMatch(of: /[a-z_][a-z0-9_-]{0,30}/) != nil else { throw Failure(tr("Enter a valid Linux user name.")) }
        }
        if op == .create && mode == "cloud" {
            let parts = key.split(separator: " ")
            guard !key.contains("PRIVATE KEY"), !key.contains(where: \.isNewline), parts.count >= 2,
                  ["ssh-ed25519", "ssh-rsa", "ecdsa-sha2-nistp256"].contains(String(parts[0])),
                  Data(base64Encoded: String(parts[1])) != nil, !user.isEmpty, !windows else {
                throw Failure(tr("Enter an SSH public key and Linux user."))
            }
        }
        var payload = self
        payload.installGuestAgent = (op == .create || preset) && mode == "cloud" && installGuestAgent
        if payload.installGuestAgent && op == .create && network.isEmpty {
            throw Failure(tr("Select a network so Cloud-init can download QEMU Guest Agent."))
        }
        if op == .newPool {
            let volume = VMMount(id: mount, device: mountDevice, available: 0)
            guard let path = volume.poolDirectory(poolPath) else { throw Failure(volume.pathHint) }
            payload.poolPath = path
        }
        var detail = [subject, name, device, image, payload.poolPath, op == .newPool ? "" : mount, address].filter { !$0.isEmpty }
        if connectsUSB { detail.append(tr("VaultMonitor will connect available USB devices reserved for this VM.")) }
        if connectsPCI { detail.append(tr("The host will give this VM exclusive access to its assigned PCIe devices.")) }
        if [.create, .edit].contains(op) || preset {
            guard (1...256).contains(cpu) && (256...4194304).contains(memory) else {
                throw Failure(tr("Check the VM settings, hardware limits and selected resources."))
            }
            detail.append("\(cpu) vCPU · \(memory) MiB")
            detail += tuning.summary
        }
        if op == .adapter { detail.append(networkName ?? tr("No network adapter")) }
        if op == .video || op == .create || preset { detail.append(virtioVideo ? "VirtIO-GPU" : "VGA") }
        if op == .clipboard || (([.create, .restore, .clone].contains(op) || preset) && graphics == "vnc" && vncClipboard) {
            detail.append(vncClipboard ? tr("Enable the guest clipboard channel for VNC clients.") :
                              tr("Disable the guest clipboard channel for VNC clients."))
        }
        if graphics != "vnc" { payload.vncClipboard = false }
        if payload.installGuestAgent { detail.append(tr("Install QEMU Guest Agent on first boot")) }
        if op == .create || preset {
            detail.append((windows ? "Windows · UEFI + TPM 2.0" : efi ? "Linux · UEFI" : "Linux · BIOS"))
            if mode == "cloud" { detail.append(preset ? user : user + " · " + tr("Use a trusted cloud image. The new user gets passwordless sudo.")) }
            if op == .create && mode == "template" { detail.append(VMTemplate.identityWarning) }
        }
        if preset {
            payload.start = false
            detail.append(mode == "template" ? tr("Only the template settings will change.") :
                          tr("Saves settings and an optional image reference. No VM or disk copy will be created."))
        }
        if [.create, .clone, .restore].contains(op) || preset {
            detail.append((networkName ?? tr("No network adapter")) + " · " + graphics.uppercased())
            if payload.start { detail.append(tr("Start after creation")) }
            if [.clone, .restore].contains(op) || (op == .create && diskTemplate && (windows || efi)) {
                detail.append(tr("TPM state and UEFI variables are not copied. Encrypted guests may need a recovery key."))
            }
        }
        if op == .newNetwork {
            detail.append([mode.uppercased(), mode != "bridge" && dhcp ? "DHCP" : "", tr("Autostart")].filter { !$0.isEmpty }.joined(separator: " · "))
        }
        if [.resize, .grow, .newDisk].contains(op) || ((op == .create || preset) && mode == "iso") {
            guard (1...65536).contains(size) else { throw Failure(tr("Check the VM settings, hardware limits and selected resources.")) }
            detail.append("\(size) GiB")
        }
        if op == .schedule { detail.append(String(format: "%02d:00", hour)) }
        let title = op == .discard ? (mode == "unmap" ? tr("Enable TRIM") : tr("Disable TRIM")) : op.title
        if let note = op.warning { detail.append(note) }
        let dangerous: [VMAction] = [.forceOff, .undefine, .shutdown, .reboot, .migrate, .adapter, .video, .detach, .poolStop, .poolRemove,
                                     .removeFile, .netStop, .netRemove, .revert, .deleteSnapshot, .deleteBackup, .deleteTemplate, .unschedule, .trim]
        if op != .create || mode != "cloud" { payload.key = "" }
        var change = try RemoteChange(title: title + "?", detail: detail.joined(separator: "\n"), command: RemoteTool.python(.vm),
                                destructive: dangerous.contains(op), input: JSONEncoder().encode(payload),
                                success: op == .trim ? tr("TRIM completed. Check disk usage in Storage.") :
                                    [.shutdown, .reboot].contains(op) ? tr("Request sent. Check the guest state.") : nil,
                                timeout: [.backup, .clone, .restore, .create, .captureTemplate, .migrate].contains(op) ? 14400 : 180)
        if op == .start { change.resultMessage = { VMUSBRequest.startMessage($0) } }
        return change
    }
}
