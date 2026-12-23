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
        if summary { return rows }
        return rows.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)
            || $0.status.localizedCaseInsensitiveContains(query)
            || $0.activeState.localizedCaseInsensitiveContains(query)
            || ($0.failed && tr("Failed").localizedCaseInsensitiveContains(query)) }
    }

    init(summary: Bool = false) { self.summary = summary }

    private(set) var busy: String?

    func load(on connection: SSHSession, revision: UUID) async {
        await records.poll(every: 15, revision: revision, freshFor: 15) {
            let text = try await connection.read(summary ? Debian.services : Debian.installedServices)
            return ServiceRow.parse(text)
        }
    }

    // The inspector polls more often than the list. Update the existing row
    // without reordering it or bringing a removed unit back.
    func updateFromInspector(_ unit: ServiceRow) {
        guard records.error == nil, let index = records.value?.firstIndex(where: { $0.id == unit.id }),
              let previous = records.value?[index] else { return }
        var current = unit
        if current.boot.isEmpty { current.boot = previous.boot }
        if current != previous { records.value?[index] = current }
    }

    func canRun(_ action: Debian.ServiceAction, for target: ServiceRow) -> Bool {
        records.error == nil && records.value?.first { $0.id == target.id }?.supports(action) == true
    }

    func bootChange(for target: ServiceRow) throws -> RemoteChange {
        try target.toggleBoot().requiring { [weak self] in
            guard let self, records.error == nil else { return false }
            return records.value?.first { $0.id == target.id }?.boot == target.boot
        }
    }

    func run(_ action: Debian.ServiceAction, for target: ServiceRow, on connection: SSHSession, workspace: Workspace) {
        guard !workspace.changing, !workspace.access.locked, workspace.session === connection,
              canRun(action, for: target) else { return }
        do {
            let command = try action.command(for: target.id)
            let change = RemoteChange(title: action.label, detail: target.name, command: command, timeout: 60)
            busy = target.id
            workspace.apply(change, on: connection, completion: { [weak self] in self?.busy = nil })
        } catch { workspace.error = error.localizedDescription }
    }
}
