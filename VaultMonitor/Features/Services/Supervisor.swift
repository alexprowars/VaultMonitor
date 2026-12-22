import Foundation
import Observation

struct SupervisorProcess: Decodable, Identifiable, Sendable {
    let id, state, detail: String
    let pid: Int?

    var group: String? { id.firstIndex(of: ":").map { String(id[..<$0]) } }
    var name: String {
        guard let group else { return id }
        let process = id.dropFirst(group.count + 1)
        if group.hasPrefix("vaultmonitor-"), process.hasPrefix(group + "-") {
            return String(process.dropFirst(group.count + 1))
        }
        return String(process)
    }
    var status: String {
        switch state {
        case "RUNNING": tr("Running")
        case "STARTING": tr("Starting")
        case "STOPPING": tr("Stopping")
        case "STOPPED": tr("Stopped")
        case "EXITED": tr("Exited")
        case "BACKOFF": tr("Retrying")
        case "FATAL": tr("Failed")
        default: tr("Unknown")
        }
    }
    var running: Bool { state == "RUNNING" }
    var failed: Bool { state == "FATAL" || state == "BACKOFF" }
    var validName: Bool {
        id != "all" && id.wholeMatch(of: /[a-zA-Z0-9_][a-zA-Z0-9_@.-]*(?::[a-zA-Z0-9_][a-zA-Z0-9_@.-]*)?/) != nil
    }
    func supports(_ action: Debian.ServiceAction) -> Bool {
        guard validName else { return false }
        switch action {
        case .start: return ["STOPPED", "EXITED", "FATAL"].contains(state)
        case .stop, .restart: return running && (pid ?? 0) > 0
        }
    }

    func change(_ action: Debian.ServiceAction) throws -> RemoteChange {
        guard supports(action) else { throw Failure(tr("Choose a single Supervisor process in a compatible state.")) }
        let request = SupervisorRequest(action: action.rawValue, id: id, state: state, pid: pid)
        return try RemoteChange(title: "\(action.label) \(id)?",
                                detail: "Supervisor · " + id + "\n" + tr("This may interrupt related applications."),
                                command: RemoteTool.python(.supervisor), destructive: action != .start,
                                input: JSONEncoder().encode(request), timeout: 135)
    }
}

struct SupervisorRequest: Encodable, Sendable {
    let action: String
    var id, state: String?
    var pid: Int?
    var channel: String?

    func read<T: Decodable & Sendable>(_ type: T.Type, on connection: SSHSession) async throws -> T {
        let output = try await connection.execute(RemoteTool.python(.supervisor), input: JSONEncoder().encode(self))
        return try JSONDecoder().decode(type, from: Data(output.utf8))
    }
}

@MainActor @Observable
final class SupervisorViewModel {
    let records = Feed<[SupervisorProcess]>()
    var query = ""

    var visible: [SupervisorProcess] {
        (records.value ?? []).filter {
            query.isEmpty || $0.id.localizedCaseInsensitiveContains(query) || $0.status.localizedCaseInsensitiveContains(query)
                || $0.state.localizedCaseInsensitiveContains(query) || $0.pid.map { String($0).contains(query) } == true
        }
    }

    func load(on connection: SSHSession, revision: UUID) async {
        await records.poll(every: 10, revision: revision, freshFor: 10) {
            try await SupervisorRequest(action: "list").read([SupervisorProcess].self, on: connection)
        }
    }
}
