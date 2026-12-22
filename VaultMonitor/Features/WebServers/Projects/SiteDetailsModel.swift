import Foundation
import Observation

@MainActor @Observable
final class SiteDetailsModel: Identifiable {
    enum Tab: CaseIterable {
        case overview, settings, php, ssl, databases, files, logs, backups, deploy
    }

    private(set) var site: NginxSite
    let report = Feed<SiteReport>()
    var tab = Tab.overview
    var selected = ""

    init(_ site: NginxSite) { self.site = site }

    func load(on connection: SSHSession, checks: Bool, events: Bool, releases: Bool) async {
        await report.poll(every: 30) {
            let inventory = try await NginxInventory(connection.read(NginxInventory.command))
            guard let item = inventory.sites.first(where: { $0.id == site.id }) else {
                throw Failure(tr("The Nginx configuration or its links changed. Refresh the list and try again."))
            }
            let request = WebRequest(action: "report", path: item.path, probe: checks && item.enabled,
                                     events: events, releases: releases)
            let data = try await request.read(SiteReport.self, on: connection)
            try Task.checkCancellation()
            site = item
            return data
        }
    }

    func activate(_ release: SiteReleases.Release, in data: SiteReport) throws -> RemoteChange {
        guard let versions = data.releases, versions.choices.contains(release), release.name != versions.active,
              site.issue == nil else { throw Failure(tr("Invalid path.")) }
        let request = WebRequest(action: "release", path: site.path, revision: data.revision,
                                 linkRevision: versions.revision, release: release)
        let detail = versions.link + "\n" + versions.active + " → " + release.name + "\n\n" +
            tr("All sites using this link will switch immediately. Database migrations, service reloads and cache resets are separate.")
        return try request.change(title: tr("Switch release?"), detail: detail, success: tr("Release link updated."))
    }

    func link(_ database: SiteDatabaseLink?, to data: SiteReport) throws -> RemoteChange {
        guard !data.domains.isEmpty, data.metadataError != true, database != nil || data.database != nil else {
            throw Failure(tr("Invalid path."))
        }
        if let database {
            guard ["mysql", "postgres"].contains(database.engine) else { throw Failure(tr("Invalid or reserved database name.")) }
            _ = try database.dump.payload("list")
        }
        let request = WebRequest(action: "database", path: site.path, revision: data.revision,
                                 binding: database, linkRevision: data.database?.revision)
        let title = database == nil ? tr("Unlink database?") : tr("Link database?")
        let name = (database ?? data.database)?.dump.title ?? ""
        return try request.change(title: title, detail: site.path + "\n" + name + "\n\n" +
            tr("Only the link under ~/.local/share/vaultmonitor/sites changes. Database contents and permissions stay the same."),
            success: tr("Database link updated."))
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
