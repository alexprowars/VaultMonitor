import Foundation

struct VMPCIInventory: Decodable, Sendable {
    let status: String
    let groups: [VMPCIGroup]

    var message: String? {
        switch status {
        case "": nil
        case "iommu": tr("No IOMMU groups detected. Check AMD IOMMU or Intel VT-d in firmware and the host kernel settings.")
        case "load": tr("IOMMU is active. Load the vfio-pci driver on the host to check passthrough support.")
        case "unsafe": tr("Unsafe IOMMU or interrupt settings detected. Passthrough is disabled.")
        case "vfio": tr("VFIO is unavailable. Check the host kernel modules and /dev/vfio/vfio.")
        case "kvm": tr("KVM acceleration was not detected. Check /dev/kvm and the QEMU driver.")
        case "permission": tr("Read-only libvirt connection. Check SSH account permissions to manage VMs.")
        default: tr("Libvirt did not confirm PCI passthrough with VFIO for this host.")
        }
    }

    func ordered(for guest: VMGuest) -> [VMPCIGroup] {
        groups.sorted { $0.rank(for: guest) < $1.rank(for: guest) }
    }
}

struct VMPCIMember: Decodable, Identifiable, Sendable {
    let slot, name, kind, code, driver, reason: String
    var id: String { slot }
    var hardware: String { [slot, code, driver].filter { !$0.isEmpty }.joined(separator: " · ") }
    var title: String {
        if name != code { return name }
        let label: String = switch kind {
        case "gpu": "GPU"
        case "media": tr("Multimedia device")
        case "storage": tr("Storage controller")
        case "network": tr("Network adapter")
        case "usb": tr("USB controller")
        case "bridge": tr("PCI bridge")
        default: tr("PCIe device")
        }
        return label + " · " + code
    }
}

struct VMPCIGroup: Decodable, Identifiable, Sendable {
    let id, token, reason, owner, ownerName: String
    let number: Int
    let managed, live: Bool
    let members: [VMPCIMember]

    var gpu: Bool { members.contains { $0.kind == "gpu" } }
    var primary: VMPCIMember? { members.first { $0.kind == "gpu" } ?? members.first }
    var label: String { number < 0 ? tr("No group") : "IOMMU \(number)" }
    var searchText: String {
        ([label, ownerName, gpu ? "GPU" : "PCIe"] + members.map { $0.title + " " + $0.hardware }).joined(separator: " ")
    }

    func rank(for guest: VMGuest) -> Int {
        if owner == guest.id { return 0 }
        if gpu { return 1 }
        return reason.isEmpty && owner.isEmpty ? 2 : 3
    }

    func canDetach(from guest: VMGuest) -> Bool {
        managed && owner == guest.id && guest.off && guest.persistent && !live
    }

    func canAssign(to guest: VMGuest, support: VMPCIInventory) -> Bool {
        support.status.isEmpty && guest.pciGuest == true && guest.off && guest.persistent && !guest.auto &&
            number >= 0 && !members.isEmpty && members.allSatisfy { $0.reason.isEmpty } &&
            owner.isEmpty && !managed && !live && reason.isEmpty
    }

    static func reasonText(_ reason: String) -> String {
        switch reason {
        case "boot": tr("Host boot GPU")
        case "display": tr("Host display in use")
        case "storage": tr("Storage connected")
        case "network": tr("Active network adapter")
        case "usb": tr("USB devices connected")
        case "system": tr("System device or bridge")
        case "virtual": tr("Virtual functions in use")
        case "busy": tr("In use on host")
        case "visibility": tr("Cannot check device usage. Connect as root.")
        case "external": tr("Managed externally")
        case "conflict": tr("Conflicting assignments")
        case "changed": tr("Check group membership")
        case "iommu": tr("No IOMMU isolation")
        default: tr("Unavailable")
        }
    }

    func status(for guest: VMGuest) -> String {
        if !owner.isEmpty && owner != guest.id { return tr("In use by") + " " + ownerName }
        if managed && live { return tr("Connected") }
        if !reason.isEmpty { return Self.reasonText(reason) }
        if managed { return tr("Assigned") }
        return tr("Available")
    }
}

struct VMPCIRequest: Encodable, Sendable {
    enum Operation: String, Encodable, Sendable { case loadVFIO, attachPCI, detachPCI }
    let op: Operation
    let id, stamp, ref, token: String

    static func loadDriver() throws -> RemoteChange {
        let request = Self(op: .loadVFIO, id: "", stamp: "", ref: "", token: "")
        return try RemoteChange(title: tr("Load VFIO") + "?",
                                detail: tr("Run modprobe vfio-pci on the host. Existing module options apply. Boot settings will stay unchanged."),
                                command: RemoteTool.python(.vm), input: JSONEncoder().encode(request),
                                success: tr("VFIO driver loaded"))
    }

    static func change(_ operation: Operation, group: VMPCIGroup, guest: VMGuest,
                       support: VMPCIInventory) throws -> RemoteChange {
        let attaching = operation == .attachPCI
        guard operation != .loadVFIO, support.groups.contains(where: { $0.id == group.id && $0.token == group.token }),
              attaching ? group.canAssign(to: guest, support: support) : group.canDetach(from: guest) else {
            throw Failure(tr("The PCIe device or IOMMU group changed. Refresh and retry."))
        }
        let request = Self(op: operation, id: guest.id, stamp: guest.stamp, ref: group.id, token: group.token)
        var details = [guest.name + " · " + group.label]
        details += group.members.map { $0.slot + " · " + $0.title + ($0.driver.isEmpty ? "" : " · " + $0.driver) }
        if attaching {
            details.append(tr("The entire group will be reserved for this VM. The host loses access while it runs."))
            details.append(tr("After shutdown libvirt restores host drivers. Devices already using vfio-pci stay bound to it."))
            if group.gpu { details.append(tr("VNC keeps the virtual display. Install the GPU driver inside the guest.")) }
        } else {
            details.append(tr("Remove the listed devices from the VM configuration. Host driver settings stay unchanged."))
        }
        return try RemoteChange(title: (attaching ? tr("Assign group") : tr("Detach group")) + "?",
                                detail: details.joined(separator: "\n"), command: RemoteTool.python(.vm),
                                destructive: true, input: JSONEncoder().encode(request),
                                success: attaching ? tr("PCIe group assigned") : tr("PCIe group detached"))
    }
}
