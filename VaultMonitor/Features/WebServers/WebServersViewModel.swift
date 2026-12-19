import Foundation
import Observation

@MainActor @Observable
final class WebServersViewModel {
    var section = 0
    let nginx = NginxViewModel()
    let php = PHPViewModel()
}
