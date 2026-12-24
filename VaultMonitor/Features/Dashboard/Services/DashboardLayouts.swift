import Foundation

/// Only a committed layout can start a summary feed. The editor works on a value copy.
struct DashboardLayouts {
    enum Scope { case server, shared }

    private let defaults: UserDefaults
    private let server: UUID?
    private var shared: DashboardConfiguration
    private var personal: DashboardConfiguration?
    private(set) var scope: Scope = .server
    private(set) var draft: DashboardConfiguration?

    var current: DashboardConfiguration { personal ?? shared }
    var preview: DashboardConfiguration { draft ?? current }
    var editing: Bool { draft != nil }
    var usesShared: Bool { personal == nil }
    var fallback: DashboardConfiguration { scope == .server ? shared : .standard }

    private static func key(_ server: UUID?) -> String {
        "dashboard.layout." + (server?.uuidString ?? "shared")
    }

    init(server: UUID?, defaults: UserDefaults) {
        self.server = server
        self.defaults = defaults
        func load(_ id: UUID?) -> DashboardConfiguration? {
            guard let data = defaults.data(forKey: Self.key(id)),
                  let config = try? JSONDecoder().decode(DashboardConfiguration.self, from: data),
                  config.valid else { return nil }
            return config
        }
        shared = load(nil) ?? .standard
        personal = server.flatMap(load)
    }

    static func remove(server: UUID, defaults: UserDefaults) {
        defaults.removeObject(forKey: key(server))
    }

    mutating func begin(_ scope: Scope) {
        self.scope = scope
        draft = scope == .shared ? shared : current
    }

    mutating func update(_ change: (inout DashboardConfiguration) -> Void) {
        guard var value = draft else { return }
        change(&value)
        draft = value
    }

    mutating func reset() { draft = fallback }
    mutating func cancel() { draft = nil }

    mutating func save() throws {
        guard let draft else { return }
        guard draft.valid, scope == .shared || server != nil else {
            throw Failure(tr("Could not save this layout. Reset the layout and try again."))
        }
        let key = Self.key(scope == .server ? server : nil)
        if draft == fallback {
            defaults.removeObject(forKey: key)
        } else {
            defaults.set(try JSONEncoder().encode(draft), forKey: key)
        }
        switch scope {
        case .server: personal = draft == shared ? nil : draft
        case .shared: shared = draft
        }
        self.draft = nil
    }
}
