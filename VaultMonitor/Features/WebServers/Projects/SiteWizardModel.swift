import Foundation
import Observation

@MainActor @Observable
final class SiteWizardModel {
    let targets = Feed<[PHPDestination]>()
    var step = 0
    var domain = ""
    var folder = ""
    var root = ""
    var pool = ""
    var tls = false
    var email = ""
    var terms = false
    var database = "" {
        didSet {
            if oldValue != database { createUser = false }
        }
    }
    var dbName = ""
    var createUser = false {
        didSet {
            if !createUser { clearLogin() }
        }
    }
    var username = ""
    var password = ""
    var confirmation = ""
    var issue: String?
    var pending: RemoteChange?

    var host: String { domain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
    var directory: String { root.isEmpty ? "/var/www/" + host : root }
    var site: NginxSite {
        NginxSite(id: (folder.isEmpty ? "" : folder + "/") + host + ".conf", state: .disabled)
    }
    var selected: PHPDestination? { targets.value?.first { $0.id == pool } }

    func validateSite() throws {
        try SiteName.domain(host)
        try SiteName.validate(host)
        guard NginxSite.validPath(site.id), site.link.utf8.count <= 255,
              directory.wholeMatch(of: #//(?:var/www|srv)/[a-zA-Z0-9_][a-zA-Z0-9_./-]*/#) != nil,
              !directory.hasSuffix("/"), !directory.contains("//"),
              !directory.split(separator: "/").contains(where: { $0.hasPrefix(".") }) else {
            throw Failure(tr("Choose a directory below /var/www or /srv without spaces, hidden components or symbolic links."))
        }
        if !pool.isEmpty && (selected == nil || selected?.live == false) { throw Failure(tr("Choose a running PHP-FPM pool.")) }
    }

    func clearLogin() {
        username = ""
        password = ""
        confirmation = ""
        pending = nil
    }

    var withLogin: Bool { !database.isEmpty && createUser }
    var account: String { database == "mysql" ? username + "@localhost" : username }

    private func validateLogin() throws {
        if database == "mysql" {
            try Database.check(username, host: "localhost")
            guard !["root", "mysql", "mariadb.sys", "debian-sys-maint"].contains(username.lowercased()),
                  !username.lowercased().hasPrefix("mysql.") else { throw Failure(tr("Protected account.")) }
        } else {
            try Postgres.check(username)
            guard !["postgres", "public", "current_role", "current_user", "session_user", "none"].contains(username.lowercased())
            else { throw Failure(tr("This is a protected PostgreSQL role or database.")) }
        }
        guard !password.isEmpty, password.utf8.count <= 255,
              !password.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
            throw Failure(tr("Enter a password without control characters."))
        }
        guard password.utf8.elementsEqual(confirmation.utf8) else { throw Failure(tr("Passwords do not match.")) }
    }

    func validateServices() throws {
        if tls { _ = try Certificate.issue(host, email: email, accepted: terms) }
        if !database.isEmpty {
            guard ["mysql", "postgres"].contains(database),
                  dbName.wholeMatch(of: /[a-zA-Z_][a-zA-Z0-9_]{0,62}/) != nil,
                  !dbName.lowercased().hasPrefix("pg_") else { throw Failure(tr("Use letters, digits and underscores for the new database name.")) }
            guard !(Database.reserved + ["postgres", "template0", "template1"]).contains(dbName.lowercased()) else {
                throw Failure(tr("Invalid or reserved database name."))
            }
            if withLogin { try validateLogin() }
        }
    }

    var summary: String {
        var lines = [host, site.path, "→ " + site.linkPath, directory]
        if let selected { lines.append(selected.title + " · " + selected.endpoint) }
        if tls { lines.append("HTTPS · Let’s Encrypt · " + email) }
        if !database.isEmpty { lines.append((database == "mysql" ? "MySQL / MariaDB" : "PostgreSQL") + " · " + dbName) }
        if withLogin { lines.append(tr("Database user") + " · " + account + " → " + dbName) }
        return lines.joined(separator: "\n")
    }

    func create() throws -> RemoteChange {
        try validateSite()
        try validateServices()
        let request = WebRequest(action: "create", path: site.path, target: selected, domain: host, root: directory, tls: tls,
                                 terms: tls && terms, email: tls ? email : nil, database: database.isEmpty ? nil : database,
                                 dbName: database.isEmpty ? nil : dbName,
                                 dbLogin: withLogin ? .init(name: username, password: password) : nil)
        let note = tr("This will publish the document root, test the configuration and reload Nginx. Existing files will not be overwritten.")
        return try request.change(title: tr("Create and enable this site?"), detail: summary + "\n\n" + note,
                                  success: tr("Site enabled and Nginx reloaded.") + "\n" + summary)
    }

    func next() {
        issue = nil
        do {
            switch step {
            case 0: try validateSite(); step = 1
            case 1: try validateServices(); step = 2
            default: pending = try create()
            }
        } catch { issue = error.localizedDescription }
    }
}
