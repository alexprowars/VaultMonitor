import Foundation
import Darwin

enum NetworkAddress {
    static func valid(_ value: String, subnet: Bool = false) -> Bool {
        guard value.wholeMatch(of: /[0-9A-Fa-f:.]+(?:\/[0-9]{1,3})?/) != nil else { return false }
        let fields = value.components(separatedBy: "/")
        guard fields.count == 1 || (subnet && fields.count == 2) else { return false }
        var ipv4 = in_addr(), ipv6 = in6_addr()
        let bits: Int
        if inet_pton(AF_INET, fields[0], &ipv4) == 1 { bits = 32 }
        else if inet_pton(AF_INET6, fields[0], &ipv6) == 1 { bits = 128 }
        else { return false }
        if fields.count == 1 { return true }
        return fields[1].wholeMatch(of: /[0-9]{1,3}/) != nil && (Int(fields[1]) ?? 999) <= bits
    }
}

struct UFW: Sendable, Equatable {
    enum Input: Sendable { case port, source }
    typealias Issue = FormIssue<Input>

    struct Rule: Identifiable, Sendable, Equatable {
        let id: Int
        let destination, action, source: String
        var allow: Bool { action.hasPrefix("ALLOW") || action.hasPrefix("LIMIT") }
    }
    let rules: [Rule]
    let active: Bool
    let pending: String
    let port: Int
    private let snapshot: String
    static let tool = "/usr/sbin/ufw"
    static let command = #"""
    export LC_ALL=C
    printf '%s\n' "$SSH_CONNECTION"
    status=$(/usr/sbin/ufw status numbered) || exit 1
    printf '%s\n' "$status"
    if [ "$status" = "Status: inactive" ]; then /usr/sbin/ufw show added; fi
    """#

    init(_ raw: String) throws {
        let parts = raw.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, let port = parts[0].split(separator: " ").last.flatMap({ Int($0) }),
              (1...65535).contains(port), parts[1].hasPrefix("Status: ") else {
            throw Failure(tr("Could not verify UFW status and the SSH port."))
        }
        self.port = port
        snapshot = String(parts[1]).trimmingCharacters(in: .newlines)
        active = snapshot.hasPrefix("Status: active")
        pending = active ? "" : snapshot.split(separator: "\n").dropFirst().joined(separator: "\n")
        rules = snapshot.split(separator: "\n").compactMap { line in
            guard let match = line.wholeMatch(of: /\[\s*([0-9]+)\]\s+(.+?)\s{2,}((?:ALLOW|DENY|REJECT|LIMIT)(?: IN| OUT| FWD)?)\s+(.+)/),
                  let number = Int(match.1) else { return nil }
            return Rule(id: number, destination: String(match.2), action: String(match.3), source: String(match.4))
        }
    }

    func add(port text: String, proto: String, action: String, source: String) throws -> RemoteChange {
        guard let number = Int(text), (1...65535).contains(number) else { throw Issue(.port, tr("Enter a port between 1 and 65535.")) }
        guard ["tcp","udp"].contains(proto), ["allow","deny","reject","limit"].contains(action) else {
            throw Failure(tr("Refresh the rules and try again."))
        }
        guard proto != "tcp" || number != port || action == "allow" else { throw Issue(.port, tr("This rule could interrupt SSH access.")) }
        guard source.isEmpty || NetworkAddress.valid(source, subnet: true) else { throw Issue(.source, tr("Enter a valid IP address or CIDR.")) }
        let rule = "\(action) in proto \(proto) from \(source.isEmpty ? "any" : source) to any port \(number)"
        return RemoteChange(title: tr("Add UFW rule?"), detail: rule, command: "\(Self.tool) \(rule)", success: tr("UFW rule added."))
    }

    func remove(_ rule: Rule) throws -> RemoteChange {
        guard active, rules.contains(rule) else {
            throw Failure(tr("Refresh the rules and try again."))
        }
        if rule.allow && !rule.action.hasSuffix(" OUT") && !rule.destination.contains("/udp") {
            let resource = rule.destination.components(separatedBy: "/")[0].components(separatedBy: " ")[0]
            guard let number = Int(resource), number != port else { throw Failure(tr("This rule could interrupt SSH access.")) }
        }
        // Numbered rules are unstable when another administrator changes the list.
        let expected = snapshot.replacingOccurrences(of: "'", with: "'\\''")
        let script = """
        export LC_ALL=C
        current=$(/usr/sbin/ufw status numbered) || exit 1
        [ "$current" = '\(expected)' ] || { echo VAULTMONITOR_UFW >&2; exit 1; }
        /usr/sbin/ufw --force delete \(rule.id)
        """
        return RemoteChange(title: tr("Delete UFW rule?"), detail: "\(rule.action) · \(rule.destination) · \(rule.source)",
                            command: script, destructive: true)
    }
}
