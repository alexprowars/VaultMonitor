import Foundation
import Observation

@MainActor @Observable
final class SiteWizardModel {
    enum Input: Hashable, Sendable {
        case template, parameter(String), certificate
        case domain, aliases, root, systemUser, pool, poolVersion, poolName, destination, dockerPort, port, entry
        case wpAdmin, wpEmail, wpPassword, dbName, username, password, confirmation, email, terms, basicUser, basicPassword, upload, timeout

        var step: Int {
            switch self {
            case .domain, .aliases, .root, .template: 0
            case .email, .terms, .basicUser, .basicPassword, .upload, .timeout, .certificate: 2
            default: 1
            }
        }
    }

    typealias Issue = FormIssue<Input>
    var problem: Issue?

    var dirty: Bool {
        kind != .staticSite || !domain.isEmpty || !aliases.isEmpty || addWWW || canonical != "none" ||
        !folder.isEmpty || !root.isEmpty || !certificate.isEmpty || tls || !forceHTTPS || http2 || http3 ||
        upload != "64" || timeout != "60" || !allowed.isEmpty || basic || !basicUser.isEmpty ||
        dedicatedUser || !systemUser.isEmpty || !poolName.isEmpty || !pool.isEmpty || installLaravel ||
        !queue || !scheduler || processManager != .systemd || entry != "server.js" || port != "3000" ||
        !destination.isEmpty || !wpAdmin.isEmpty || !wpEmail.isEmpty || !email.isEmpty || terms ||
        !database.isEmpty || !dbName.isEmpty || createUser || !username.isEmpty
    }

    let catalog = Feed<SiteCatalog>()
    let library = TemplateLibrary()
    let preview = Feed<SitePreview>()
    let coverage = Feed<CertificateCoverage>()
    private var checkedNames: [String] = []
    private(set) var template: NginxTemplate?
    private(set) var templateKeys: Set<String> = []
    var parameterValues: [String: String] = [:]
    var custom: Bool { kind == .customTemplate }
    var needsFiles: Bool { custom ? templateKeys.contains("root") : kind.needsFiles }
    var usesPHP: Bool { custom ? !templateKeys.isDisjoint(with: ["php_endpoint", "php_version"]) : kind.usesPHP }
    var hasAliases: Bool { !custom || templateKeys.contains("server_names") }
    var accessStep: Bool { !custom || tls || basic }
    var canIssue: Bool { !custom || templateKeys.contains("acme_root") }

    func selectTemplate(_ value: NginxTemplate?) {
        template = value
        templateKeys = value?.keys ?? []
        parameterValues = value?.defaults ?? [:]
        pool = ""
        poolName = ""
        poolVersion = catalog.value?.versions.first ?? ""
        dedicatedUser = false
        systemUser = ""
        basic = templateKeys.contains("auth_file")
        basicUser = ""
        basicPassword = ""
        tls = templateKeys.contains("ssl_certificate")
        certificate = ""
        terms = false
        canonical = "none"
        http2 = false
        http3 = false
        forceHTTPS = !custom
        allowed = ""
        upload = "64"
        timeout = "60"
        checkedNames = []
        coverage.reset()
        preview.reset()
        pending = nil
        problem = nil
        issue = nil
    }

    var kind = SiteKind.staticSite {
        didSet {
            guard kind != oldValue else { return }
            if custom || oldValue == .customTemplate { selectTemplate(nil) }
            if !kind.usesPHP { pool = "" }
            if kind != .laravel { installLaravel = false }
            if kind == .wordpress {
                database = "mysql"
                createUser = true
                dedicatedUser = true
            } else if oldValue == .wordpress || !kind.needsFiles {
                database = ""
                wpPassword = ""
                dedicatedUser = false
            }
        }
    }
    var aliases = ""
    private var addWWW = false
    var canonical = "none"
    var certificate = ""
    var forceHTTPS = true
    var http2 = false
    var http3 = false
    var upload = "64"
    var timeout = "60"
    var allowed = ""
    var basic = false { didSet { if !basic { basicPassword = "" } } }
    var basicUser = ""
    var basicPassword = ""
    var dedicatedUser = false
    var systemUser = ""
    var poolVersion = ""
    var poolName = ""
    var installLaravel = false {
        didSet {
            if installingLaravel && !database.isEmpty { createUser = true }
        }
    }
    var installingLaravel: Bool { kind == .laravel && installLaravel }
    var requiresLogin: Bool { kind == .wordpress || (installingLaravel && !database.isEmpty) }
    var queue = true
    var scheduler = true
    var processManager = SiteProcessManager.systemd
    var managesProcesses: Bool { kind == .node || (kind == .laravel && (queue || scheduler)) }
    var needsComposer: Bool { installingLaravel && catalog.value?.composer == false }
    var usesSupervisor: Bool { managesProcesses && processManager == .supervisor }
    var needsSupervisor: Bool { usesSupervisor && catalog.value?.supervisor == false }
    var supervisorUnavailable: Bool { usesSupervisor && catalog.value?.supervisorRunning == false }
    var missingDependencies: Bool { needsComposer || needsSupervisor || supervisorUnavailable }
    var entry = "server.js"
    var port = "3000"
    var dockerPort = 0
    var destination = ""
    var wpAdmin = ""
    var wpEmail = ""
    var wpPassword = ""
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
            if oldValue != database {
                createUser = requiresLogin
                if installingLaravel && requiresLogin {
                    if dbName.isEmpty { dbName = suggestedName }
                    if username.isEmpty { username = suggestedName }
                }
            }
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
    var directory: String {
        if root.isEmpty { return "/var/www/" + host }
        return root.hasSuffix("/") ? String(root.dropLast()) : root
    }
    var site: NginxSite {
        NginxSite(id: (folder.isEmpty ? "" : folder + "/") + host + ".conf", state: .disabled)
    }
    var selected: PHPDestination? { usesPHP ? catalog.value?.targets.first { $0.id == pool } : nil }
    var newPool: Bool { usesPHP && pool.isEmpty }
    var userAllowed: Bool { needsFiles && (!usesPHP || newPool) }
    var publicPath: String { directory + (kind.framework ? "/public" : "") }
    var suggestedName: String {
        let suffix = host.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "_" }
        return "web_" + String(suffix.prefix(26))
    }
    private var pairedAlias: String { host.hasPrefix("www.") ? String(host.dropFirst(4)) : "www." + host }
    private var aliasList: [Substring] { aliases.split(whereSeparator: { $0.isWhitespace || $0 == "," }) }
    var includeWWW: Bool {
        get { addWWW || canonical != "none" || aliasList.contains { $0.lowercased() == pairedAlias } }
        set {
            addWWW = newValue
            if !newValue {
                canonical = "none"
                let remaining = aliasList.filter { $0.lowercased() != pairedAlias }
                if remaining.count != aliasList.count { aliases = remaining.joined(separator: ", ") }
            }
        }
    }
    var domains: [String] {
        var names = [host]
        guard hasAliases else { return names }
        if includeWWW { names.append(pairedAlias) }
        for item in aliasList.map({ $0.lowercased() }) {
            if !names.contains(item) { names.append(item) }
        }
        return names
    }

    var coverageKey: [String] { tls && !certificate.isEmpty ? [certificate] + domains : [] }
    var currentCoverage: CertificateCoverage? { checkedNames == coverageKey ? coverage.value : nil }
    var canReview: Bool { coverageKey.isEmpty || currentCoverage?.uncovered.isEmpty == true }
    var canRemoveWWW: Bool {
        !host.hasPrefix("www.") && includeWWW && currentCoverage?.uncovered == [pairedAlias]
    }

    func checkCertificate(on connection: SSHSession) async {
        guard !Task.isCancelled else { return }
        coverage.reset()
        checkedNames = coverageKey
        guard !checkedNames.isEmpty else { return }
        let request = WebRequest(action: "certificate", certificate: certificate, domains: domains)
        await coverage.poll { try await request.read(CertificateCoverage.self, on: connection) }
    }

    func load(on connection: SSHSession) async {
        await catalog.poll { try await WebRequest(action: "catalog").read(SiteCatalog.self, on: connection) }
        if poolVersion.isEmpty { poolVersion = catalog.value?.versions.first ?? "" }
        if dockerPort == 0 { dockerPort = catalog.value?.ports.first?.port ?? 0 }
    }

    func validateSite() throws {
        if custom && template == nil { throw Issue(.template, tr("Select an Nginx template.")) }
        for (index, domain) in domains.enumerated() {
            try Issue.check(index == 0 ? .domain : .aliases) { try SiteName.domain(domain) }
        }
        try Issue.check(.domain) { try SiteName.validate(host) }
        guard domains.count <= 32, NginxSite.validPath(site.id), site.link.utf8.count <= 255 else {
            throw Issue(.aliases, tr("Check the domain list and site directory. Use up to 32 names."))
        }
        guard needsFiles else { return }
        let path = directory
        let shared = path.prefixMatch(of: #//(?:var/www|srv)/[a-zA-Z0-9_]/#) != nil
        let home = path.prefixMatch(of: #//home/[a-zA-Z0-9_][a-zA-Z0-9_.-]*/www(?:/|$)/#) != nil
        guard shared || home, path.utf8.count < 4096,
              path.dropFirst().split(separator: "/", omittingEmptySubsequences: false).allSatisfy({
                  $0.wholeMatch(of: /[a-zA-Z0-9_-][a-zA-Z0-9_.-]{0,254}/) != nil
              }) else {
            throw Issue(.root, tr("Choose a folder under /var/www or /srv, or use /home/<user>/www or a subfolder. Avoid spaces, hidden folders and symbolic links."))
        }
    }

    func clearLogin() {
        username = ""
        password = ""
        confirmation = ""
        pending = nil
    }

    func clearSecrets() {
        clearLogin()
        wpPassword = ""
        basicPassword = ""
        preview.reset()
    }

    var withLogin: Bool { !database.isEmpty && createUser }
    var account: String { database == "mysql" ? username + "@localhost" : username }

    private func validateLogin() throws {
        if database == "mysql" {
            try Issue.check(.username) { try Database.check(username, host: "localhost") }
            guard !["root", "mysql", "mariadb.sys", "debian-sys-maint"].contains(username.lowercased()),
                  !username.lowercased().hasPrefix("mysql.") else { throw Issue(.username, tr("Protected account.")) }
        } else {
            try Issue.check(.username) { try Postgres.check(username) }
            guard !["postgres", "public", "current_role", "current_user", "session_user", "none"].contains(username.lowercased())
            else { throw Issue(.username, tr("This is a protected PostgreSQL role or database.")) }
        }
        guard !password.isEmpty, password.utf8.count <= 255,
              !password.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
            throw Issue(.password, tr("Enter a password without control characters."))
        }
        guard password.utf8.elementsEqual(confirmation.utf8) else { throw Issue(.confirmation, tr("Passwords do not match.")) }
    }

    func validateServices() throws {
        if let template {
            for parameter in template.parameters {
                try Issue.check(.parameter(parameter.key)) {
                    try parameter.validate(parameterValues[parameter.key] ?? parameter.defaultValue)
                }
            }
        }
        if needsSupervisor { throw Failure(tr("Install Supervisor on the server or select systemd.")) }
        if supervisorUnavailable { throw Failure(tr("Check that Supervisor is running and accessible to this SSH user.")) }
        if installingLaravel {
            guard !needsComposer else { throw Failure(tr("Install Composer 2 on the server to create a Laravel project.")) }
            guard database.isEmpty || withLogin else { throw Failure(tr("Create a database user for the new Laravel project.")) }
        }
        if usesPHP {
            if newPool {
                guard !poolVersion.isEmpty else { throw Issue(.poolVersion, tr("Select an installed PHP-FPM version.")) }
                if !poolName.isEmpty && (poolName.lowercased() == "global" ||
                    poolName.wholeMatch(of: /[a-zA-Z0-9_][a-zA-Z0-9_.-]{0,62}/) == nil) {
                    throw Issue(.poolName, tr("Use letters, numbers, underscores, dots or hyphens in the pool name."))
                }
            } else if selected == nil || selected?.live == false {
                throw Issue(.pool, tr("Choose a running PHP-FPM pool."))
            }
        }
        if userAllowed && dedicatedUser && !systemUser.isEmpty &&
            (["root", "nobody", "www-data"].contains(systemUser) || systemUser.wholeMatch(of: /[a-z_][a-z0-9_-]{0,30}/) == nil) {
            throw Issue(.systemUser, tr("Use a new Linux username with lowercase letters, digits, underscores or hyphens."))
        }
        if kind == .node {
            guard let port = Int(port), (1024...65535).contains(port),
                  entry.wholeMatch(of: #/(?:[a-zA-Z0-9_][a-zA-Z0-9_.-]*/)*[a-zA-Z0-9_][a-zA-Z0-9_.-]*\.[cm]?js/#) != nil else {
                throw Issue((1024...65535).contains(Int(self.port) ?? -1) ? .entry : .port, tr("Enter a Node.js entry file and a port from 1024 to 65535."))
            }
        }
        if kind == .docker && !(catalog.value?.ports.contains { $0.port == dockerPort } ?? false) {
            throw Issue(.dockerPort, tr("Select a published container port."))
        }
        if kind == .proxy || kind == .redirect {
            guard let url = URLComponents(string: destination), ["http", "https"].contains(url.scheme),
                  url.host != nil, url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else {
                throw Issue(.destination, tr("Enter an HTTP or HTTPS address without credentials or a query."))
            }
        }
        if kind == .wordpress {
            let message = tr("Provide WordPress admin details and a password of at least 8 characters.")
            guard database == "mysql", withLogin else { throw Failure(message) }
            guard wpAdmin.wholeMatch(of: /[a-zA-Z0-9_][a-zA-Z0-9_.-]{0,59}/) != nil else { throw Issue(.wpAdmin, message) }
            guard wpEmail.wholeMatch(of: /[a-zA-Z0-9_+.][a-zA-Z0-9_+.-]*@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,63}/) != nil else {
                throw Issue(.wpEmail, message)
            }
            guard wpPassword.count >= 8, wpPassword.utf8.count <= 255,
                  !wpPassword.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
                throw Issue(.wpPassword, message)
            }
        }
        if !database.isEmpty {
            guard ["mysql", "postgres"].contains(database),
                  dbName.wholeMatch(of: /[a-zA-Z_][a-zA-Z0-9_]{0,62}/) != nil,
                  !dbName.lowercased().hasPrefix("pg_") else { throw Issue(.dbName, tr("Use letters, digits and underscores for the new database name.")) }
            guard !(Database.reserved + ["postgres", "template0", "template1"]).contains(dbName.lowercased()) else {
                throw Issue(.dbName, tr("Invalid or reserved database name."))
            }
            if withLogin { try validateLogin() }
        }
    }

    func options() throws -> SiteOptions {
        try validateSite()
        try validateServices()
        if tls && certificate.isEmpty {
            guard canIssue else { throw Issue(.certificate, tr("Select an existing certificate or add acme_root to the template.")) }
            do {
                _ = try Certificate.issue(domains.joined(separator: ","), email: email, accepted: terms)
            } catch let invalid as Certificate.Issue {
                switch invalid.target {
                case .domains: throw Issue(.domain, invalid.message)
                case .email: throw Issue(.email, invalid.message)
                case .terms: throw Issue(.terms, invalid.message)
                }
            }
        }
        guard let size = Int(upload), (1...4096).contains(size), let seconds = Int(timeout), (1...3600).contains(seconds) else {
            throw Issue((1...4096).contains(Int(upload) ?? -1) ? .timeout : .upload, tr("Use 1–4096 MB for uploads and 1–3600 seconds for timeouts."))
        }
        if basic {
            guard basicUser.wholeMatch(of: /[a-zA-Z0-9_][a-zA-Z0-9_.-]{0,62}/) != nil else {
                throw Issue(.basicUser, tr("Enter a valid Basic Auth username and password."))
            }
            guard (1...255).contains(basicPassword.utf8.count),
                  !basicPassword.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
                throw Issue(.basicPassword, tr("Enter a valid Basic Auth username and password."))
            }
        }
        let addresses = allowed.split(whereSeparator: { $0.isWhitespace || $0 == "," }).map(String.init)
        var opt = SiteOptions(kind: kind, aliases: Array(domains.dropFirst()), canonical: canonical,
                              certificate: tls && !certificate.isEmpty ? certificate : nil,
                              forceHTTPS: tls && forceHTTPS, http2: tls && http2, http3: tls && http3,
                              uploadMB: size, timeout: seconds, allow: addresses,
                              basicUser: basic ? basicUser : nil,
                              systemUser: userAllowed && dedicatedUser ? (systemUser.isEmpty ? suggestedName : systemUser) : nil)
        if newPool {
            opt.poolVersion = poolVersion
            opt.poolName = poolName.isEmpty ? suggestedName : poolName
        }
        if managesProcesses { opt.processManager = processManager }
        switch kind {
        case .customTemplate:
            opt.template = try template?.selection(values: parameterValues)
        case .laravel:
            opt.scheduler = scheduler
            opt.queue = queue
            if installingLaravel { opt.installLaravel = true }
        case .wordpress: opt.wpAdmin = wpAdmin; opt.wpEmail = wpEmail
        case .node: opt.entry = entry; opt.port = Int(port)
        case .docker:
            opt.port = dockerPort
            opt.container = catalog.value?.ports.first { $0.port == dockerPort }?.name
        case .proxy, .redirect: opt.destination = destination
        default: break
        }
        return opt
    }

    var summary: String {
        let version = preview.value?.laravelVersion.map { " " + String($0) } ?? ""
        var lines = [kind.title + version + " · " + domains.joined(separator: ", "), site.path, "→ " + site.linkPath]
        if let template { lines.insert(tr("Template") + " · " + template.name, at: 0) }
        if needsFiles { lines.append(publicPath) }
        if installingLaravel {
            lines.append(tr("Install Laravel with Composer and run migrations."))
            if database.isEmpty { lines.append("SQLite · " + directory + "/database/database.sqlite") }
        }
        if userAllowed && dedicatedUser { lines.append(tr("System user") + " · " + (systemUser.isEmpty ? suggestedName : systemUser)) }
        if newPool { lines.append("PHP " + poolVersion + " · " + (poolName.isEmpty ? suggestedName : poolName)) }
        else if let selected { lines.append(selected.title + " · " + selected.endpoint) }
        if let user = preview.value?.poolUser { lines.append(tr("System user") + " · " + user) }
        if managesProcesses {
            let tasks = kind == .node ? ["Node.js"] : [queue ? tr("Queue worker") : nil, scheduler ? tr("Scheduler every minute") : nil].compactMap { $0 }
            lines.append(processManager.title + " · " + tasks.joined(separator: ", "))
        }
        if tls { lines.append("HTTPS · " + (certificate.isEmpty ? "Let’s Encrypt · " + email : certificate)) }
        if basic { lines.append("Basic Auth · " + basicUser) }
        if kind == .wordpress { lines.append(tr("WordPress administrator") + " · " + wpAdmin + " · " + wpEmail) }
        if !database.isEmpty { lines.append((database == "mysql" ? "MySQL / MariaDB" : "PostgreSQL") + " · " + dbName) }
        if withLogin { lines.append(tr("Database user") + " · " + account + " → " + dbName) }
        return lines.joined(separator: "\n")
    }

    func request(previewOnly: Bool) throws -> WebRequest {
        let opt = try options()
        let issue = tls && certificate.isEmpty
        var req = WebRequest(action: previewOnly ? "preview" : "create", path: site.path, target: selected, domain: host,
                             root: needsFiles ? directory : nil, tls: tls, terms: issue && terms,
                             email: issue ? email : nil, database: database.isEmpty ? nil : database,
                             dbName: database.isEmpty ? nil : dbName, linkDatabase: !database.isEmpty, options: opt)
        if withLogin { req.dbLogin = .init(name: username, password: previewOnly ? nil : password) }
        if !previewOnly {
            if basic { req.basicPassword = basicPassword }
            if kind == .wordpress { req.wpPassword = wpPassword }
            req.previewRevision = preview.value?.revision
        }
        return req
    }

    func create() throws -> RemoteChange {
        let req = try request(previewOnly: false)
        let note = tr("Publish the reviewed configuration and reload Nginx?")
        let metadata = database.isEmpty ? "" : "\n" + tr("The database link is saved under ~/.local/share/vaultmonitor/sites without a password.")
        var change = try req.change(title: tr("Create and enable this site?"), detail: summary + "\n\n" + note + metadata,
                                    success: tr("Site enabled and Nginx reloaded.") + "\n" + summary)
        if let template {
            let store = library.store
            let revision = req.previewRevision
            change.validateBeforeExecution = { [weak self] in
                let current = await store.isCurrent(template)
                guard let self, self.library.store.root == store.root, self.template?.id == template.id,
                      let revision, self.preview.value?.revision == revision else { throw Failure(tr("Unavailable")) }
                guard current else {
                    self.selectTemplate(nil)
                    self.step = 0
                    await self.library.load(path: store.root.path)
                    throw Failure(tr("The template changed or is unavailable. Select it again and review the new configuration."))
                }
            }
        }
        return change
    }

    func revalidate() {
        issue = nil
        guard let problem else { return }
        self.problem = problem.rechecked {
            switch problem.target.step {
            case 0: try validateSite()
            case 1: try validateServices()
            default: _ = try options()
            }
        }
    }

    func next() {
        issue = nil
        problem = nil
        do {
            switch step {
            case 0:
                try validateSite()
                if kind == .wordpress {
                    if dbName.isEmpty { dbName = suggestedName }
                    if username.isEmpty { username = suggestedName }
                }
                step = 1
            case 1:
                try validateServices()
                if accessStep {
                    step = 2
                } else {
                    _ = try options()
                    preview.reset()
                    step = 3
                }
            case 2:
                guard canReview else { return }
                _ = try options()
                preview.reset()
                step = 3
            default:
                guard preview.value != nil, preview.error == nil else { return }
                pending = try create()
            }
        } catch let invalid as Issue {
            step = invalid.target.step
            problem = invalid
        } catch { issue = error.localizedDescription }
    }
}
