import Foundation
import Observation

@MainActor @Observable
final class DocumentDraft: Identifiable {
    let document: OpenDocument
    let check: ConfigurationCheck?
    let version: String?
    private(set) var validated = false
    var text: String { didSet { validated = false } }
    var review: [ReviewLine]?
    private(set) var saving = false
    var error: String?

    init(_ document: OpenDocument, check: ConfigurationCheck? = nil, version: String? = nil) {
        self.version = version
        self.check = check ?? (document.remote ? ConfigurationCheck.inferred(document.path) : nil)
        self.document = document
        self.text = document.text
    }

    var dirty: Bool { !text.utf8.elementsEqual(document.original) }

    func reviewChanges() {
        error = nil
        review = ReviewLine.compare(document.text, text)
    }

    func validate(on connection: SSHSession) {
        guard let check, !saving else { return }
        let current = text
        error = nil
        validated = false
        saving = true
        Task {
            defer { saving = false }
            do {
                try await ConfigRequest.write(document, text: current, check: check, test: true).run(on: connection)
                validated = text == current
            } catch { self.error = error.localizedDescription }
        }
    }

    func save(on connection: SSHSession, access: AppLock, onSaved: @escaping @MainActor () -> Void) {
        guard !saving else { return }
        let session = document.remote ? connection : nil
        let path = document.path, previous = document.isNew ? nil : document.original, current = text
        error = nil
        saving = true
        Task {
            defer { saving = false }
            do {
                if let session {
                    try session.requireWrite()
                    try await access.verifyChange(tr("Save") + " · " + path)
                    guard text == current, session.connected else { throw CancellationError() }
                }
                if let check {
                    try await ConfigRequest.write(document, text: current, check: check, version: version).run(on: connection)
                } else {
                    try await FileStore.perform(session) { try $0.save(path, data: Data(current.utf8), expected: previous) }
                }
                onSaved()
            } catch { self.error = error.localizedDescription }
        }
    }
}
