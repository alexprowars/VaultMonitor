import SwiftUI

struct DatabasesView: View {
    @Environment(Workspace.self) private var model
    let connection: SSHSession
    @Bindable var vm: DatabasesViewModel
    var body: some View {
        VStack(spacing: Spacing.row) {
            HStack {
                PanelTabs(section: $vm.engine, titles: ["MySQL", "PostgreSQL", "Redis"])
                Spacer()
                if model.changing {
                    ProgressView().controlSize(.small)
                    Text(tr("Operation in progress…")).foregroundStyle(Palette.muted)
                }
            }
            if vm.engine == 2 { RedisView(connection: connection, vm: vm.redis) }
            else { SQLView(connection: connection, vm: vm.sql).id(vm.engine) }
        }
    }
}
