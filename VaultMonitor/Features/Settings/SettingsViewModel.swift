import Foundation
import Observation

@MainActor @Observable
final class SettingsViewModel {
    var section = SettingsSection.general
    var query = ""

    var results: [SettingsSection] { SettingsSection.allCases.filter { $0.matches(query) } }
    var current: SettingsSection? { results.contains(section) ? section : results.first }

    enum Exit { case escape, done }

    func requestClose(_ source: Exit, busy: Bool) -> Bool {
        if source == .escape && !query.isEmpty {
            query = ""
            return false
        }
        return !busy
    }
}
