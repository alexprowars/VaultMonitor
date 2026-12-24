import SwiftUI

enum SidebarPreferences {
    static let pages: [Page] = [.dashboard, .problems, .hardware, .processes, .services, .docker, .vm, .packages, .files, .storage, .samba,
                               .network, .databases, .web, .users, .cron, .security, .logs, .history, .terminal]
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
    private let pages = SidebarPreferences.pages + [.servers]

    var body: some View {
        SettingsGroup(title: tr("Visible sections"), detail: tr("Hidden sections remain available from the Server menu. Shortcuts stay the same.")) {
            ForEach(0..<((pages.count + 1) / 2), id: \.self) { index in
                HStack(spacing: Spacing.section) {
                    row(pages[index * 2])
                    if index * 2 + 1 < pages.count {
                        row(pages[index * 2 + 1])
                    } else {
                        Color.clear.frame(height: 0)
                    }
                }
            }
            Button(tr("Show all")) { hidden = "" }.buttonStyle(ActionStyle())
                .disabled(pages.allSatisfy { SidebarPreferences.visible($0.rawValue, in: hidden) })
                .frame(maxWidth: .infinity, minHeight: LayoutMetrics.settingsRowHeight.upperBound, alignment: .trailing)
        }
    }

    private func row(_ page: Page) -> some View {
        let visible = Binding(get: { SidebarPreferences.visible(page.rawValue, in: hidden) },
                              set: { hidden = SidebarPreferences.updating(hidden, id: page.rawValue, visible: $0) })
        return SettingsToggle(title: page.title, symbol: page.symbol, isOn: visible)
            .frame(maxWidth: .infinity)
    }
}
