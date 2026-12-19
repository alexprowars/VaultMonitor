import Foundation
import Observation

@MainActor @Observable
final class FolderTab: Identifiable {
    let id = UUID()
    var path: String
    var field: String
    var history = [String]()
    var entries: [FileEntry] = []
    var selection = Set<String>()
    var query = ""
    var hidden = false
    var order = 0
    var loading = false
    var ready = false
    var error: String?
    var request = UUID()
    init(_ path: String) { self.path = path; field = path }

    var rows: [FileEntry] {
        entries.filter {
            (hidden || !$0.name.hasPrefix(".")) && (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query))
        }.sorted {
            if $0.directory != $1.directory { return $0.directory }
            if order == 1 && $0.size != $1.size { return $0.size > $1.size }
            if order == 2 && $0.modified != $1.modified { return ($0.modified ?? .distantPast) > ($1.modified ?? .distantPast) }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    func navigate(_ next: String, back: Bool = false) {
        if back { _ = history.popLast() }
        else if ready && path != next { history.append(path) }
        field = next
        path = next
        entries = []
        selection.removeAll()
        query = ""
        ready = false
        request = UUID()
    }

    func load(_ session: SSHSession?) async {
        let target = path, token = request
        loading = true
        error = nil
        defer { if token == request { loading = false } }
        do {
            let folder = try await FileStore.perform(session) { try $0.list(target) }
            guard token == request, !Task.isCancelled else { return }
            entries = folder.entries
            path = folder.path
            field = path
            selection.formIntersection(entries.map(\.id))
            ready = true
        } catch {
            if token == request && !Task.isCancelled {
                self.error = error.localizedDescription
                ready = false
            }
        }
    }
}

@MainActor @Observable
final class FilePane {
    var tabs: [FolderTab]
    var current: FolderTab
    init(_ path: String) { let first = FolderTab(path); current = first; tabs = [first] }
    func add(_ path: String) {
        let tab = FolderTab(path)
        tabs.append(tab)
        current = tab
    }
    func close(_ tab: FolderTab) {
        guard tabs.count > 1, let index = tabs.firstIndex(where: { $0 === tab }) else { return }
        tabs.remove(at: index)
        if current === tab { current = tabs[min(index, tabs.count - 1)] }
    }
}
