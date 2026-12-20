import Foundation

struct ComposeSource: Codable, Sendable {
    let name, directory: String
    let files: [String]

    init(_ project: ComposeProject) throws {
        _ = try project.prefix
        name = project.name
        directory = project.folder
        files = project.files
    }

    var project: ComposeProject { ComposeProject(name: name, files: files, directory: directory) }
}

struct ConfigRequest: Encodable, Sendable {
    let action: String
    var path, kind, id, text, previous: String?
    var project: ComposeSource?
    var createProject = false

    func read<T: Decodable & Sendable>(_ type: T.Type, on connection: SSHSession) async throws -> T {
        let response = try await connection.execute(RemoteTool.python(.config), input: JSONEncoder().encode(self))
        return try JSONDecoder().decode(type, from: Data(response.utf8))
    }

    func run(on connection: SSHSession) async throws {
        _ = try await connection.execute(RemoteTool.python(.config), timeout: 100, input: JSONEncoder().encode(self))
    }

    static func write(_ document: OpenDocument, text: String, check: ConfigurationCheck,
                      version: String? = nil, test: Bool = false) throws -> Self {
        guard document.remote, text.utf8.count <= OpenDocument.maxBytes, !text.utf8.contains(0) else {
            throw Failure(tr("The editor supports text files up to 2 MB."))
        }
        var request = Self(action: test ? "check" : version == nil ? "save" : "restore",
                           path: document.path, kind: check.kind, id: version,
                           text: text, previous: document.isNew ? nil : document.text)
        if case .compose(let project) = check {
            request.project = try ComposeSource(project)
            request.createProject = version == nil && document.isNew && document.name == "compose.yaml"
        }
        return request
    }
}
