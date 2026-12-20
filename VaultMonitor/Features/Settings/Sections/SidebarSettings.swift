import SwiftUI

enum SidebarPreferences {
    static let pages: [Page] = [.dashboard, .processes, .services, .docker, .packages, .files, .storage, .samba,
                               .network, .firewall, .databases, .web, .ssl, .users, .cron, .security, .logs, .history, .terminal]
    static let keys = "SSH Keys"
    static func visible(_ id: String, in hidden: String) -> Bool {
        !hidden.split(separator: ",").contains(Substring(id))
    }
    static func updating(_ hidden: String, id: String, visible: Bool) -> String {
        var items = Set(hidden.split(separator: ",").map(String.init))
        if visible { items.remove(id) } else { items.insert(id) }
        return items.sorted().joined(separator: ",")
    }
}

struct SidebarSettings: View {
    @AppStorage(Preferences.sidebarKey) private var hidden = ""
    var body: some View {
        SettingsGroup(title: tr("Visible sections"), detail: tr("Hidden sections remain available from the Server menu. Shortcuts stay the same.")) {
            LazyVGrid(columns: [.init(.flexible(), alignment: .leading), .init(.flexible(), alignment: .leading)], spacing: 11) {
                ForEach(SidebarPreferences.pages + [.servers]) { page in
                    row(page.rawValue, page.title, page.symbol)
                }
                row(SidebarPreferences.keys, tr("SSH Keys"), "key")
            }
            Divider()
            HStack {
                Spacer()
                Button(tr("Show all")) { hidden = "" }.buttonStyle(ActionStyle()).disabled(hidden.isEmpty)
            }
        }
    }
    private func row(_ id: String, _ title: String, _ icon: String) -> some View {
        Toggle(isOn: Binding(get: { SidebarPreferences.visible(id, in: hidden) },
                             set: { hidden = SidebarPreferences.updating(hidden, id: id, visible: $0) })) {
            HStack(spacing: Spacing.small) {
                Image(systemName: icon).foregroundStyle(Palette.symbol).frame(width: 19)
                Text(title)
            }
        }.toggleStyle(.checkbox)
    }
}
