import Foundation
import Observation

@MainActor @Observable
final class DocumentDraft: Identifiable {
    let document: OpenDocument
    let check: ConfigurationCheck?
    var text: String
    var review: [ReviewLine]?
    private(set) var saving = false
    var error: String?

    init(_ document: OpenDocument, check: ConfigurationCheck? = nil) {
        self.check = check
        self.document = document
        self.text = document.text
    }

    var dirty: Bool { !text.utf8.elementsEqual(document.original) }

    func reviewChanges() {
        error = nil
        review = ReviewLine.compare(document.text, text)
    }

    func save(on connection: SSHSession, onSaved: @escaping @MainActor () -> Void) {
        guard !saving else { return }
        let session = document.remote ? connection : nil
        let path = document.path, previous = document.original, bytes = Data(text.utf8)
        error = nil
        saving = true
        Task {
            defer { saving = false }
            do {
                let isNew = document.isNew
                try await FileStore.perform(session) { try $0.save(path, data: bytes, expected: isNew ? nil : previous) }
                if let check {
                    do { _ = try await connection.execute(check.command) }
                    catch let testError {
                        do {
                            try await FileStore.perform(session) { store in
                                if isNew {
                                    let entry = try store.stat(path)
                                    guard try store.document(path).original == bytes else { throw Failure(tr("Cannot replace this file safely.")) }
                                    try store.remove(entry)
                                } else { try store.save(path, data: previous, expected: bytes) }
                            }
                        } catch {
                            throw Failure(check.error(rolledBack: false) + " " + error.localizedDescription)
                        }
                        throw Failure(check.error(rolledBack: true) + " " + testError.localizedDescription)
                    }
                }
                onSaved()
            } catch { self.error = error.localizedDescription }
        }
    }
}
