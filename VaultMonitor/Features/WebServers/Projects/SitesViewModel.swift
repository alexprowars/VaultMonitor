import Foundation
import Observation

struct SiteIdentity: Decodable, Sendable {
    let domains: [String]
    let root: String?
    let runtime: String
    let container: String?
    let pool: PHPDestination?
    let port: Int?
    let tls: Bool
    let certificate: String?
    let expires: TimeInterval?
    let status, milliseconds: Int?
    let failure: String?

    var expiryDate: Date? {
        guard let expires, (0...253402300799).contains(expires) else { return nil }
        return Date(timeIntervalSince1970: expires)
    }
    var days: Int? { Certificate.daysRemaining(until: expiryDate) }

    var runtimeName: String {
        if let pool { return "PHP " + pool.version }
        switch runtime {
        case "php": return "PHP-FPM"
        case "docker": return "Docker"
        case "proxy": return tr("Proxy server")
        case "static": return tr("Static")
        default: return "—"
        }
    }

    var certificateStatus: StatusPresentation? {
        guard tls || expiryDate != nil else { return nil }
        return .certificate(days: days)
    }

    var response: String {
        milliseconds.map { "\($0) " + tr("ms") } ?? "—"
    }

    var webRoot: String? {
        guard let root, root.hasPrefix("/"), !root.contains("$"), !root.split(separator: "/").contains(".."),
              !root.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
        return root
    }

    var url: URL? {
        guard let name = domains.first, (try? SiteName.domain(name)) != nil, let port, [80, 443].contains(port) else { return nil }
        return URL(string: (port == 443 ? "https://" : "http://") + name + "/")
    }
}

struct SiteSnapshot: Decodable, Sendable {
    let summary: SiteIdentity
    let statistics: SiteStatistics
}

struct SiteRow: Identifiable, Sendable {
    let site: NginxSite
    let snapshot: SiteSnapshot?
    var id: String { site.id }
    var info: SiteIdentity? { snapshot?.summary }
    var name: String { info?.domains.first ?? id }
    var stats: SiteStatistics? { snapshot?.statistics }
    var subtitle: String {
        if let domains = info?.domains, domains.count > 1 { return domains.dropFirst().joined(separator: ", ") }
        if name == site.id { return info?.webRoot ?? site.path }
        return site.id
    }

    var status: String {
        if site.issue != nil { return tr("Link conflict") }
        guard let info else { return tr("Unreadable") }
        guard site.enabled else { return tr("Disabled") }
        if let code = info.status { return String(code) }
        switch info.failure {
        case "tls": return tr("TLS error")
        case "timeout": return tr("Timeout")
        case "connection": return tr("No response")
        case "skipped": return tr("Not checked")
        default: return tr("Enabled")
        }
    }

    var displayStatus: StatusPresentation {
        if site.issue != nil || info == nil { return .init(status, .warning) }
        guard site.enabled else { return .enabled(false) }
        if failed { return .init(status, .failure) }
        if let code = info?.status {
            return .init(status, code >= 400 ? .warning : code >= 300 ? .informational : .active)
        }
        if info?.failure == "skipped" { return .init(status, .unknown) }
        return .enabled(true)
    }

    var failed: Bool {
        guard site.enabled else { return false }
        return (info?.status ?? 0) >= 500 || ["tls", "timeout", "connection"].contains(info?.failure)
    }
    var attention: Bool {
        site.issue != nil || info == nil || failed || (info?.status ?? 0) >= 400 ||
        (info?.days ?? 31) <= 30 || (site.enabled && info?.pool?.live == false)
    }

    func matches(_ query: String) -> Bool {
        let fields = [site.path, site.link, info?.root ?? "", info?.runtimeName ?? "", info?.pool?.name ?? "",
                      info?.certificate ?? "", info?.container ?? ""] + (info?.domains ?? [])
        return query.split(whereSeparator: \.isWhitespace).allSatisfy { term in
            fields.contains { $0.localizedCaseInsensitiveContains(term) }
        }
    }
}

struct SitesDashboard: Sendable {
    let inventory: NginxInventory
    let rows: [SiteRow]

    init(inventory: NginxInventory, reports: [String:SiteSnapshot]) {
        self.inventory = inventory
        rows = inventory.sites.map { SiteRow(site: $0, snapshot: reports[$0.path]) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

@MainActor @Observable
final class SitesViewModel {
    enum Filter: CaseIterable { case all, enabled, attention, disabled }
    let dashboard = Feed<SitesDashboard>()
    var query = ""
    var filter = Filter.all
    var checks = false {
        didSet { if checks != oldValue { dashboard.reset() } }
    }
    var project: SiteDetailsModel?
    var back = WebServerTab.sites

    func visible(statistics: Bool) -> [SiteRow] {
        let rows = (dashboard.value?.rows ?? []).filter { row in
            guard row.matches(query) else { return false }
            switch filter {
            case .all: return true
            case .enabled: return row.site.enabled
            case .attention: return row.attention
            case .disabled: return !row.site.enabled && row.site.issue == nil
            }
        }
        return statistics ? rows.sorted { ($0.stats?.minutes?.last ?? -1) > ($1.stats?.minutes?.last ?? -1) } : rows
    }

    func load(on connection: SSHSession, revision: UUID) async {
        let probe = checks
        await dashboard.poll(every: 30, revision: revision, freshFor: 15) {
            let inventory = try await NginxInventory(connection.read(NginxInventory.command))
            let request = WebRequest(action: "sites", paths: inventory.sites.map(\.path), probe: probe)
            let reports = try await request.read([String:SiteSnapshot].self, on: connection)
            return SitesDashboard(inventory: inventory, reports: reports)
        }
    }
}
