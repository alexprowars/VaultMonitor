import Foundation

/// Inspect the server's own listening sockets without opening a connection.
enum SpeedTestPort: Equatable, Sendable {
    case free, iperf, hidden, occupied(String), unavailable

    enum Plan: Equatable { case direct, confirmTemporary, blocked }

    func plan(existingOnly: Bool) -> Plan {
        switch self {
        case .iperf: .direct
        case .occupied: .blocked
        case .hidden: existingOnly ? .direct : .blocked
        case .free, .unavailable: existingOnly ? .direct : .confirmTemporary
        }
    }

    static func check(_ port: Int, on session: SSHSession) async -> Self {
        guard (1024...65535).contains(port) else { return .unavailable }
        let command = #"""
        set -f
        set -- $SSH_CONNECTION
        test -n "$3" || exit 1
        export LC_ALL=C
        printf 'VM_IPERF_BIND %s\n' "$3"
        exec ss -H -ltnp 'sport = :\#(port)'
        """#
        guard let output = try? await session.inspect(command, timeout: 5) else { return .unavailable }
        return parse(output, port: port)
    }

    static func parse(_ output: String, port: Int) -> Self {
        let lines = output.split(whereSeparator: \.isNewline)
        guard let header = lines.first, header.hasPrefix("VM_IPERF_BIND ") else { return .unavailable }
        let address = header.dropFirst("VM_IPERF_BIND ".count).lowercased()
        guard !address.isEmpty else { return .unavailable }
        var state: Self = .free
        for line in lines.dropFirst() {
            // Depending on the ss version, a transport column can precede LISTEN.
            let fields = line.split(whereSeparator: \.isWhitespace)
            guard let start = fields.firstIndex(of: "LISTEN"), fields.count >= start + 5 else { return .unavailable }
            let local = fields[start + 3]
            guard let colon = local.lastIndex(of: ":") else { return .unavailable }
            guard Int(local[local.index(after: colon)...]) == port else { continue }
            let host = local[..<colon].trimmingCharacters(in: CharacterSet(charactersIn: "[]")).lowercased()
            let wildcard = address.contains(":") ? "::" : "0.0.0.0"
            guard host == "*" || host == wildcard || host == address || host == "::ffff:" + address else { continue }
            let owners = line.matches(of: /"([^"]+)",pid=[0-9]+/).map { String($0.1) }
            if let other = owners.first(where: { $0 != "iperf3" }) { return .occupied(other) }
            if owners.isEmpty { state = .hidden }
            else if state != .hidden { state = .iperf }
        }
        return state
    }

    struct Conflict: Error {}
    static func checkListenerExit(_ result: CommandResult) throws {
        if result.code != 0 && result.error.localizedCaseInsensitiveContains("address already in use") {
            throw Conflict()
        }
        _ = try result.checked()
    }
}
