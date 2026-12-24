import Foundation

enum HardwareSection: String, CaseIterable, Identifiable {
    case cpu, memory, gpu, board, sensors, pci, usb, power
    var id: String { rawValue }
    var title: String {
        switch self {
        case .cpu: tr("Processor")
        case .memory: tr("Memory")
        case .gpu: "GPU"
        case .board: tr("Motherboard")
        case .sensors: tr("Sensors")
        case .pci: "PCIe"
        case .usb: "USB"
        case .power: tr("Power draw")
        }
    }

    var updates: Int? {
        switch self {
        case .cpu, .gpu, .sensors, .power: 10
        case .pci, .usb: 30
        default: nil
        }
    }
}

struct HardwareRow: Decodable, Sendable {
    let title, value, detail: String
    let depth: Int
    var label: String {
        switch title {
        case "cores": tr("Physical cores")
        case "threads": tr("Logical CPUs")
        case "board": tr("Motherboard")
        case "system": tr("System")
        default: title
        }
    }
    var contents: String {
        value.replacingOccurrences(of: "No Module Installed", with: tr("Empty slot"))
    }
}

extension Feed where Value == [HardwareRow] {
    func loadHardware(_ section: HardwareSection, on connection: SSHSession) async {
        reset()
        await poll(every: section.updates) {
            let input = try JSONEncoder().encode(["action": "inventory", "section": section.id])
            let output = try await connection.execute(RemoteTool.python(.hardware), input: input)
            return try JSONDecoder().decode([HardwareRow].self, from: Data(output.utf8))
        }
    }
}

extension VMInventory {
    func assignment(_ slot: String, section: HardwareSection) -> (owner: String, filter: String)? {
        if section == .pci, let group = pci?.groups.first(where: { $0.members.contains { $0.slot == slot } }) {
            return (group.ownerName, slot)
        }
        if section == .usb, let device = usb?.first(where: { $0.port == slot }) {
            return (device.ownerName, "USB " + slot)
        }
        return nil
    }
}
