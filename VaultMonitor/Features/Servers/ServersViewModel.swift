import Foundation
import Observation
import SwiftData

@MainActor @Observable
final class ServersViewModel {
    var query = ""
    var welcomeQuery = ""

    func filtered(_ servers: [SavedServer]) -> [SavedServer] {
        servers.filter { $0.value.matches(query) }
    }

    func remove(_ profile: SavedServer, from context: ModelContext, preferences: UserDefaults = .standard) throws {
        let id = profile.id
        context.delete(profile)
        do { try context.save() }
        catch { context.rollback(); throw error }
        DashboardLayouts.remove(server: id, defaults: preferences)
        if preferences.string(forKey: Preferences.startupServerKey) == id.uuidString {
            preferences.removeObject(forKey: Preferences.startupServerKey)
        }
    }

    func save(_ draft: Server, port: String, imported: Bool, profiles: [SavedServer], in context: ModelContext) throws -> Server {
        let server = try draft.prepared(portText: port, imported: imported)
        if let existing = profiles.first(where: { $0.id == server.id }) {
            existing.update(server)
        } else { context.insert(SavedServer(server)) }
        do { try context.save() }
        catch { context.rollback(); throw error }
        return server
    }
}
