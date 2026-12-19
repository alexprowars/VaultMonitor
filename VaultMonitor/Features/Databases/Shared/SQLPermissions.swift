import Foundation

enum SQLScope: CaseIterable, Identifiable {
    case database, schema, tables, sequences
    var id: Self { self }
    var title: String {
        switch self {
        case .database: tr("Database")
        case .schema: tr("Schema") + " public"
        case .tables: tr("Tables") + " · public"
        case .sequences: tr("Sequences") + " · public"
        }
    }
    func rights(_ pg: Bool) -> [String] {
        if !pg { return ["SELECT","INSERT","UPDATE","DELETE","CREATE","ALTER","INDEX","DROP","EXECUTE","SHOW VIEW","CREATE VIEW","TRIGGER","REFERENCES","LOCK TABLES"] }
        switch self {
        case .database: return ["CONNECT","CREATE","TEMPORARY"]
        case .schema: return ["USAGE","CREATE"]
        case .tables: return ["SELECT","INSERT","UPDATE","DELETE","TRUNCATE","REFERENCES","TRIGGER"]
        case .sequences: return ["USAGE","SELECT","UPDATE"]
        }
    }
}

struct SQLPermissions {
    let postgres: Bool
    let account: SQLRecord
    let database: String
    var partialRevokes = false

    func validate() throws {
        guard !account.protected else { throw Failure(tr("Protected account.")) }
        if postgres {
            try Postgres.check(account.name)
            try Postgres.check(database)
            guard !["postgres","template0","template1"].contains(database.lowercased()), account.name != "postgres" else {
                throw Failure(tr("This is a protected PostgreSQL role or database."))
            }
        } else {
            try Database.check(account.name, host: account.host)
            try Database.check(database)
        }
    }

    /// Show direct grants without SHOW GRANTS, which can include password hashes on MariaDB.
    func current(_ session: SSHSession) async throws -> (String, Bool) {
        try validate()
        if postgres {
            let sql = """
            SELECT 'DATABASE', p.privilege_type FROM pg_database d, LATERAL aclexplode(d.datacl) p
            WHERE d.datname=current_database() AND p.grantee=(SELECT oid FROM pg_roles WHERE rolname='\(account.name)')
            UNION ALL
            SELECT 'SCHEMA public', p.privilege_type FROM pg_namespace n, LATERAL aclexplode(n.nspacl) p
            WHERE n.nspname='public' AND p.grantee=(SELECT oid FROM pg_roles WHERE rolname='\(account.name)')
            UNION ALL
            SELECT CASE WHEN c.relkind='S' THEN 'SEQUENCE ' ELSE 'TABLE ' END || quote_ident(c.relname), p.privilege_type
            FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace, LATERAL aclexplode(c.relacl) p
            WHERE n.nspname='public' AND p.grantee=(SELECT oid FROM pg_roles WHERE rolname='\(account.name)') ORDER BY 1,2;
            """
            return try await (session.execute(Postgres.client(database), input: Data(sql.utf8)), false)
        }
        let sql = """
        SHOW GLOBAL VARIABLES LIKE 'partial_revokes';
        SELECT TABLE_SCHEMA, PRIVILEGE_TYPE FROM information_schema.SCHEMA_PRIVILEGES
        WHERE GRANTEE=CONCAT(QUOTE('\(account.name)'),'@',QUOTE('\(account.host)')) ORDER BY 1,2;
        """
        let data = try await session.execute(Database.client, input: Data(sql.utf8))
        let lines = data.components(separatedBy: "\n")
        let current = lines.filter { $0.replacingOccurrences(of: "\\_", with: "_").hasPrefix(database + "\t") }
        return (current.joined(separator: "\n"), lines.contains("partial_revokes\tON"))
    }

    func change(_ scope: SQLScope, choices: Set<String>, revoke: Bool) throws -> RemoteChange {
        try validate()
        guard postgres || scope == .database, !choices.isEmpty, choices.isSubset(of: scope.rights(postgres)) else {
            throw Failure(tr("Select valid privileges."))
        }
        let privileges = choices.sorted().joined(separator: ", ")
        let object, user, client: String
        if postgres {
            object = switch scope {
            case .database: "DATABASE \"\(database)\""
            case .schema: "SCHEMA public"
            case .tables: "ALL TABLES IN SCHEMA public"
            case .sequences: "ALL SEQUENCES IN SCHEMA public"
            }
            user = "\"\(account.name)\""
            client = try Postgres.client(database)
        } else {
            // Escape the MySQL database-level wildcard except when partial_revokes makes names literal.
            let name = partialRevokes ? database : database.replacingOccurrences(of: "_", with: "\\_")
            object = "\u{60}" + name + "\u{60}.*"
            user = "'\(account.name)'@'\(account.host)'"
            client = Database.client
        }
        let sql = (revoke ? "REVOKE " : "GRANT ") + privileges + " ON " + object + (revoke ? " FROM " : " TO ") + user + ";\n"
        return RemoteChange(title: revoke ? tr("Revoke privileges?") : tr("Grant privileges?"),
                            detail: database + "\n" + sql, command: client, destructive: true, input: Data(sql.utf8),
                            success: tr("Privileges updated."))
    }
}
