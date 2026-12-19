import Foundation

/// Resolve only the destination the user chose. OpenSSH owns all configuration
/// parsing. No scanning ~/.ssh at startup or running Match exec as the user types.
enum SSHConfig {
    struct Destination {
        let server: Server
        let canScanHostKey: Bool
    }

    static func resolve(_ server: Server, options: [String], environment: [String: String] = [:]) async throws -> Destination {
        try server.validate()
        let output = try await Command("/usr/bin/ssh", options + ["-G", "-T", "--", server.host],
                                       environment: environment).result(timeout: 10).checked()
        var values = [String: String]()
        for line in output.split(whereSeparator: \.isNewline) {
            let pair = line.split(separator: " ", maxSplits: 1)
            if pair.count == 2 { values[String(pair[0])] = String(pair[1]) }
        }
        guard let host = values["hostname"], let user = values["user"], !user.isEmpty,
              let value = values["port"], let port = Int(value) else {
            throw Failure(tr("OpenSSH could not resolve the address, user and port for \(server.host)."))
        }
        // Keep the alias in the saved profile. Trust decisions and socket
        // clients must use the effective destination, including a nonstandard port.
        var actual = server
        actual.host = host
        actual.user = user
        actual.port = port
        try actual.validate()
        let direct = ["proxycommand", "proxyjump", "hostkeyalias"].allSatisfy {
            values[$0] == nil || values[$0] == "none"
        }
        return Destination(server: actual, canScanHostKey: direct)
    }
}
