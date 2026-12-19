import Foundation
import Observation
import SwiftData

/// Deliberately owned by the sheet. No key material belongs to the session cache.
@MainActor @Observable
final class KeyImportViewModel {
    private(set) var file: URL?
    var name = ""
    var phrase = ""
    private(set) var error: String?
    private(set) var saving = false

    var canSave: Bool { file != nil && !name.trimmingCharacters(in: .whitespaces).isEmpty && !saving }

    func choose(_ url: URL) {
        file = url
        name = url.lastPathComponent
        error = nil
        phrase = ""
    }

    func save(keys: [SSHKey], in context: ModelContext) async -> SSHKey? {
        guard let file, !saving else { return nil }
        saving = true
        defer { saving = false; phrase = "" }
        do {
            let label = name.trimmingCharacters(in: .whitespaces)
            guard !keys.contains(where: { $0.name == label }) else { throw Failure(tr("A key with this name already exists.")) }
            let bytes = try await KeyVault.importData(from: file)
            let agent = try await ImportAgent(key: bytes, passphrase: phrase)
            agent.stop()
            if let existing = keys.first(where: { $0.fingerprint == agent.fingerprint }) {
                throw Failure(tr("This key has already been imported as “\(existing.name)”."))
            }
            let key = SSHKey(id: UUID(), name: label, fingerprint: agent.fingerprint, encrypted: agent.encrypted)
            let id = key.id
            try await KeyVault.store(bytes, id: id, name: label)
            context.insert(key)
            do { try context.save() }
            catch { context.rollback(); try? await KeyVault.remove(id); throw error }
            return key
        } catch { self.error = error.localizedDescription; return nil }
    }
}

@MainActor @Observable
final class KeyLibraryViewModel {
    private(set) var error: String?

    func delete(_ key: SSHKey, from context: ModelContext) async {
        do {
            try await KeyVault.remove(key.id)
            context.delete(key)
            try context.save()
        } catch { context.rollback(); self.error = error.localizedDescription }
    }
}
