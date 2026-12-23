import Foundation
import Observation

@MainActor @Observable
final class ProcessesViewModel {
    let records = Feed<[ProcessRow]>()
    var query = ""
    var sort = [KeyPathComparator(\ProcessRow.cpu, order: .reverse)]
    var selection: Int?
    var paused = false
    var tree = false {
        didSet {
            guard tree != oldValue else { return }
            records.reset()
            selection = nil
        }
    }
    var collapsed = Set<Int>()

    func sortBy(_ column: KeyPathComparator<ProcessRow>) {
        var next = column
        if let current = sort.first, current.keyPath == column.keyPath {
            next.order = current.order == .forward ? .reverse : .forward
        }
        sort = [next]
    }

    var filtered: [ProcessRow] {
        let rows = records.value ?? []
        if tree { return ProcessRow.tree(rows.sorted(using: sort), collapsed: collapsed, query: query) }
        return rows.filter {
            query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) ||
            $0.user.localizedCaseInsensitiveContains(query) || String($0.id).contains(query)
        }.sorted(using: sort)
    }

    func load(on connection: SSHSession, revision: UUID) async {
        if paused && records.hasValue(for: revision) { return }
        let grouped = tree
        await records.poll(every: paused ? nil : 5, revision: revision, freshFor: 5) {
            let text = try await connection.read(grouped ? Debian.processTree : Debian.processes, cacheFor: 1)
            return grouped ? ProcessRow.parseTree(text) : ProcessRow.parse(text)
        }
    }

    func canTerminate(_ row: ProcessRow) -> Bool {
        row.id > 1 && records.error == nil && records.value?.contains {
            $0.id == row.id && $0.name == row.name && $0.user == row.user
        } == true
    }

    func termination(of row: ProcessRow) throws -> RemoteChange {
        RemoteChange(title: tr("Terminate \(row.name)?"), detail: "PID \(row.id) · SIGTERM",
                     command: try Debian.terminate(row.id), destructive: true,
                     processCheck: (try Debian.verifyProcess(row.id), row), timeout: 20)
            .requiring { [weak self] in self?.canTerminate(row) == true }
    }
}
