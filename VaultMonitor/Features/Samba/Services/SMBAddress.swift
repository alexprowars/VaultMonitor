import Foundation
import Darwin

enum SMBAddress {
    static func hostKey(_ server: Server) -> String { "smbHost." + server.id.uuidString }

    static func url(host: String, share: String) -> URL? {
        var ipv6 = in6_addr()
        let literal = !host.utf8.contains(0) && inet_pton(AF_INET6, host, &ipv6) == 1
        guard literal || host.wholeMatch(of: /[a-zA-Z0-9_][a-zA-Z0-9_.-]{0,252}/) != nil,
              !share.isEmpty, !share.contains("/"), share != ".", share != "..",
              share.rangeOfCharacter(from: .controlCharacters) == nil,
              let name = share.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~$"))) else { return nil }
        return URL(string: "smb://" + (literal ? "[\(host)]" : host) + "/" + name, encodingInvalidCharacters: false)
    }

    static func matches(_ remote: URL, _ target: URL) -> Bool {
        guard remote.scheme == "smb", target.scheme == "smb", remote.host?.lowercased() == target.host?.lowercased(),
              (remote.port ?? 445) == (target.port ?? 445) else { return false }
        let parts = remote.pathComponents.filter { $0 != "/" }
        return parts.count == 1 && parts[0].lowercased() == target.lastPathComponent.lowercased()
    }
}
