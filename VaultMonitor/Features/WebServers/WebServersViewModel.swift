import Foundation
import Observation

enum WebServerTab: String, CaseIterable {
    case nginx = "Nginx", php = "PHP-FPM", ssl = "SSL"
}

@MainActor @Observable
final class WebServersViewModel {
    var section: WebServerTab = .nginx
    let nginx = NginxViewModel()
    let php = PHPViewModel()
    let certificates = CertificatesViewModel()
}
