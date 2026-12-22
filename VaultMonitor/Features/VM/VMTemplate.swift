import Foundation

struct VMTemplate: Decodable, Identifiable, Sendable {
    struct Reference: Codable, Equatable, Sendable {
        let id, pool, stamp: String
    }

    let id, name: String
    var stamp = "", pool = "", mode = "iso", graphics = "vnc"
    var network = "", image = "", sourcePool = "", imageStamp = "", user = ""
    var cpu = 2, memory = 2048, size = 32
    var windows = false, efi = false, vncClipboard = false
    var virtioVideo: Bool?
    var installGuestAgent: Bool?
    var driveCount = 0
    var tuning = VMTuning(), targets: [String] = []
    var bytes = 0.0, date = 0.0

    static let builtins = [
        VMTemplate(id: "debian", name: "Debian"),
        VMTemplate(id: "ubuntu", name: "Ubuntu Server", memory: 4096, size: 40),
        VMTemplate(id: "fedora", name: "Fedora Workstation", cpu: 4, memory: 8192, size: 64, efi: true),
        VMTemplate(id: "windows", name: "Windows 11", cpu: 4, memory: 8192, size: 80, windows: true, efi: true),
        VMTemplate(id: "cloud", name: "Linux · Cloud-init", mode: "cloud", user: "debian")
    ]

    var builtin: Bool { pool.isEmpty }
    var hasDisks: Bool { mode == "template" }
    var reference: Reference? { builtin ? nil : Reference(id: id, pool: pool, stamp: stamp) }
    var source: String {
        switch mode {
        case "template": tr("Disk copies") + " · \(driveCount)"
        case "cloud": "Cloud-init"
        case "import": tr("Import disk")
        default: tr("Installer ISO")
        }
    }
    var allocation: String {
        let firmware = windows ? "UEFI + TPM 2.0" : efi ? "UEFI" : "BIOS"
        var labels = ["\(cpu) vCPU", tr("Memory") + " " + Format.bytes(Double(memory) * 1024 * 1024)]
        if mode == "iso" { labels.append(tr("Disk") + " " + Format.bytes(Double(size) * 1024 * 1024 * 1024)) }
        return (labels + [firmware, graphics.uppercased(), virtioVideo == true ? "VirtIO-GPU" : "VGA"]).joined(separator: " · ")
    }

    static var identityWarning: String {
        tr("The VM gets a new UUID and MAC. Guest accounts, keys and network settings are copied with the disks. Check them before connecting to a network.")
    }

    static func validateName(_ label: String) throws {
        guard (1...80).contains(label.unicodeScalars.count), !label.contains("/"), !label.contains("\\"),
              label == label.trimmingCharacters(in: .whitespacesAndNewlines),
              label.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw Failure(tr("Use 1–80 printable characters without slashes for the template name."))
        }
    }

    func draft(_ op: VMAction, inventory: VMInventory, preferredPool: String) -> VMRequest {
        var request = VMRequest(op, subject: op == .newTemplate ? "" : name)
        let pools = inventory.availablePools
        if let location = pools.first(where: { $0.id == (builtin ? preferredPool : pool) }) ?? pools.first {
            request.select(location)
        }
        request.template = reference
        if op == .newTemplate || op == .editTemplate { request.name = name }
        if op == .deleteTemplate {
            if hasDisks { request.subject += " · " + source + " · " + Format.bytes(bytes) }
            return request
        }
        request.cpu = cpu
        request.tuning = tuning
        request.memory = memory
        request.size = mode == "iso" ? size : 32
        request.windows = windows
        request.efi = efi
        request.graphics = graphics
        request.vncClipboard = vncClipboard
        request.virtioVideo = virtioVideo == true
        request.installGuestAgent = mode == "cloud" && installGuestAgent == true
        request.network = builtin ? inventory.networks.first { $0.active && $0.name == "default" }?.id ?? "" : network
        request.mode = mode
        request.image = image
        request.imageStamp = imageStamp
        request.sourcePool = sourcePool
        request.user = mode == "cloud" ? user : "debian"
        return request
    }
}

extension VMRequest {
    var configuringTemplate: Bool { op == .newTemplate || op == .editTemplate }
    var usesWizard: Bool { op == .create || configuringTemplate }
    var diskTemplate: Bool { usesWizard && mode == "template" }

    mutating func clearImage() {
        image = ""
        imageStamp = ""
        sourcePool = ""
    }

    mutating func resolveTemplate(in data: VMInventory) throws -> [String] {
        var warnings: [String] = []
        if let template, !data.templates.contains(where: { $0.reference == template }) {
            throw Failure(tr("The VM or one of its resources changed. Refresh and retry."))
        }
        if !image.isEmpty && !data.files.contains(where: {
            $0.id == image && $0.stamp == imageStamp && $0.pool == sourcePool && $0.iso == (mode == "iso")
                && ($0.iso || !data.machines.contains { guest in guest.disks.contains { $0.path == image } })
        }) {
            clearImage()
            warnings.append(tr("The saved image has changed or is unavailable. Select it again."))
        }
        if !network.isEmpty && !data.networks.contains(where: { $0.id == network && $0.active }) {
            network = ""
            tuning.nics = []
            warnings.append(tr("The saved network is unavailable. No adapter is selected."))
        }
        if vncClipboard && data.supportsClipboard != true {
            vncClipboard = false
            warnings.append(tr("The clipboard channel is unavailable on this host."))
        }
        return warnings
    }

    func settingsTemplate() -> VMRequest {
        var copy = self
        copy.op = .newTemplate
        copy.subject = ""
        copy.template = nil
        copy.key = ""
        copy.start = false
        return copy
    }
}
