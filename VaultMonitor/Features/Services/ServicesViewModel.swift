import Foundation
import Observation

@MainActor @Observable
final class ServicesViewModel {
    var section = 0
    let supervisor = SupervisorViewModel()
    let records = Feed<[ServiceRow]>()
    var query = ""
    let summary: Bool

    var visible: [ServiceRow] {
        let rows = records.value ?? []
        if summary { return Array(rows.prefix(4)) }
        return rows.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)
            || $0.status.localizedCaseInsensitiveContains(query) }
    }

    init(summary: Bool = false) { self.summary = summary }

    private(set) var busy: String?

    func load(on connection: SSHSession, revision: UUID) async {
        await records.poll(every: 15, revision: revision, freshFor: 15) {
            let text = try await connection.read(summary ? Debian.services : Debian.installedServices)
            return ServiceRow.parse(text)
        }
    }

    func run(_ action: Debian.ServiceAction, for target: ServiceRow, on connection: SSHSession, workspace: Workspace) {
        guard !workspace.changing, !workspace.access.locked, workspace.session === connection else { return }
        do {
            let command = try action.command(for: target.id)
            let change = RemoteChange(title: action.label, detail: target.name, command: command, timeout: 60)
            busy = target.id
            workspace.apply(change, on: connection, completion: { [weak self] in self?.busy = nil })
        } catch { workspace.error = error.localizedDescription }
    }
}
