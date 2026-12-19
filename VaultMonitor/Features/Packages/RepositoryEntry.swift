import Foundation

struct RepositoryEntry: Decodable, Identifiable, Sendable {
    let path, revision, text: String
    let line: Int
    let enabled: Bool
    var locked: Bool? = nil
    var id: String { path + "#" + String(line) }
    var name: String { (path as NSString).lastPathComponent }
    var summary: String {
        if path.hasSuffix(".list") { return text }
        return text.components(separatedBy: "\n").filter {
            ["uris:","suites:","components:"].contains(String($0.prefix(while: { !$0.isWhitespace })).lowercased())
        }.joined(separator:"   ")
    }

    static func fetch(_ connection: SSHSession) async throws -> [Self] {
        let out = try await connection.execute(RemoteTool.python(.repository),input:Data(#"{"action":"repositories"}"#.utf8))
        return try JSONDecoder().decode([Self].self, from:Data(out.utf8))
    }
    func change(_ operation: String, body: String = "") throws -> RemoteChange {
        struct Request: Encodable {
            let action,path,revision,text: String
            let line: Int
        }
        let title: String
        switch operation {
        case "create":
            guard path.wholeMatch(of: /[a-zA-Z0-9_][a-zA-Z0-9_.-]*\.(list|sources)/) != nil else {
                throw Failure(tr("Use a new file name ending in .list or .sources."))
            }
            title = tr("Add repository")
        case "edit": title = tr("Edit repository")
        case "toggle": title = enabled ? tr("Disable repository") : tr("Enable repository")
        case "delete": title = tr("Remove repository")
        default: throw Failure(tr("Invalid path."))
        }
        let input = try JSONEncoder().encode(Request(action:operation,path:path,revision:revision,text:body,line:line))
        return try RemoteChange(title:title + "?", detail:path + "\n" + String((body.isEmpty ? summary : body).prefix(400)) +
            "\n\n" + tr("Only use trusted repositories. Review the signing key and URL before enabling."),
            command:RemoteTool.python(.repository),destructive:operation == "delete" || (operation == "toggle" && enabled),
            input:input,success:tr("Repository saved. Refresh the APT index to load changes."),showOutput:true)
    }
}
