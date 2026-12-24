import Foundation

enum ServerUtility: String, Identifiable, CaseIterable {
    case hardware, reboot, poweroff
    var id: String { rawValue }
    var title: String {
        switch self {
        case .hardware: tr("Hardware")
        case .reboot: tr("Reboot server")
        case .poweroff: tr("Shut down server")
        }
    }
    var icon: String {
        switch self {
        case .hardware: "cpu"
        case .reboot: "arrow.triangle.2.circlepath"
        case .poweroff: "power"
        }
    }
    var powerCommand: String? {
        switch self {
        case .hardware: nil
        case .reboot, .poweroff: "systemctl --no-ask-password --no-block " + rawValue
        }
    }
}
