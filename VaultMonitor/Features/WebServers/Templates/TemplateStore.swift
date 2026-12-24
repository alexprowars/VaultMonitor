import Foundation
import Observation

/// Each library entry owns just two regular files. Stage edits next to the
/// destination so a partial write never replaces a working template.
actor TemplateStore {
    static let preferenceKey = "nginxTemplateDirectory"
    static let defaultDirectory = URL.applicationSupportDirectory.appending(path: "VaultMonitor/Templates/Nginx")
    static func directory(_ path: String) -> URL {
        path.isEmpty ? defaultDirectory : URL(fileURLWithPath: path, isDirectory: true)
    }

    struct Item: Identifiable, Sendable {
        let template: NginxTemplate
        let date: Date
        var title: String
        var id: UUID { template.id }
    }

    struct Catalog: Sendable {
        var items: [Item] = []
        var invalid: [String] = []
    }

    let root: URL
    private let files = FileManager.default
    private let metadata = "template.json", body = "nginx.conf.tpl"

    init(path: String = "") {
        root = Self.directory(path)
    }

    private func folder(_ id: UUID) -> URL {
        root.appending(path: id.uuidString, directoryHint: .isDirectory)
    }

    private func data(_ url: URL) throws -> Data {
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true,
              let size = info.fileSize, size <= NginxTemplate.maxBytes else { throw Failure(tr("Invalid template file.")) }
        return try Data(contentsOf: url)
    }

    func read(_ url: URL) throws -> NginxTemplate {
        let info = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard info.isDirectory == true, info.isSymbolicLink != true,
              let source = String(data: try data(url.appending(path: body)), encoding: .utf8) else {
            throw Failure(tr("Invalid template file."))
        }
        let definition = try JSONDecoder().decode(NginxTemplate.Metadata.self, from: data(url.appending(path: metadata)))
        let template = NginxTemplate(metadata: definition, source: source)
        try template.validate()
        return template
    }

    func list() throws -> Catalog {
        var catalog = Catalog()
        if root == Self.defaultDirectory && !files.fileExists(atPath: root.path) { return catalog }
        var ids = Set<UUID>()
        var names: [String: Int] = [:]
        for dir in try files.contentsOfDirectory(at: root, includingPropertiesForKeys: [], options: .skipsHiddenFiles) {
            guard let id = UUID(uuidString: dir.lastPathComponent) else { continue }
            do {
                let template = try read(dir)
                guard template.id == id, ids.insert(id).inserted else { throw Failure(tr("Invalid template file.")) }
                let dates = try [metadata, body].compactMap { try dir.appending(path: $0).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
                catalog.items.append(Item(template: template, date: dates.max() ?? .distantPast, title: template.name))
                names[template.name, default: 0] += 1
            } catch {
                catalog.invalid.append(dir.lastPathComponent + " · " + error.localizedDescription)
            }
        }
        for index in catalog.items.indices where names[catalog.items[index].title, default: 0] > 1 {
            let suffix = catalog.items[index].id.uuidString.prefix(8)
            catalog.items[index].title += " · " + suffix
        }
        catalog.items.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        return catalog
    }

    func isCurrent(_ template: NginxTemplate) -> Bool {
        guard let current = try? read(folder(template.id)) else { return false }
        return current.metadata == template.metadata && current.source.utf8.elementsEqual(template.source.utf8)
    }

    private func verify(_ previous: NginxTemplate, at url: URL) throws {
        let entries = try files.contentsOfDirectory(atPath: url.path)
        guard Set(entries).isSubset(of: [metadata, body, ".DS_Store"]),
              isCurrent(previous) else {
            throw Failure(tr("The template folder has changed. Refresh the library before editing it."))
        }
    }

    func save(_ template: NginxTemplate, replacing previous: NginxTemplate? = nil) throws {
        try template.validate()
        if root == Self.defaultDirectory {
            try files.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        let destination = folder(template.id)
        let staging = root.appending(path: ".nginx-template-" + UUID().uuidString)
        try files.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: staging) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let definition = try encoder.encode(template.metadata)
        guard definition.count <= NginxTemplate.maxBytes else { throw Failure(tr("Configuration too large.")) }
        try definition.write(to: staging.appending(path: metadata))
        try Data(template.source.utf8).write(to: staging.appending(path: body))
        if let previous {
            guard template.id == previous.id else { throw Failure(tr("Invalid template file.")) }
            try verify(previous, at: destination)
            _ = try files.replaceItemAt(destination, withItemAt: staging)
        } else {
            try files.moveItem(at: staging, to: destination)
        }
    }

    func delete(_ template: NginxTemplate) throws {
        let target = folder(template.id)
        try verify(template, at: target)
        try files.removeItem(at: target)
    }
}

@MainActor @Observable
final class TemplateLibrary {
    private(set) var store = TemplateStore()
    private(set) var items: [TemplateStore.Item] = []
    private(set) var loading = false
    var error: String?

    func load(path: String) async {
        let next = TemplateStore(path: path)
        if store.root != next.root { items = [] }
        store = next
        loading = true
        error = nil
        defer { if store === next { loading = false } }
        do {
            let result = try await next.list()
            guard store === next else { return }
            items = result.items
            if let first = result.invalid.first { error = tr("Skipped invalid templates.") + " " + first }
        } catch {
            if store === next { items = []; self.error = error.localizedDescription }
        }
    }
}
