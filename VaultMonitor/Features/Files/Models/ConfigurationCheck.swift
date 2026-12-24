import Foundation

enum ConfigurationCheck: Sendable {
    case nginx, fpm, cli, samba, mysql, mariadb, compose(ComposeProject)

    static func inferred(_ path: String) -> Self? {
        if path.hasPrefix(NginxSite.folder), NginxSite.validPath(String(path.dropFirst(NginxSite.folder.count))) { return .nginx }
        if path == "/etc/samba/smb.conf" { return .samba }
        if path.wholeMatch(of: #/\/etc\/php\/\d{1,2}\.\d{1,2}\/cli\/php\.ini/#) != nil { return .cli }
        if path.wholeMatch(of: #/\/etc\/php\/\d{1,2}\.\d{1,2}\/fpm\/(?:php\.ini|php-fpm\.conf|pool\.d\/[\w.-]+\.conf)/#) != nil { return .fpm }
        return nil
    }

    var kind: String {
        switch self {
        case .nginx: "nginx"
        case .compose: "compose"
        case .fpm: "fpm"
        case .cli: "cli"
        case .samba: "samba"
        case .mysql: "mysql"
        case .mariadb: "mariadb"
        }
    }

    var note: String {
        switch self {
        case .nginx: tr("Nginx will test this site on save. Reload Nginx separately to apply changes.")
        case .compose: tr("Compose will validate the project on save. Use Start / apply to apply changes.")
        case .fpm: tr("PHP-FPM will test the configuration on save. Reload the service separately to apply it.")
        case .cli: tr("Only CLI php.ini will change. New CLI processes will use the saved settings.")
        case .samba: tr("Only smb.conf will change. Check scheduled tasks and reload Samba separately.")
        case .mysql, .mariadb: tr("Restart the database service separately to apply the saved configuration.")
        }
    }
}
