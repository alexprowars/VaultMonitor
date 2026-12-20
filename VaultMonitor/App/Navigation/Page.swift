import Foundation

enum Page: String, CaseIterable, Identifiable {
    case dashboard = "Overview", servers = "Servers", processes = "Processes"
    case terminal = "Terminal", packages = "Packages", docker = "Docker", services = "Services"
    case storage = "Storage", users = "Users", cron = "Cron", logs = "Logs"
    case files = "Files", network = "Network", firewall = "Firewall", databases = "Databases"
    case web = "Web Servers", ssl = "SSL", security = "Security", samba = "Samba", history = "Change History"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .dashboard: tr("Overview")
        case .servers: tr("Servers")
        case .processes: tr("Processes")
        case .terminal: tr("Terminal")
        case .packages: tr("Packages")
        case .docker: tr("Docker")
        case .services: tr("Services")
        case .storage: tr("Storage")
        case .samba: "Samba / SMB"
        case .users: tr("Users")
        case .cron: tr("Cron")
        case .logs: tr("Logs")
        case .files: tr("Files")
        case .network: tr("Network")
        case .firewall: tr("Firewall")
        case .databases: tr("Databases")
        case .web: tr("Web Servers")
        case .ssl: "SSL"
        case .security: tr("Security")
        case .history: tr("Change History")
        }
    }

    var symbol: String {
        switch self {
        case .dashboard: "square.grid.2x2"
        case .servers: "server.rack"
        case .processes: "waveform.path.ecg"
        case .terminal: "terminal"
        case .packages: "shippingbox"
        case .docker: "cube"
        case .services: "square.3.layers.3d"
        case .storage: "internaldrive"
        case .samba: "folder.badge.person.crop"
        case .users: "person.2"
        case .cron: "calendar.badge.clock"
        case .logs: "doc.text"
        case .files: "folder"
        case .network: "network"
        case .firewall: "shield.lefthalf.filled"
        case .databases: "cylinder"
        case .web: "globe"
        case .ssl: "lock.rectangle"
        case .security: "lock.shield"
        case .history: "clock.arrow.circlepath"
        }
    }
}
