import Foundation
import Observation

@MainActor @Observable
final class AgentViewModel {
    let release = try? AgentRelease.bundled()
    private(set) var status: AgentStatus?
    private(set) var reading = false
    private(set) var changing: AgentAction?
    private(set) var readError: String?
    private(set) var changeError: String?

    func refresh(on session: SSHSession, manual: Bool = false) async {
        guard !reading, changing == nil else { return }
        if manual { changeError = nil }
        reading = true
        defer { reading = false }
        do {
            let response = try await AgentRequest().send(session)
            try Task.checkCancellation()
            status = response
            readError = nil
        } catch {
            if !Task.isCancelled { readError = error.localizedDescription }
        }
    }

    func apply(_ request: AgentRequest, on session: SSHSession, in workspace: Workspace,
               onSuccess: @escaping @MainActor () -> Void = {}) {
        guard changing == nil, !reading, workspace.session === session, !workspace.access.locked else { return }
        changeError = nil
        changing = request.action
        Task {
            defer { changing = nil }
            do {
                status = try await workspace.changeAgent(request, on: session)
                readError = nil
                onSuccess()
            } catch {
                changeError = error.localizedDescription
            }
        }
    }
}
