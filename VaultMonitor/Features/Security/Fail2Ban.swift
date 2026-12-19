import Foundation

struct BanAddress: Identifiable, Sendable { let id: String }

struct Fail2Ban: Sendable {
    let blocked: [BanAddress]
    let failures, total: String
    static let command = "LC_ALL=C fail2ban-client status"
    private static func field(_ key: String, _ text: String) -> String? {
        for line in text.components(separatedBy: "\n") {
            if let range = line.range(of: key + ":") {
                return String(line[range.upperBound...]).trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }
    private static func valid(_ name: String) -> Bool {
        name.wholeMatch(of: /[a-zA-Z0-9_][a-zA-Z0-9_.-]{0,127}/) != nil
    }
    static func jails(_ text: String) throws -> [String] {
        guard let field = field("Jail list", text) else { throw Failure(tr("Could not read the Fail2Ban jail list.")) }
        return field.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter(valid)
    }
    static func status(_ jail: String) throws -> String {
        guard valid(jail) else { throw Failure(tr("Invalid jail.")) }
        return command + " " + jail
    }
    init(_ raw: String) throws {
        guard let list = Self.field("Banned IP list", raw) else { throw Failure(tr("Could not read blocked IP addresses.")) }
        blocked = list.split(whereSeparator: \.isWhitespace).map(String.init).filter { NetworkAddress.valid($0) }.map(BanAddress.init)
        failures = Self.field("Currently failed", raw) ?? "—"
        total = Self.field("Total banned", raw) ?? "—"
    }
    func unban(_ ip: String, jail: String) throws -> RemoteChange {
        guard Self.valid(jail), NetworkAddress.valid(ip), blocked.contains(where: { $0.id == ip }) else {
            throw Failure(tr("Invalid jail or IP address."))
        }
        return RemoteChange(title: tr("Unblock \(ip)?"), detail: "Fail2Ban · \(jail)",
                            command: "fail2ban-client set \(jail) unbanip \(ip)", destructive: true)
    }
}
