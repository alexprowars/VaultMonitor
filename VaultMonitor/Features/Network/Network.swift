import Foundation
import Darwin

struct NetInterface: Identifiable, Sendable {
    let id, state, mac: String
    let mtu: Int
    let addresses: [String]
    let received, sent: Double?

    static let command = "LC_ALL=C ip -j -s address show"
    static func parse(_ output: String) throws -> [Self] {
        typealias Object = [String: Any]
        guard let list = try JSONSerialization.jsonObject(with: Data(output.utf8)) as? [Object] else {
            throw Failure(tr("Invalid interface data."))
        }
        return list.compactMap { row in
            guard let name = row["ifname"] as? String else { return nil }
            let stats = (row["stats64"] ?? row["stats"]) as? [String: Object]
            let ips = (row["addr_info"] as? [Object] ?? []).compactMap { info -> String? in
                guard let ip = info["local"] as? String, let prefix = info["prefixlen"] as? Int else { return nil }
                return "\(ip)/\(prefix)"
            }
            return Self(id: name, state: row["operstate"] as? String ?? "—", mac: row["address"] as? String ?? "—",
                        mtu: row["mtu"] as? Int ?? 0, addresses: ips,
                        received: stats?["rx"]?["bytes"] as? Double, sent: stats?["tx"]?["bytes"] as? Double)
        }
    }
}

struct SocketRow: Identifiable, Sendable {
    let id: String
    let transport, state, local, peer, queues: String
    let owners: [String]
    var listener: Bool { state == "LISTEN" || state == "UNCONN" }
    static let command = "LC_ALL=C ss -H -t -u -n -a -p"
    static func parse(_ output: String) -> [Self] {
        var occurrences: [String: Int] = [:]
        return output.split(separator: "\n").compactMap { line in
            let fields = line.split(maxSplits: 6, whereSeparator: \.isWhitespace).map(String.init)
            guard fields.count >= 6, ["tcp", "udp"].contains(fields[0]) else { return nil }
            let owners = fields.count == 7 ? fields[6].matches(of: /"([^"]+)",pid=([0-9]+)/).map {
                "\($0.1) · \($0.2)"
            } : []
            // State and queue sizes change during a connection. Only count
            // duplicates within the same endpoints and process owners.
            let key = ([fields[0], fields[4], fields[5]] + owners.sorted()).joined(separator: "\0")
            occurrences[key, default: 0] += 1
            return Self(id: key + "\0" + String(occurrences[key, default: 0]),
                        transport: fields[0].uppercased(), state: fields[1], local: fields[4],
                        peer: fields[5], queues: fields[2] + " / " + fields[3], owners: owners)
        }
    }
}
