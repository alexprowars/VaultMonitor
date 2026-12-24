import Foundation

extension DatabaseDiagnosis {
    static func mysql(_ message: String, inspect: @Sendable (String) async throws -> String) async -> Self {
        if message.contains("mariadb: not found") || message.contains("mariadb: command not found") ||
            message.contains("mysql: not found") || message.contains("mysql: command not found") {
            return Self(status: .init(tr("MySQL / MariaDB client missing"), .warning),
                        detail: tr("Install the mysql or mariadb client on the SSH server."))
        }
        let errors = message.split(whereSeparator: \.isNewline).filter { $0.hasPrefix("ERROR ") }
        let codes = errors.compactMap { $0.firstMatch(of: /^ERROR ([0-9]{4})\s/).flatMap { Int($0.1) } }
        if !Set(codes).isDisjoint(with: [1044, 1045, 1142, 1143, 1227, 1370, 1698]) {
            return Self(status: .init(tr("MySQL / MariaDB access denied"), .denied),
                        detail: tr("Check the SSH user’s database login and privileges for this operation."))
        }
        if codes.contains(1040) {
            return Self(status: .init(tr("Connection limit reached"), .warning),
                        detail: tr("The database server is running. Check active connections and max_connections."))
        }
        // Error 2002 can also mean a remote connection failed. Require an
        // explicit local socket and ENOENT or ECONNREFUSED, never EACCES.
        if errors.count == 1, let line = errors.first,
           let match = line.wholeMatch(of: /^ERROR 2002 \(HY000\): Can't connect to local (?:(?:MySQL|MariaDB) )?server through socket '((?:\/var)?\/run\/mysqld\/mysqld\.sock|\/var\/lib\/mysql\/mysql\.sock)' \((?:2|111)(?: "[^"]*")?\)/) {
            return await DatabaseService.diagnose(.mysql, endpoint: String(match.1), inspect: inspect)
        }
        if codes.contains(where: { (1000..<2000).contains($0) }) {
            return Self(status: .init(tr("MySQL / MariaDB rejected the request"), .warning),
                        detail: tr("The server responded. Check the database name and permissions in Details."))
        }
        return Self(status: .init(tr("MySQL / MariaDB is unavailable"), .warning),
                    detail: tr("Check the host, port and socket in the SSH user’s MySQL client settings."))
    }
}
