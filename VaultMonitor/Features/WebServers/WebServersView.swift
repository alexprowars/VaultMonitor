import SwiftUI

struct WebServersView: View {
    let connection: SSHSession
    @Environment(Workspace.self) private var model
    @Bindable var vm: WebServersViewModel
    var body: some View {
        VStack(spacing: Spacing.row) {
            Picker(tr("Category"), selection: $vm.section) {
                ForEach(WebServerTab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.panelTabStyle().fixedSize().frame(maxWidth: .infinity, alignment: .leading)
            switch vm.section {
            case .nginx:
                RequiresSoftware(.nginx) { NginxView(connection: connection, vm: vm.nginx) }
            case .php:
                PHPView(connection: connection, vm: vm.php)
            case .ssl:
                RequiresSoftware(.certbot) { CertificatesView(connection: connection, vm: vm.certificates) }
            }
        }
        .onChange(of: vm.section) {
            model.sectionRequests.cancel()
            if case .details = model.inspection { model.inspection = nil }
        }
    }
}
