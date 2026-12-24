import Foundation

/// Only inspect known local units. A client binary may be an alias or belong
/// to a different distribution from the daemon selected by systemd.
struct DatabaseService: Equatable, Sendable {
    enum Family: Sendable {
        case mysql, redis

        var title: String { self == .redis ? "Redis" : "MySQL / MariaDB" }
        var names: [String] {
            self == .redis ? ["redis-server", "redis"] : ["mysql", "mysqld", "mariadb"]
        }

        // Use the canonical Id returned for each alias. Report only fixed
        // status fields, never client options, environment or credentials.
        var probe: String {
            #"""
            export LC_ALL=C
            for name in \#(names.joined(separator: " ")); do
                if [ -d /run/systemd/system ]; then
                    info=$(systemctl show --no-pager -p Id -p LoadState -p ActiveState -p CanStart -- "$name.service" 2>/dev/null)
                    printf '%s\n' "$info" | awk -F= '
                        $1=="Id" {id=$2}
                        $1=="LoadState" {load=$2}
                        $1=="ActiveState" {active=$2}
                        $1=="CanStart" {start=$2}
                        END {if (load!="not-found") print "systemd", id, load, active, start}'
                elif [ -x "/etc/init.d/$name" ]; then
                    script=$(readlink -f "/etc/init.d/$name") || { echo unknown; continue; }
                    [ "$script" = "/etc/init.d/${script##*/}" ] || { echo unknown; continue; }
                    code=0
                    "$script" status >/dev/null 2>&1 || code=$?
                    state=unknown
                    if [ "$code" = 0 ]; then state=active; elif [ "$code" = 3 ]; then state=inactive; fi
                    printf 'init %s.service loaded %s yes\n' "${script##*/}" "$state"
                fi
            done | sort -u
            """#
        }
    }

    private let family: Family
    private let name: String
    private let systemd: Bool
    private let failed: Bool
    var unit: String { systemd ? name + ".service" : "/etc/init.d/" + name }
    var title: String { family == .redis ? "Redis" : name == "mariadb" ? "MariaDB" : "MySQL" }

    static func diagnose(_ family: Family, endpoint: String,
                         inspect: @Sendable (String) async throws -> String) async -> DatabaseDiagnosis {
        let unavailable = DatabaseDiagnosis(status: .init(tr("Cannot verify the \(family.title) service"), .warning),
                                           detail: tr("Check the installed services and the SSH user’s access to their status."))
        guard !Task.isCancelled, let output = try? await inspect(family.probe) else { return unavailable }
        let lines = Set(output.split(whereSeparator: \.isNewline))
        if lines.isEmpty {
            return .init(status: .init(tr("No local \(family.title) service found"), .warning),
                         detail: tr("Check the server installation, container or client connection settings."))
        }
        guard lines.count == 1, let line = lines.first else {
            return .init(status: .init(tr("Multiple \(family.title) services found"), .warning),
                         detail: tr("Check which service uses \(endpoint) in Services."))
        }
        let fields = line.split(separator: " ").map(String.init)
        guard fields.count == 5, ["systemd", "init"].contains(fields[0]),
              let name = family.names.first(where: { $0 + ".service" == fields[1] }) else { return unavailable }
        let service = Self(family: family, name: name, systemd: fields[0] == "systemd", failed: fields[3] == "failed")
        let label = service.unit + " · " + endpoint
        let state = fields[3]
        if fields[2] == "masked" || (state == "inactive" && fields[4] == "no") {
            return .init(status: .init(tr("Startup is blocked for \(service.title)"), .warning),
                         detail: label + "\n" + tr("Check the service startup policy on the server."))
        }
        guard fields[2] == "loaded" else { return unavailable }
        switch state {
        case "active":
            return .init(status: .init(tr("\(service.title) is running"), .warning),
                         detail: label + "\n" + tr("The client cannot connect. Check the socket or listening port."))
        case "activating", "deactivating", "reloading":
            return .init(status: .systemd(state, active: "", inactive: ""),
                         detail: label + "\n" + tr("The status will update automatically."))
        case "inactive", "failed":
            guard fields[4] == "yes" else { return unavailable }
            let status = service.failed ? StatusPresentation(tr("\(service.title) service failed"), .failure)
                                        : StatusPresentation(tr("\(service.title) is stopped"), .inactive)
            return .init(status: status, detail: label, target: .service(service))
        default: return unavailable
        }
    }

    func start() throws -> RemoteChange {
        // Re-run discovery before writing. A changed target, extra unit,
        // masked service or a concurrent start invalidates the confirmation.
        let expected = "\(systemd ? "systemd" : "init") \(name).service loaded \(failed ? "failed" : "inactive") yes"
        let action = systemd ? try Debian.ServiceAction.start.command(for: unit) : unit + " start"
        let command = """
        current=$(
        \(family.probe)
        ) || exit 1
        [ "$current" = "\(expected)" ] || { echo VM_DATABASE_SERVICE_CHANGED >&2; exit 1; }
        \(action)
        """
        return RemoteChange(title: tr("Start \(title)?"), detail: unit, command: command, timeout: 90)
    }
}
