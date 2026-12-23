import Foundation

enum Database {
    // Use the remote client's option files / local socket. Do not pass credentials in argv.
    static let client = """
    if command -v mysql >/dev/null 2>&1; then client=mysql; else client=mariadb; fi
    "$client" --batch --skip-column-names --raw --binary-mode --default-character-set=utf8mb4
    """
    static let databases = """
    SELECT s.SCHEMA_NAME, COUNT(t.TABLE_NAME), COALESCE(SUM(t.DATA_LENGTH + t.INDEX_LENGTH),0)
    FROM information_schema.SCHEMATA s LEFT JOIN information_schema.TABLES t ON t.TABLE_SCHEMA = s.SCHEMA_NAME
    GROUP BY s.SCHEMA_NAME ORDER BY s.SCHEMA_NAME;
    """
    static let users = """
    SELECT User, Host, COALESCE(plugin,''), CURRENT_USER()=CONCAT(User,'@',Host)
    FROM mysql.user ORDER BY User, Host;
    """
    static let reserved = ["mysql", "performance_schema", "information_schema", "sys"]

    static func parse(_ raw: String, users: Bool) -> [SQLRecord] {
        raw.split(separator: "\n").compactMap {
            let f = $0.components(separatedBy: "\t")
            if users {
                guard f.count == 4 else { return nil }
                let protected = f[3] != "0" || ["root","mysql","mariadb.sys","debian-sys-maint"].contains(f[0]) || f[0].hasPrefix("mysql.")
                return SQLRecord(name: f[0], host: f[1], detail: f[2], size: nil, protected: protected)
            }
            guard f.count == 3 else { return nil }
            return SQLRecord(name: f[0], host: "", detail: f[1], size: Double(f[2]), protected: reserved.contains(f[0].lowercased()))
        }
    }

    static func check(_ name: String, host: String? = nil) throws {
        guard name.wholeMatch(of: /[a-zA-Z0-9_][a-zA-Z0-9_.-]{0,63}/) != nil else {
            throw SQLIssue(.name, tr("Use Latin letters, digits, hyphens, periods or underscores."))
        }
        if let host {
            guard name.count <= 32 else { throw SQLIssue(.name, tr("Enter a MySQL username of up to 32 characters.")) }
            guard host.wholeMatch(of: /[A-Za-z0-9_:%.-]{1,255}/) != nil else {
                throw SQLIssue(.host, tr("Enter a valid MySQL host."))
            }
        } else if reserved.contains(name.lowercased()) || name.contains(".") {
            throw SQLIssue(.name, tr("Invalid or reserved database name."))
        }
    }

    static func listTables(_ database: String) throws -> Data {
        try check(database)
        return Data("""
        SELECT TABLE_NAME, COALESCE(ENGINE, TABLE_TYPE), COALESCE(DATA_LENGTH + INDEX_LENGTH,0)
        FROM information_schema.TABLES WHERE TABLE_SCHEMA='\(database)' ORDER BY TABLE_NAME;
        """.utf8)
    }

    static func change(name: String, host: String? = nil, password: String = "", removing row: SQLRecord? = nil) throws -> RemoteChange {
        try check(name, host: host)
        if let row {
            guard !row.protected, row.name == name, row.host == (host ?? "") else {
                throw Failure(tr("This is a protected MySQL account or database."))
            }
        }
        let drop = row != nil
        var command = client
        let title, sql, detail: String
        if let host {
            let account = "'\(name)'@'\(host)'"
            title = drop ? tr("Delete user \(name)?") : tr("Create user \(name)?")
            detail = "MySQL · \(account)"
            if drop { sql = "DROP USER \(account);" }
            else {
                guard !password.isEmpty, password.utf8.count <= 255, !password.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
                    throw SQLIssue(.password, tr("Enter a password without control characters."))
                }
                // Suppress SQL diagnostics that may echo a password on a syntax error.
                command += " 2>/dev/null || { echo VAULTMONITOR_SQL_USER >&2; exit 1; }"
                let escaped = password.replacingOccurrences(of: "'", with: "''")
                sql = "SET SESSION sql_mode='NO_BACKSLASH_ESCAPES';\nCREATE USER \(account) IDENTIFIED BY '\(escaped)';"
            }
        } else {
            title = drop ? tr("Delete database \(name)?") : tr("Create database \(name)?")
            detail = drop ? tr("All tables and data will be permanently deleted.") : "MySQL · utf8mb4"
            sql = (drop ? "DROP DATABASE " : "CREATE DATABASE ") + "\u{60}\(name)\u{60}" + (drop ? ";" : " CHARACTER SET utf8mb4;")
        }
        return RemoteChange(title: title, detail: detail, command: command, destructive: drop, input: Data((sql + "\n").utf8))
    }
}
