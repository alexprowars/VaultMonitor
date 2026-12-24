import Foundation
import SwiftData

@Model
final class SavedServer {
    @Attribute(.unique) var id: UUID
    var name: String
    var host: String
    var user: String
    // Keep the original SwiftData schema. Zero means no -p override.
    var port: Int
    var keyID: UUID?
    var readOnly: Bool = false

    init(_ server: Server) {
        id = server.id
        name = server.name
        host = server.host
        user = server.user
        port = server.port ?? 0
        keyID = server.keyID
        readOnly = server.readOnly
    }

    var value: Server { Server(id: id, name: name, host: host, user: user, port: port == 0 ? nil : port, keyID: keyID, readOnly: readOnly) }

    func update(_ server: Server) {
        name = server.name
        host = server.host
        user = server.user
        port = server.port ?? 0
        keyID = server.keyID
        readOnly = server.readOnly
    }
}

/// Only metadata is persisted in SwiftData. The original key bytes live in Keychain.
@Model
final class SSHKey {
    @Attribute(.unique) var id: UUID
    var name: String
    var fingerprint: String
    var encrypted: Bool

    init(id: UUID, name: String, fingerprint: String, encrypted: Bool) {
        self.id = id
        self.name = name
        self.fingerprint = fingerprint
        self.encrypted = encrypted
    }
}
