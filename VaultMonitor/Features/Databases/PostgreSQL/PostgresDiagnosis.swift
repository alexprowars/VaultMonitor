import Foundation

extension DatabaseDiagnosis {
    struct Cluster: Equatable, Sendable {
        let version, name: String
        let port: Int
        fileprivate(set) var systemd = true

        fileprivate init?(version: String, name: String, port: Int) {
            guard version.wholeMatch(of: /[0-9]{1,3}(\.[0-9]{1,2})?/) != nil,
                  name.wholeMatch(of: /[A-Za-z0-9_][A-Za-z0-9_.]{0,62}/) != nil,
                  (1...65535).contains(port) else { return nil }
            self.version = version
            self.name = name
            self.port = port
        }

        var unit: String { "postgresql@\(version)-\(name).service" }
        var label: String { tr("Cluster \(version)/\(name) · Port \(String(port))") }

        func start() throws -> RemoteChange {
            let action = systemd ? try Debian.ServiceAction.start.command(for: unit) : "pg_ctlcluster \(version) \(name) start"
            // A cluster may be moved, disabled or replaced while the user is confirming.
            let command = #"""
            export LC_ALL=C
            clusters=$(pg_lsclusters --no-header --start-conf) || exit 1
            printf '%s\n' "$clusters" | awk '$3 == \#(port) { n++; if ($1 == "\#(version)" && $2 == "\#(name)" && $4 ~ /^down,(auto|manual)$/) ok=1 }
                END { exit !(n == 1 && ok) }' || { echo VM_POSTGRES_CHANGED >&2; exit 1; }
            \#(action)
            """#
            return RemoteChange(title: tr("Start PostgreSQL?"), detail: label + (systemd ? "\n" + unit : ""),
                                command: command, timeout: 90)
        }
    }

    private static let clusters = "LC_ALL=C pg_lsclusters --no-header --start-conf"

    private static func service(_ unit: String) -> String {
        """
        if [ ! -d /run/systemd/system ] && command -v pg_ctlcluster >/dev/null 2>&1; then
            echo VM_PG_CTLCLUSTER
        else
            LC_ALL=C systemctl show --no-pager -p Id -p LoadState -p ActiveState -p SubState -p CanStart -- \(unit)
        fi
        """
    }

    static func postgres(_ message: String, inspect: @Sendable (String) async throws -> String) async -> Self {
        let unavailable = Self(status: .init(tr("PostgreSQL is unavailable"), .warning),
                               detail: tr("Check the host, port and socket used by psql for the SSH user."))
        if message.contains("psql: command not found") || message.contains("psql: not found") ||
            message.contains("postgresql-client-<version>") {
            return Self(status: .init(tr("PostgreSQL client missing"), .warning),
                        detail: tr("Install postgresql-client on the SSH server."))
        }
        let starting = message.contains("database system is starting up")
        if starting || message.contains("database system is shutting down") {
            return Self(status: .init(starting ? tr("PostgreSQL is starting") : tr("PostgreSQL is stopping"), .pending),
                        detail: tr("The status will update automatically."))
        }
        if message.contains("authentication failed") || message.contains("no password supplied") ||
            message.contains("pg_hba.conf") || message.contains("permission denied") ||
            (message.contains("role \"") && message.contains("does not exist")) {
            return Self(status: .init(tr("PostgreSQL access denied"), .denied),
                        detail: tr("Check the database role, permissions and non-interactive psql login for the SSH user."))
        }
        if message.contains("FATAL:") || message.contains("ERROR:") {
            return Self(status: .init(tr("PostgreSQL rejected the request"), .warning),
                        detail: tr("The server responded. Check the database name and permissions in Details."))
        }
        guard let port = localPort(message), !Task.isCancelled,
              let output = try? await inspect(clusters) else { return unavailable }
        let lines = output.split(whereSeparator: \.isNewline).map { $0.split(whereSeparator: \.isWhitespace) }
        if lines.isEmpty {
            return Self(status: .init(tr("No local PostgreSQL clusters found"), .warning),
                        detail: tr("Check the server installation or configure psql for an external database."))
        }
        guard lines.allSatisfy({ $0.count >= 4 && Int($0[2]) != nil }) else { return unavailable }
        let matches = lines.filter { Int($0[2]) == port }
        if matches.isEmpty {
            let ports = Set(lines.map { String($0[2]) }).sorted().joined(separator: ", ")
            return Self(status: .init(tr("PostgreSQL port mismatch"), .warning),
                        detail: tr("psql tried port \(String(port)). Local clusters use \(ports). Check PGPORT for the SSH user."))
        }
        guard matches.count == 1, let fields = matches.first else {
            return Self(status: .init(tr("Multiple PostgreSQL clusters"), .warning),
                        detail: tr("Several clusters use port \(String(port)). Check the socket directory for the intended cluster."))
        }
        let state = String(fields[3])
        guard var cluster = Cluster(version: String(fields[0]), name: String(fields[1]), port: port) else { return unavailable }
        let running = Self(status: .init(tr("PostgreSQL is running"), .warning),
                           detail: cluster.label + "\n" + tr("Check the socket directory and the connection settings of the SSH user."))
        if state.split(separator: ",").first == "online" { return running }
        let blocked = Self(status: .init(tr("PostgreSQL cannot be started here"), .warning),
                           detail: cluster.label + "\n" + tr("Check the cluster startup policy and service status on the server."))
        guard ["down,manual", "down,auto"].contains(state), !Task.isCancelled,
              let info = try? await inspect(service(cluster.unit)) else { return blocked }
        if info.trimmingCharacters(in: .whitespacesAndNewlines) == "VM_PG_CTLCLUSTER" {
            cluster.systemd = false
            return Self(status: .init(tr("PostgreSQL is stopped"), .inactive), detail: cluster.label, target: .postgres(cluster))
        }
        guard info.split(separator: "\n").contains("LoadState=loaded"),
              let row = ServiceRow.parse(info).first, row.id == cluster.unit else { return blocked }
        if row.running { return running }
        if ["activating", "deactivating", "reloading"].contains(row.activeState) {
            return Self(status: row.displayStatus, detail: cluster.label)
        }
        guard row.supports(.start) else { return blocked }
        return Self(status: row.failed ? .init(tr("PostgreSQL service failed"), .failure) : .init(tr("PostgreSQL is stopped"), .inactive),
                    detail: cluster.label, target: .postgres(cluster))
    }

    // Never start a local cluster on behalf of a remote host, a forwarded TCP
    // port, a custom socket or a list of multiple connection targets.
    private static func localPort(_ message: String) -> Int? {
        let lines = message.split(separator: "\n").filter { $0.contains("connection to server") }
        guard lines.count == 1, let line = lines.first,
              let match = line.wholeMatch(of: /psql: error: connection to server on socket "(?:\/var)?\/run\/postgresql\/\.s\.PGSQL\.([0-9]{1,5})" failed: (?:No such file or directory|Connection refused)/),
              let port = Int(match.1), (1...65535).contains(port) else { return nil }
        return port
    }
}
