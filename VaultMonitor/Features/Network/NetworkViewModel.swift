import Foundation
import Observation

enum NetworkTab: CaseIterable {
    case interfaces, ports, connections, traffic, speed, firewall
}

@MainActor @Observable
final class NetworkViewModel {
    var section: NetworkTab = .interfaces
    let interfaces = Feed<[NetInterface]>()
    let sockets = Feed<[SocketRow]>()
    var query = ""
    let speed = SpeedTestViewModel()
    let firewall = FirewallViewModel()

    private func matches(_ parts: [String]) -> Bool {
        query.isEmpty || parts.contains { $0.localizedCaseInsensitiveContains(query) }
    }

    var visibleInterfaces: [NetInterface] {
        (interfaces.value ?? []).filter { matches([$0.id, $0.state, $0.mac] + $0.addresses) }
    }

    var visibleSockets: [SocketRow] {
        (sockets.value ?? []).filter {
            $0.listener == (section == .ports) && matches([$0.local, $0.peer, $0.state, $0.transport] + $0.owners)
        }
    }

    func inspect(_ item: NetInterface) -> Inspection {
        .record(item, title: item.id, symbol: "network", in: interfaces) { row in
            [(tr("Status"), row.state), ("MAC", row.mac), ("MTU", String(row.mtu)),
             ("IP", row.addresses.joined(separator: "\n")), (tr("Received"), row.received.map(Format.bytes) ?? "—"),
             (tr("Sent"), row.sent.map(Format.bytes) ?? "—")]
        }
    }

    func inspect(_ item: SocketRow) -> Inspection {
        .record(item, title: item.local, symbol: "cable.connector", in: sockets) { row in
            let process = row.owners.joined(separator: ", ")
            return [(tr("Protocol"), row.transport), (tr("State"), row.state), (tr("Local address"), row.local),
                    (tr("Peer"), row.peer), (tr("Process") + " · PID", process.isEmpty ? "—" : process),
                    ("Recv-Q / Send-Q", row.queues)]
        }
    }

    func loadInterfaces(on connection: SSHSession, revision: UUID) async {
        await interfaces.poll(every: 10, revision: revision, freshFor: 10) { try await NetInterface.parse(connection.read(NetInterface.command)) }
    }

    func loadSockets(on connection: SSHSession, revision: UUID) async {
        await sockets.poll(every: 8, revision: revision, freshFor: 8) { try await SocketRow.parse(connection.read(SocketRow.command)) }
    }
}
