import Foundation
import Observation

@MainActor @Observable
final class PaletteViewModel {
    var query = ""
    var extra: [PaletteEntry] = []
    var index = 0
    var loading = false
    var unavailable: [String] = []

    func entries(servers: [SavedServer], keys: [SSHKey], connected: Bool, readOnly: Bool = false) -> [PaletteEntry] {
        var list = SidebarPreferences.pages.map { page in
            PaletteEntry(page.title, "VaultMonitor", page.symbol, page == .samba ? "Samba SMB" : page == .vm ? "VM KVM QEMU libvirt виртуальные машины" : page.rawValue, .page(page))
        }
        list.insert(PaletteEntry(Page.servers.title, "VaultMonitor", Page.servers.symbol, "Servers", .page(.servers)), at: 0)
        list.append(PaletteEntry(tr("Settings"), "VaultMonitor", "gearshape", "Settings", .settings))
        if connected {
            list.append(PaletteEntry(tr("Firewall"), Page.network.title, "shield.lefthalf.filled", "Firewall UFW", .firewall))
            list.append(PaletteEntry("SSL", Page.web.title, "lock.rectangle", "Certbot TLS certificates сертификаты", .ssl))
            if !readOnly {
                list.append(PaletteEntry(tr("New SSH Tab"), "SSH", "terminal", "terminal", .newTab))
                list += ServerUtility.allCases.filter { $0 != .hardware }.map { PaletteEntry($0.title, "SSH", $0.icon, $0.rawValue, .utility($0)) }
            }
        }
        for record in servers {
            let server = record.value
            let encrypted = keys.first { $0.id == server.keyID }?.encrypted == true
            list.append(PaletteEntry(tr("Connect") + " · " + server.name, "SSH", "server.rack", server.host, .connect(server, encrypted)))
        }
        return (list + extra).filter { entry in
            if readOnly {
                switch entry.action {
                case .service, .update, .page(.terminal): return false
                default: break
                }
            }
            return entry.matches(query)
        }
    }

    func load(on session: SSHSession?) async {
        extra.removeAll()
        unavailable.removeAll()
        guard let session else { return }
        loading = true
        defer { loading = false }
        await withTaskGroup(of: (String,[PaletteEntry]?).self) { group in
            group.addTask { ("systemd",try? await PaletteEntry.resources(ServiceRow.parse(session.read(Debian.services)), [], [])) }
            group.addTask { ("Docker",try? await PaletteEntry.resources([], ContainerRow.parse(session.read(Debian.containers)), [])) }
            group.addTask {
                let info = try? await SambaRequest(action: "inventory").read(SambaInventory.self, on: session)
                return ("Samba",info.map { PaletteEntry.resources([], [], $0.shares) })
            }
            for await (name,rows) in group {
                guard !Task.isCancelled else { return }
                if let rows { extra += rows } else { unavailable.append(name) }
            }
        }
    }
}
