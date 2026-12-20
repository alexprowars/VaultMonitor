import SwiftUI

struct SMBPrincipalMenu: View {
    let info: SambaInventory
    let select: (String) -> Void
    var body: some View {
        Menu {
            ForEach((info.users ?? []).map(\.name), id: \.self) { name in Button(name) { select(name) } }
            Menu(tr("Groups")) {
                ForEach(info.groups, id: \.self) { name in Button("@" + name) { select("@" + name) } }
            }
            Menu(tr("System")) {
                ForEach(info.system, id: \.self) { name in Button(name) { select(name) } }
            }
        } label: { Image(systemName: "person.badge.plus") }
        .fixedSize().help(tr("Add a user or group"))
    }
}
