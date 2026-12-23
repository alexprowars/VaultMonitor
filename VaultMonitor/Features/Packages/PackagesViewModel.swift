import Foundation
import Observation

@MainActor @Observable
final class PackagesViewModel {
    let records = Feed<[PackageRow]>()
    var query = "" { didSet { if query != oldValue { checked.removeAll() } } }
    var updates = false { didSet { if updates != oldValue { checked.removeAll() } } }
    var checked = Set<PackageRow.ID>()
    var selection: String?
    var packageName = ""

    var updateCount: Int { records.value?.count(where: { $0.update != nil }) ?? 0 }

    var upgradeBatch: Debian.PackageAction? {
        guard updates, !records.loading, records.error == nil, updateCount > 0 else { return nil }
        if checked.isEmpty && query.isEmpty { return .upgradeAll }
        let names = filtered.filter { checked.isEmpty || checked.contains($0.id) }.map(\.name)
        return names.isEmpty ? nil : .upgradeSelected(names)
    }

    var upgradeLabel: String {
        if !checked.isEmpty { return tr("Upgrade Selected") + " · " + String(checked.count) }
        if !query.isEmpty { return tr("Upgrade Matches") + " · " + String(filtered.count) }
        return tr("Upgrade All")
    }

    var filtered: [PackageRow] {
        (records.value ?? []).filter {
            (!updates || $0.update != nil) && (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query))
        }
    }

    func load(on connection: SSHSession, revision: UUID) async {
        await records.poll(revision: revision, freshFor: 45) { try await PackageRow.load(from: connection) }
        if !Task.isCancelled {
            checked.formIntersection(filtered.lazy.filter { $0.update != nil }.map(\.id))
        }
    }

    func isAvailable(_ action: Debian.PackageAction) -> Bool {
        switch action {
        case .refresh, .install, .installComponents: return true
        case .remove(let name): return records.error == nil && records.value?.contains { $0.name == name } == true
        case .upgradeAll: return !records.loading && records.error == nil && updateCount > 0
        case .upgradeSelected(let names):
            guard !records.loading, records.error == nil, !names.isEmpty else { return false }
            let available = Set((records.value ?? []).compactMap { $0.update == nil ? nil : $0.name })
            return available.isSuperset(of: names)
        }
    }

    func job(_ action: Debian.PackageAction) throws -> PackageJob {
        try PackageJob(title: action.title, command: action.command())
    }
}
