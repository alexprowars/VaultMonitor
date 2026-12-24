import SwiftUI

struct DatabasesView: View {
    @Environment(Workspace.self) private var model
    let connection: SSHSession
    @Bindable var vm: DatabasesViewModel
    @State private var navigation = DraftNavigation()
    // Non-secret fields belong to each engine. Only keep sensitive input
    // while this form is visible, and ask before leaving it with unsent text.
    @State private var redisValue = ""
    @State private var sqlPassword = ""
    @State private var settings = false

    var body: some View {
        let engine = Binding(get: { vm.engine }, set: { next in
            if vm.engine == 2, !redisValue.isEmpty { vm.redis.clearDraft() }
            if vm.engine != 2, !sqlPassword.isEmpty { vm.sql.clearDraft() }
            redisValue = ""
            sqlPassword = ""
            vm.engine = next
        })
        VStack(spacing: Spacing.row) {
            HStack {
                PanelTabs(.primary, section: navigation.selection(engine, dirty: !redisValue.isEmpty || !sqlPassword.isEmpty),
                          titles: ["MySQL", "PostgreSQL", "Redis"])
                    .disabled(model.changing)
                Spacer()
                if model.changing {
                    ProgressView().controlSize(.small)
                    Text(tr("Operation in progress…")).foregroundStyle(Palette.muted)
                } else if vm.engine == 0 {
                    Button { settings = true } label: {
                        Label(tr("Server settings"), systemImage: "slider.horizontal.3")
                    }.buttonStyle(ActionStyle()).disabled(vm.mysql.waitingForService)
                }
            }
            RequiresSoftware(vm.engine == 2 ? .redis : vm.engine == 1 ? .postgres : .mysql) {
                if vm.engine == 2 { RedisView(connection: connection, vm: vm.redis, value: $redisValue) }
                else { SQLView(connection: connection, vm: vm.sql, password: $sqlPassword) }
            }.id(vm.engine)
        }
        .confirmDiscard(navigation)
        .sheet(isPresented: $settings) {
            MySQLSettingsSheet(connection: connection)
        }
    }
}
