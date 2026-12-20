import Foundation

struct SMBConnection: Decodable, Identifiable, Sendable {
    struct Protection: Decodable, Sendable {
        let degree, cipher: String

        var label: String {
            switch degree {
            case "none": return tr("Off")
            case "full": return algorithm ?? tr("On")
            case "partial": return [tr("Partial"), algorithm].compactMap { $0 }.joined(separator: " · ")
            default: return algorithm ?? "—"
            }
        }

        private var algorithm: String? { cipher.isEmpty || cipher == "-" ? nil : cipher }
    }

    let id, session, tree, pid, client, address, user, group, share, since, dialect: String
    let encryption, signing: Protection
    let files, locks: [String]
    let incomplete, canDisconnect: Bool

    var endpoint: String {
        if address == client || address.isEmpty { return client }
        return client.isEmpty ? address : client + " · " + address
    }
    var title: String {
        [user, share, "#" + (tree.isEmpty ? session : tree)].filter { !$0.isEmpty }.joined(separator: " · ")
    }
    var connectedAt: String {
        guard let date = (try? Date(since, strategy: .iso8601.time(includingFractionalSeconds: true))) ??
                (try? Date(since, strategy: .iso8601)) else { return since }
        return date.formatted(.dateTime.day().month().hour().minute().second().locale(Localization.shared.selection.locale))
    }

    func details(in info: SambaInventory) -> [(String, String)] {
        var fields = [(tr("User"), user), (tr("Group"), group), (tr("Client"), endpoint),
                      (tr("Share"), share), (tr("Connected since"), connectedAt), (tr("Protocol"), dialect),
                      (tr("SMB encryption"), encryption.label), (tr("SMB signing"), signing.label),
                      ("PID", pid), (tr("Session"), session)]
        if let source = info.shares.first(where: { $0.name.caseInsensitiveCompare(share) == .orderedSame }) {
            for key in ["valid users", "force user", "force group"] where !source[key].isEmpty {
                fields.append((key, source[key]))
            }
        }
        fields.append((tr("Open files"), files.joined(separator: "\n")))
        fields.append((tr("Byte-range locks"), locks.joined(separator: "\n")))
        if incomplete { fields.append((tr("Details"), tr("Some files or locks could not be listed for this connection."))) }
        return fields
    }

    func disconnect() throws -> RemoteChange {
        guard canDisconnect else { throw Failure(tr("This connection cannot be disconnected individually.")) }
        let message = [user + " · " + endpoint, share + " · " + connectedAt, tr("Open files") + " · \(files.count)" + (incomplete ? "+" : ""),
                       tr("Unsaved work may be lost. The client can reconnect.")].joined(separator: "\n")
        return try RemoteChange(title: tr("Disconnect the client from this share?"), detail: message,
                                command: RemoteTool.python(.sambaStatus), destructive: true,
                                input: JSONEncoder().encode(["action":"disconnect", "id":id]), timeout: 25)
    }
}
