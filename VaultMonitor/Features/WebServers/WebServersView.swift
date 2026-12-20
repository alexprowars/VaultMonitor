import SwiftUI

struct WebServersView: View {
    let connection: SSHSession
    @Environment(Workspace.self) private var model
    @Bindable var vm: WebServersViewModel
    var body: some View {
        VStack(spacing: Spacing.row) {
            PanelTabs(section: $vm.section, titles: ["Nginx", "PHP-FPM"]).frame(maxWidth: .infinity, alignment: .leading)
            if vm.section == 0 { RequiresSoftware(.nginx) { NginxView(connection: connection, vm: vm.nginx) } }
            else { PHPView(connection: connection, vm: vm.php) }
        }
        .onChange(of: vm.section) { model.sectionRequests.cancel() }
    }
}
