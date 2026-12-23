import Foundation

enum VMGuestTab: CaseIterable {
    case overview, console, snapshots, backups, settings

    var title: String {
        switch self {
        case .overview: tr("Overview")
        case .console: tr("Console")
        case .snapshots: tr("Snapshots")
        case .backups: tr("Backups")
        case .settings: tr("Settings")
        }
    }
}

/// One destination drives the visible tabs, settings selection and inventory request.
enum VMSection: String, CaseIterable, Identifiable {
    case machines, storage, images, networks, templates, backups
    case monitoring, console, snapshots, guestBackups
    case general, processor, disks, adapter, usb, pci, display, shares, agent, ssh

    static let hostTabs: [Self] = [.machines, .storage, .networks, .templates, .backups]
    static let storageTabs: [Self] = [.storage, .images]
    static var settingsGroups: [(title: String, items: [Self])] {
        [(tr("General"), [.general, .processor, .disks, .adapter]),
         (tr("Devices"), [.usb, .pci, .display]),
         (tr("Integration"), [.shares, .agent, .ssh])]
    }

    var id: String { rawValue }
    var guestTab: VMGuestTab? {
        switch self {
        case .machines, .storage, .images, .networks, .templates, .backups: nil
        case .monitoring: .overview
        case .console: .console
        case .snapshots: .snapshots
        case .guestBackups: .backups
        default: .settings
        }
    }

    var inventorySection: String {
        switch self {
        case .guestBackups: "backups"
        case .general, .processor, .disks, .adapter, .display, .ssh: "machines"
        default: rawValue
        }
    }

    var title: String {
        switch self {
        case .machines: tr("Machines")
        case .storage: tr("Storage")
        case .images: tr("Images and disks")
        case .templates: tr("Templates")
        case .networks: tr("Networks")
        case .backups, .guestBackups: tr("Backups")
        case .monitoring: tr("Overview")
        case .console: tr("Console")
        case .snapshots: tr("Snapshots")
        case .general: tr("General settings")
        case .processor: tr("CPU and memory")
        case .disks: tr("Disks")
        case .adapter: tr("Network adapter")
        case .usb: "USB"
        case .pci: "GPU / PCIe"
        case .display: tr("Display")
        case .shares: tr("Shared folders")
        case .agent: tr("Guest Agent")
        case .ssh: "SSH"
        }
    }

    var symbol: String {
        switch self {
        case .general: "slider.horizontal.3"
        case .processor: "cpu"
        case .disks: "internaldrive"
        case .adapter: "network"
        case .usb: "cable.connector"
        case .pci: "memorychip"
        case .display: "display"
        case .shares: "folder"
        case .agent: "waveform.path.ecg"
        case .ssh: "terminal"
        default: "desktopcomputer"
        }
    }
}
