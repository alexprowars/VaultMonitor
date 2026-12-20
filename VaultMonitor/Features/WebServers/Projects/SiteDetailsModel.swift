import Foundation
import Observation

@MainActor @Observable
final class SiteDetailsModel: Identifiable {
    let site: NginxSite
    let report = Feed<SiteReport>()
    var selected = ""
    var pending: RemoteChange?
    var issue: String?

    init(_ site: NginxSite) { self.site = site }

    func load(on connection: SSHSession) async {
        await report.poll(every: 30) {
            try await WebRequest(action: "report", path: site.path).read(SiteReport.self, on: connection)
        }
    }

    func propose(_ data: SiteReport, changePHP: Bool) {
        do { pending = try change(data, changePHP: changePHP) }
        catch { issue = error.localizedDescription }
    }

    func change(_ data: SiteReport, changePHP: Bool) throws -> RemoteChange {
        var request = WebRequest(action: changePHP ? "switch" : "log", path: site.path,
                                 revision: data.revision, enabled: site.enabled)
        var details = site.path + "\n"
        if changePHP {
            guard let endpoint = data.endpoint, let target = data.targets.first(where: { $0.id == selected }),
                  target.endpoint != endpoint, target.live != false else { throw Failure(tr("Choose a running PHP-FPM pool.")) }
            request.target = target
            details += target.title + "\n" + endpoint + "\n→ " + target.endpoint
        } else {
            guard data.canLog, let domain = data.domains.first else { throw Failure(tr("Invalid path.")) }
            details += "/var/log/nginx/" + domain + ".access.log\n" + tr("This replaces inherited access logging for this site.")
        }
        details += "\n\n" + (site.enabled ? tr("Nginx will test the site and reload all pending configuration changes.")
                                           : tr("The configuration will be tested. The site stays disabled."))
        return try request.change(title: changePHP ? tr("Switch PHP for this site?") : tr("Enable a dedicated access log?"),
                                  detail: details, success: site.enabled ? tr("Site updated and Nginx reloaded.") : tr("Configuration valid."))
    }
}
