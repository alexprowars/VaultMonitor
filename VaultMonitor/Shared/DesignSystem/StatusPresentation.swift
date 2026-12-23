import SwiftUI

/// A localized label and a visual meaning. A view never infers state from the translated text.
struct StatusPresentation: Equatable, Sendable {
    enum Kind: Sendable {
        case active, healthy, inactive, paused, pending, warning, failure, unknown, neutral, informational, denied

        var color: Color {
            switch self {
            case .active, .healthy: Palette.green
            case .inactive, .unknown, .neutral: Palette.muted
            case .paused, .pending, .warning: Palette.amber
            case .failure, .denied: Palette.red
            case .informational: Palette.blue
            }
        }

        var symbol: String {
            switch self {
            case .active, .neutral: "circle.fill"
            case .healthy: "checkmark.circle.fill"
            case .inactive: "minus.circle"
            case .paused: "pause.circle.fill"
            case .pending: "clock"
            case .warning: "exclamationmark.circle.fill"
            case .failure: "exclamationmark.triangle.fill"
            case .unknown: "questionmark.circle"
            case .informational: "info.circle"
            case .denied: "nosign"
            }
        }
    }

    let text: String
    let kind: Kind

    init(_ text: String, _ kind: Kind) {
        self.text = text
        self.kind = kind
    }

    static var serviceFailure: Self { .init(tr("Service failed"), .failure) }

    static func enabled(_ enabled: Bool) -> Self {
        enabled ? .init(tr("Enabled"), .active) : .init(tr("Disabled"), .inactive)
    }

    static func running(_ running: Bool) -> Self {
        running ? .init(tr("Running"), .active) : .init(tr("Stopped"), .inactive)
    }

    static func systemd(_ state: String, active: String, inactive: String, failure: String = tr("Failed")) -> Self {
        switch state {
        case "active": .init(active, .active)
        case "inactive": .init(inactive, .inactive)
        case "failed": .init(failure, .failure)
        case "activating": .init(tr("Starting"), .pending)
        case "deactivating": .init(tr("Stopping"), .pending)
        case "reloading": .init(tr("Reloading"), .pending)
        case "refreshing": .init(tr("Refreshing"), .pending)
        case "maintenance": .init(tr("Maintenance"), .pending)
        default: .init(state.capitalized, .unknown)
        }
    }
}
