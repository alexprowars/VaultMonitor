import Foundation
import Observation

@MainActor @Observable
final class ComposeCreatorModel {
    var name = ""
    var directory = ""
    var source = 0
    var imported = ""
    var filename = ""
    var error: String?
    var editor: DocumentDraft?

    var destination: String { directory.isEmpty ? "/srv/" + name : directory }
    static let web = """
    services:
      web:
        image: nginx:stable-alpine
        ports:
          - "127.0.0.1:8080:80"
        restart: unless-stopped

    """
    static let cache = """
    services:
      cache:
        image: redis:alpine
        volumes:
          - cache-data:/data
        restart: unless-stopped
    volumes:
      cache-data:

    """

    func load(_ file: URL) {
        do {
            guard let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                  size <= OpenDocument.maxBytes else { throw Failure(tr("The editor supports text files up to 2 MB.")) }
            let text = try String(contentsOf: file, encoding: .utf8)
            guard !text.isEmpty, !text.utf8.contains(0) else { throw Failure(tr("Choose a nonempty UTF-8 Compose file.")) }
            imported = text
            filename = file.lastPathComponent
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    func makeDraft(existing: [ComposeProject]) throws -> DocumentDraft {
        let path = FilePath.join(destination, "compose.yaml")
        let project = ComposeProject(name: name, files: [path])
        _ = try project.prefix
        guard destination.hasPrefix("/"), destination != "/", !destination.contains("//"),
              !destination.contains(","), !destination.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else {
            throw Failure(tr("Invalid path."))
        }
        guard !existing.contains(where: { $0.name == name || $0.files.contains(path) }) else {
            throw Failure(tr("This project name or file is already in use."))
        }
        let text = [Self.web, Self.cache, imported][source]
        guard !text.isEmpty else { throw Failure(tr("Choose a nonempty UTF-8 Compose file.")) }
        let doc = OpenDocument(path: path, original: Data(), remote: true, isNew: true)
        let draft = DocumentDraft(doc, check: .compose(project))
        draft.text = text
        return draft
    }
}
