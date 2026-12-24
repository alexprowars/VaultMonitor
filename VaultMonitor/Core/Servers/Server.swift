import Foundation

struct Server: Identifiable, Equatable, Sendable {
    enum Input: Sendable { case host, port, name, user, key }
    typealias Issue = FormIssue<Input>

    var id = UUID()
    var name = ""
    var host = ""
    var user = ""
    // With system SSH, a missing port or empty user lets OpenSSH supply it.
    var port: Int?
    var keyID: UUID?
    var readOnly = false

    var effectivePort: Int { port ?? 22 }

    var address: String {
        let login = user.isEmpty ? "" : user + "@"
        let target = host.contains(":") ? "[\(host)]" : host
        return login + target + (effectivePort == 22 ? "" : ":\(effectivePort)")
    }

    func matches(_ query: String) -> Bool {
        query.isEmpty || name.localizedCaseInsensitiveContains(query) || address.localizedCaseInsensitiveContains(query)
    }

    /// Accept an SSH destination, never a command line or shell options.
    func prepared(portText: String, imported: Bool) throws -> Server {
        var result = self
        let whitespace = CharacterSet.whitespacesAndNewlines
        result.host = host.trimmingCharacters(in: whitespace)
        result.user = user.trimmingCharacters(in: whitespace)
        result.name = name.trimmingCharacters(in: whitespace)
        if result.host.hasPrefix("ssh ") {
            result.host = String(result.host.dropFirst(4)).trimmingCharacters(in: whitespace)
        }
        if let split = result.host.firstIndex(of: "@") {
            let login = String(result.host[..<split])
            guard !login.isEmpty, result.user.isEmpty || result.user == login else {
                throw Issue(.host, tr("Specify a single user in either the address or the User field."))
            }
            result.user = login
            result.host = String(result.host[result.host.index(after: split)...])
        }
        if result.name.isEmpty { result.name = result.host }
        let number = portText.trimmingCharacters(in: whitespace)
        if number.isEmpty {
            result.port = imported ? 22 : nil
        } else {
            guard let port = Int(number) else { throw Issue(.port, tr("Enter a port between 1 and 65535.")) }
            result.port = port
        }
        if imported {
            guard keyID != nil else { throw Issue(.key, tr("Select or import a key.")) }
        } else {
            result.keyID = nil
        }
        try result.validate()
        return result
    }

    func validate() throws {
        var ipv6 = in6_addr()
        let validIPv6 = !host.utf8.contains(0) && inet_pton(AF_INET6, host, &ipv6) == 1
        let validHost = host.wholeMatch(of: /[a-zA-Z0-9_][a-zA-Z0-9_.-]{0,252}/) != nil
        guard validIPv6 || validHost else {
            throw Issue(.host, tr("Enter an SSH alias, IP address or hostname without a protocol or port."))
        }
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              name.count <= 80 || name == host, !name.contains(where: \.isNewline) else {
            throw Issue(.name, tr("Enter a server name of up to 80 characters."))
        }
        if !user.isEmpty || keyID != nil {
            guard user.wholeMatch(of: /[a-zA-Z0-9_][a-zA-Z0-9_.-]{0,63}/) != nil else {
                throw Issue(.user, tr("Enter a Linux username."))
            }
        }
        guard (1...65535).contains(effectivePort) else { throw Issue(.port, tr("The port must be between 1 and 65535.")) }
    }
}
