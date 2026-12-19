import Foundation
import Observation

@MainActor @Observable
final class DashboardViewModel {
    let history: DashboardHistory
    var minutes = 5

    init(history: DashboardHistory = DashboardHistory()) {
        self.history = history
    }
}
