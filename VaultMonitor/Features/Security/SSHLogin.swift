import Foundation

struct SSHLogin: Identifiable, Sendable {
    let entry: LogEntry
    let accepted: Bool
    var id: UUID { entry.id }
    static let command = "LC_ALL=C journalctl -u ssh.service -u sshd.service -n 1000 -o json --no-pager -q"
    static func parse(_ output: String) -> [Self] {
        output.split(separator: "\n").reversed().compactMap {
            let item = LogEntry.journal(String($0))
            let ok = item.message.hasPrefix("Accepted ")
            guard ok || item.message.hasPrefix("Failed ") || item.message.hasPrefix("Invalid user ") ||
                  item.message.contains("authentication failure") else { return nil }
            return Self(entry: item, accepted: ok)
        }
    }
}
