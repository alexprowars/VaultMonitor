import Foundation

enum Page: String, CaseIterable, Identifiable {
    case dashboard = "Overview", servers = "Servers", processes = "Processes"
    case terminal = "Terminal", packages = "Packages", docker = "Docker", vm = "VM", services = "Services"
    case storage = "Storage", users = "Users", cron = "Cron", logs = "Logs"
    case files = "Files", network = "Network", databases = "Databases"
    case web = "Web Servers", security = "Security", samba = "Samba", history = "Change History"
    case problems = "Problems", hardware = "Hardware"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .dashboard: tr("Overview")
        case .servers: tr("Servers")
        case .hardware: tr("Hardware")
        case .problems: tr("Problem Center")
        case .processes: tr("Processes")
        case .terminal: tr("Terminal")
        case .packages: tr("Packages")
        case .docker: tr("Docker")
        case .vm: tr("Virtual machines")
        case .services: tr("Services")
        case .storage: tr("Storage")
        case .samba: "Samba"
        case .users: tr("Users")
        case .cron: tr("Cron")
        case .logs: tr("Logs")
        case .files: tr("Files")
        case .network: tr("Network")
        case .databases: tr("Databases")
        case .web: tr("Web Servers")
        case .security: tr("Security")
        case .history: tr("Change History")
        }
    }

    var symbol: String {
        switch self {
        case .dashboard: "square.grid.2x2"
        case .servers: "server.rack"
        case .hardware: "cpu"
        case .problems: "exclamationmark.triangle"
        case .processes: "waveform.path.ecg"
        case .terminal: "terminal"
        case .packages: "shippingbox"
        case .docker: "cube"
        case .vm: "desktopcomputer"
        case .services: "square.3.layers.3d"
        case .storage: "internaldrive"
        case .samba: "folder.badge.person.crop"
        case .users: "person.2"
        case .cron: "calendar.badge.clock"
        case .logs: "doc.text"
        case .files: "folder"
        case .network: "network"
        case .databases: "cylinder"
        case .web: "globe"
        case .security: "lock.shield"
        case .history: "clock.arrow.circlepath"
        }
    }
}
