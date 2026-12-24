import Foundation
import Observation

enum WebServerTab: String, CaseIterable {
    case sites, nginx = "Nginx", php = "PHP-FPM", ssl = "SSL", statistics, templates

    var title: String {
        switch self {
        case .sites: tr("Sites")
        case .statistics: tr("Statistics")
        case .templates: tr("Templates")
        default: rawValue
        }
    }
}

@MainActor @Observable
final class WebServersViewModel {
    var section: WebServerTab = .sites
    var deletingSite: NginxSite?
    let sites = SitesViewModel()
    let nginx = NginxViewModel()
    let php = PHPViewModel()
    let certificates = CertificatesViewModel()

    func open(_ site: NginxSite) {
        sites.back = section
        sites.project = SiteDetailsModel(site)
        section = .sites
    }

    func closeProject() {
        sites.project = nil
        section = sites.back
    }

    func didDelete(_ site: NginxSite) {
        if sites.project?.site.id == site.id {
            if section == .sites { closeProject() }
            else { sites.project = nil }
        }
        sites.dashboard.reset()
        nginx.inventory.reset()
    }
}
