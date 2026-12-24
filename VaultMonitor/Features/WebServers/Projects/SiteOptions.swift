import Foundation

enum SiteKind: String, CaseIterable, Encodable, Sendable {
    case staticSite = "static", php, laravel, wordpress, symfony, node, docker, proxy, redirect, customTemplate

    var title: String {
        switch self {
        case .staticSite: tr("Static site")
        case .php: "PHP"
        case .laravel: "Laravel"
        case .wordpress: "WordPress"
        case .symfony: "Symfony"
        case .node: "Node.js"
        case .docker: "Docker"
        case .proxy: "Reverse Proxy"
        case .redirect: tr("Redirect")
        case .customTemplate: tr("Custom Template")
        }
    }

    var description: String {
        switch self {
        case .staticSite: tr("Serve HTML, CSS and JavaScript. PHP files are blocked.")
        case .php: tr("Create a PHP-FPM pool for this site or select a running pool.")
        case .laravel: tr("Use an existing project with artisan and public/index.php. Configure writable storage, a queue worker and a scheduler.")
        case .wordpress: tr("WP-CLI installs WordPress in an empty directory with a new MySQL database and login.")
        case .symfony: tr("Use an existing Symfony project. Nginx serves public/index.php through PHP-FPM.")
        case .node: tr("Run an existing Node.js application with systemd or Supervisor. The app must use HOST and PORT.")
        case .docker: tr("Forward requests to a running container’s published TCP port on this server.")
        case .proxy: tr("Forward requests to an HTTP or HTTPS address.")
        case .redirect: tr("Send a permanent redirect to another domain, preserving the request path and query.")
        case .customTemplate: tr("Choose a local Nginx template. Only its explicit variables will be replaced.")
        }
    }

    var usesPHP: Bool { [.php, .wordpress, .laravel, .symfony].contains(self) }
    var framework: Bool { self == .laravel || self == .symfony }
    var needsFiles: Bool { ![.docker, .proxy, .redirect].contains(self) }
}

enum SiteProcessManager: String, Encodable, Sendable {
    case systemd, supervisor

    var title: String { self == .systemd ? "systemd" : "Supervisor" }
}

struct SiteCatalog: Decodable, Sendable {
    struct Port: Decodable, Sendable {
        let name: String
        let port: Int
    }
    let targets: [PHPDestination]
    let versions, certificates: [String]
    let ports: [Port]
    let http2, http3, wordpress, node: Bool
    var composer, supervisor, supervisorRunning: Bool?
}

struct CertificateCoverage: Decodable, Sendable {
    let names, uncovered: [String]
}

struct SitePreview: Decodable, Sendable {
    struct File: Decodable, Sendable {
        let path, text: String
    }
    let files: [File]
    let revision: String
    var poolUser: String?
    var laravelVersion: Int?
}

struct SiteOptions: Encodable, Sendable {
    let kind: SiteKind
    let aliases: [String]
    let canonical: String
    let certificate: String?
    let forceHTTPS, http2, http3: Bool
    let uploadMB, timeout: Int
    let allow: [String]
    let basicUser, systemUser: String?
    var poolVersion, poolName: String?
    var queue, scheduler, installLaravel: Bool?
    var processManager: SiteProcessManager?
    var entry, container, destination: String?
    var port: Int?
    var wpAdmin, wpEmail: String?
    var template: NginxTemplate.Selection?
}
