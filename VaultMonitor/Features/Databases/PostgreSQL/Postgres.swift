import Foundation

enum Postgres {
    static func check(_ name: String) throws {
        guard name.wholeMatch(of: /[a-zA-Z_][a-zA-Z0-9_-]{0,62}/) != nil,
              !name.lowercased().hasPrefix("pg_") else { throw Failure(tr("Invalid PostgreSQL identifier.")) }
    }

    static func client(_ name: String = "postgres") throws -> String {
        try check(name)
        return "psql -X -w -v ON_ERROR_STOP=1 -At -F '\t' -d \(name)"
    }

    static let databases = """
    SELECT datname, pg_get_userbyid(datdba),
           CASE WHEN has_database_privilege(datname,'CONNECT') THEN pg_database_size(oid) ELSE 0 END,
           CASE WHEN datistemplate OR datname IN ('postgres',current_database()) THEN 1 ELSE 0 END
    FROM pg_database WHERE datallowconn ORDER BY datname;
    """
    static let roles = """
    SELECT rolname, CASE WHEN rolcanlogin THEN 'LOGIN' ELSE 'NOLOGIN' END, 0,
           CASE WHEN rolsuper OR rolname IN (current_user,session_user,'postgres') THEN 1 ELSE 0 END
    FROM pg_roles WHERE rolname !~ '^pg_' ORDER BY rolname;
    """
    static let tables = """
    SELECT format('%I.%I',schemaname,relname), n_live_tup, pg_total_relation_size(relid),1
    FROM pg_stat_user_tables ORDER BY 1;
    """

    static func parse(_ raw: String, roles: Bool) -> [SQLRecord] {
        raw.split(separator: "\n").compactMap {
            let f = $0.components(separatedBy: "\t")
            guard f.count == 4 else { return nil }
            return SQLRecord(name: f[0], host: "", detail: f[1], size: roles ? nil : Double(f[2]),
                             protected: f[3] != "0" || ["postgres","template0","template1"].contains(f[0]))
        }
    }

    static func change(_ name: String, user: Bool, password: String = "", removing row: SQLRecord? = nil) throws -> RemoteChange {
        try SQLIssue.check(.name) { try check(name) }
        guard !["postgres","template0","template1"].contains(name.lowercased()), row == nil || (row?.protected == false && row?.name == name)
        else { throw SQLIssue(.name, tr("This is a protected PostgreSQL role or database.")) }
        let drop = row != nil
        var command = try client()
        let title: String, sql: String
        if user {
            title = drop ? tr("Delete role \(name)?") : tr("Create role \(name)?")
            if drop { sql = "DROP ROLE \"\(name)\";" }
            else {
                guard !password.isEmpty, password.utf8.count <= 255,
                      !password.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
                    throw SQLIssue(.password, tr("Enter a password without control characters."))
                }
                let escaped = password.replacingOccurrences(of: "'", with: "''")
                sql = "SET standard_conforming_strings=on;\nCREATE ROLE \"\(name)\" LOGIN PASSWORD '\(escaped)';"
                command += " 2>/dev/null || { echo VAULTMONITOR_PG_ROLE >&2; exit 1; }"
            }
        } else {
            title = drop ? tr("Delete database \(name)?") : tr("Create database \(name)?")
            sql = (drop ? "DROP" : "CREATE") + " DATABASE \"\(name)\";"
        }
        let detail = drop && !user ? tr("All tables and data will be permanently deleted.") : "PostgreSQL"
        return RemoteChange(title: title, detail: detail, command: command, destructive: drop, input: Data((sql + "\n").utf8))
    }
}
