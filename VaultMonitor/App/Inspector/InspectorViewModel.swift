import Foundation
import Observation

@MainActor @Observable
final class InspectorViewModel {
    let unit = Feed<UnitDetails>()
    let process = Feed<ProcessRow>()

    func monitor(_ item: ServiceRow, on connection: SSHSession) async {
        await unit.poll(every: 6) { try await UnitDetails.load(item.id, on: connection) }
    }

    func serviceChange(_ action: Debian.ServiceAction, for item: ServiceRow, in list: ServicesViewModel) throws -> RemoteChange {
        RemoteChange(title: "\(action.label) \(item.id)?", detail: tr("This may interrupt related applications."),
                     command: try action.command(for: item.id), destructive: action != .start)
            .requiring { [weak list, weak self] in
                guard let list, let self else { return false }
                return unit.error == nil && list.canRun(action, for: item)
            }
    }

    func monitor(_ item: ProcessRow, on connection: SSHSession) async {
        await process.poll(every: 5) {
            let output = try await connection.inspect(Debian.verifyProcess(item.id))
            return try item.verified(in: output)
        }
    }
}

@MainActor @Observable
final class RecentLogsViewModel {
    let logs = Feed<[LogEntry]>()

    func monitor(_ source: LogSource, on connection: SSHSession) async {
        await logs.poll(every: 10) {
            let output = try await connection.inspect(source.command(live: false))
            return output.split(separator: "\n").suffix(6).map { source.entry(String($0)) }
        }
    }
}
