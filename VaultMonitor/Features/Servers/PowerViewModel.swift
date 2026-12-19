import Foundation
import Observation

@MainActor @Observable
final class PowerViewModel {
    var seconds = 30
    private(set) var remaining: Int?
    private(set) var sending = false
    private(set) var issue: String?

    func start() {
        issue = nil
        remaining = seconds
    }

    func countdown(_ action: ServerUtility, on connection: SSHSession, workspace model: Workspace) async -> Bool {
        guard let remaining, remaining > 0, !sending else { return false }
        do {
            for count in (1...remaining).reversed() {
                self.remaining = count
                try await Task.sleep(for: .seconds(1))
            }
            try Task.checkCancellation()
            sending = true
            defer { sending = false }
            try await model.power(action, on: connection)
            return true
        } catch {
            if !Task.isCancelled {
                self.remaining = nil
                issue = error.localizedDescription
            }
            return false
        }
    }
}
