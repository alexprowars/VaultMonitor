import Foundation
import Observation

@MainActor @Observable
final class LogsViewModel {
    let live = LiveLog()
    let units = Feed<[ServiceRow]>()
    var query = ""
    var paused = false
    var errorsOnly = false
    var autoScroll = true
    var unitQuery = ""
    var source: LogSource = .journal(nil) {
        didSet {
            guard oldValue != source else { return }
            paused = false
            query = ""
            errorsOnly = false
        }
    }

    struct Request: Equatable {
        let source: LogSource
        let paused, errorsOnly: Bool
        let refresh: UUID
    }

    var journal: Bool {
        if case .journal = source { return true }
        return false
    }

    var visible: [LogEntry] { live.rows.filter { $0.matches(query) } }

    func request(revision: UUID) -> Request {
        Request(source: source, paused: paused, errorsOnly: journal && errorsOnly, refresh: revision)
    }

    func follow(_ request: Request, on connection: SSHSession) async {
        guard !request.paused, !Task.isCancelled else { return }
        await live.follow(request.source, errors: request.errorsOnly, on: connection)
    }

    func loadUnits(on connection: SSHSession, revision: UUID) async {
        await units.poll(revision: revision, freshFor: 15) {
            try await ServiceRow.parse(connection.read(Debian.services))
        }
    }
}
