import Foundation

enum ConfigurationCheck {
    case nginx, compose(String), fpm(String)

    var command: String {
        switch self {
        case .nginx: NginxSite.test
        case .compose(let check), .fpm(let check): check
        }
    }

    var note: String {
        switch self {
        case .nginx: tr("The active Nginx configuration will be tested. Reload Nginx separately to apply changes.")
        case .compose: tr("Compose will validate the project on save. Use Start / apply to apply changes.")
        case .fpm: tr("PHP-FPM will test the configuration on save. Reload the service separately to apply it.")
        }
    }

    func error(rolledBack: Bool) -> String {
        switch self {
        case .nginx: rolledBack ? tr("Nginx test failed. The original file was restored.") :
            tr("Nginx test and rollback failed. Check the file immediately.")
        case .compose: rolledBack ? tr("Compose validation failed. Changes were reverted.") :
            tr("Compose validation and rollback failed. Check the file immediately.")
        case .fpm: rolledBack ? tr("PHP-FPM validation failed. Changes were reverted.") :
            tr("PHP-FPM validation and rollback failed. Check the file immediately.")
        }
    }
}
