import Foundation

/// SwiftUI cancels .task modifiers on disappearance. Button-initiated reads
/// need an explicit owner. Writes, PTYs and transfers have separate lifetimes.
@MainActor
final class SectionRequests {
    private var tasks: [UUID: Task<Void, Never>] = [:]

    func start(_ work: @escaping @MainActor () async -> Void) {
        let id = UUID()
        tasks[id] = Task {
            defer { tasks[id] = nil }
            await work()
        }
    }

    func cancel() {
        for task in tasks.values { task.cancel() }
        tasks.removeAll()
    }
}

extension Workspace {
    func runRead(on connection: SSHSession, work: @escaping @MainActor () async throws -> Void) {
        guard !windowClosed, session === connection, !access.locked else { return }
        sectionRequests.start { [weak self] in
            do { try await work() }
            catch {
                guard !Task.isCancelled, self?.session === connection else { return }
                self?.error = error.localizedDescription
            }
        }
    }
}
