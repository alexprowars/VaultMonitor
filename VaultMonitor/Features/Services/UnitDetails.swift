import Foundation

struct UnitDetails {
    let service: ServiceRow
    let fields: [String: String]

    static func load(_ unit: String, on connection: SSHSession) async throws -> Self {
        _ = try Debian.ServiceAction.start.command(for: unit)
        let command = #"""
        export LC_ALL=C
        info=$(systemctl show --no-pager -p Id -p ActiveState -p SubState -p MainPID -p UnitFileState -p CanStart -p CanStop -p StateChangeTimestampMonotonic -p MemoryCurrent -- \#(unit)) || exit 1
        printf '%s\n' "$info"
        pid=$(printf '%s\n' "$info" | sed -n 's/^MainPID=\([1-9][0-9]*\)$/\1/p')
        if [ -n "$pid" ]; then ps -p "$pid" -o pcpu= | awk '{ print "CPU=" $1 }'; fi
        """#
        let text = try await connection.execute(command)
        guard let row = ServiceRow.parse(text).first, row.id == unit else { throw Failure(tr("The service is unavailable.")) }
        var values: [String: String] = [:]
        for line in text.split(separator: "\n") {
            let pair = line.split(separator: "=", maxSplits: 1)
            if pair.count == 2 { values[String(pair[0])] = String(pair[1]) }
        }
        return Self(service: row, fields: values)
    }
}
