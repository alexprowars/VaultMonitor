import SwiftUI

struct WebServersView: View {
    let connection: SSHSession
    @Environment(Workspace.self) private var model
    @Bindable var vm: WebServersViewModel
    var body: some View {
        VStack(spacing: Spacing.row) {
            PanelTabs(.primary, selection: $vm.section, values: WebServerTab.allCases) { $0.title }
                .frame(maxWidth: .infinity, alignment: .leading)
            switch vm.section {
            case .sites, .statistics:
                RequiresSoftware(.nginx, .python) {
                    if vm.section == .sites, let project = vm.sites.project {
                        SiteDetails(connection: connection, vm: project).id(project.id)
                    } else {
                        SitesView(connection: connection, web: vm, vm: vm.sites, statistics: vm.section == .statistics)
                    }
                }
            case .nginx:
                RequiresSoftware(.nginx) { NginxView(connection: connection, vm: vm.nginx) }
            case .php:
                PHPView(connection: connection, vm: vm.php)
            case .ssl:
                RequiresSoftware(.certbot) { CertificatesView(connection: connection, vm: vm.certificates) }
            case .templates:
                NginxTemplatesView()
            }
        }
        .sheet(item: $vm.deletingSite) { SiteDeletionSheet(connection: connection, site: $0) }
        .onChange(of: vm.section) {
            model.sectionRequests.cancel()
            if case .details = model.inspection { model.inspection = nil }
        }
    }
}
