import Foundation
import Observation

@MainActor @Observable
final class InspectorViewModel {
    let unit = Feed<UnitDetails>()
    let current = Feed<ContainerRow>()
    let process = Feed<ProcessRow>()

    func monitor(_ item: ServiceRow, on connection: SSHSession) async {
        await unit.poll(every: 6) { try await UnitDetails.load(item.id, on: connection) }
    }

    func monitor(_ item: ContainerRow, on connection: SSHSession) async {
        await current.poll(every: 8) {
            let output = try await connection.read(Debian.containers)
            guard let found = try ContainerRow.parse(output).first(where: { $0.id == item.id }) else {
                throw Failure(tr("The container no longer exists."))
            }
            return found
        }
    }

    func monitor(_ item: ProcessRow, on connection: SSHSession) async {
        await process.poll(every: 5) {
            let output = try await connection.execute(Debian.verifyProcess(item.id))
            return try item.verified(in: output)
        }
    }
}

@MainActor @Observable
final class RecentLogsViewModel {
    let logs = Feed<[LogEntry]>()

    func monitor(_ source: LogSource, on connection: SSHSession) async {
        await logs.poll(every: 10) {
            let output = try await connection.execute(source.command(live: false))
            return output.split(separator: "\n").suffix(6).map { source.entry(String($0)) }
        }
    }
}
