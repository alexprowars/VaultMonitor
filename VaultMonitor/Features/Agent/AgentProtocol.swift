import Foundation

struct AgentConfiguration: Codable, Equatable, Sendable {
    let format: String
    var sampleSeconds, flushSeconds, retentionDays: Int
}

struct AgentStatus: Decodable, Sendable {
    struct Health: Decodable, Sendable {
        let version, fault: String
        let pid, started, lastSample, lastFlush, buffered, databaseBytes, writeBytes, dropped: Int
        let vmStatus: String?
        let vmCount: Int?
    }

    let arch, state, stamp, version, digest: String
    let installed, enabled, healthy, root, canSudo: Bool
    let now: Int
    let config: AgentConfiguration
    let health: Health?

    var running: Bool { state == "active" }
    var canManage: Bool { (root || canSudo) && ["absent", "active", "inactive", "failed"].contains(state) }

    var displayStatus: StatusPresentation {
        switch state {
        case "absent": .init(tr("Not installed"), .inactive)
        case "active": healthy ? .init(tr("Running"), .active) : .init(tr("Check agent"), .warning)
        case "inactive": .init(tr("Stopped"), .inactive)
        case "failed": .serviceFailure
        case "activating": .init(tr("Starting…"), .pending)
        case "deactivating": .init(tr("Stopping…"), .pending)
        default: .init(tr("Unknown"), .unknown)
        }
    }
}

struct AgentRelease: Decodable, Sendable {
    struct Image: Decodable, Sendable {
        let size: Int
        let sha256: String
    }
    let version: String
    let images: [String: Image]

    static func bundled() throws -> Self {
        guard let url = Bundle.main.url(forResource: "AgentManifest", withExtension: "json") else {
            throw Failure(tr("The bundled agent is missing or damaged."))
        }
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }

    func canUpdate(_ current: AgentStatus) -> Bool {
        guard current.installed, let image = images[current.arch] else { return false }
        let order = version.compare(current.version, options: .numeric)
        return order == .orderedDescending || (order == .orderedSame && image.sha256 != current.digest)
    }
}

enum AgentAction: String, Encodable, Identifiable, Sendable {
    case status, install, start, stop, restart, update, configure, uninstall
    var id: String { rawValue }
}

struct AgentRequest: Encodable, Sendable {
    let action: AgentAction
    private let stamp: String?
    private let arch: String?
    private var size: Int?
    private var version, sha256: String?
    private let config: AgentConfiguration?
    private let password: String?
    private let deleteConfig, deleteHistory: Bool?

    init(_ action: AgentAction = .status, current: AgentStatus? = nil, config: AgentConfiguration? = nil,
         password: String = "", deleteConfig: Bool = false, deleteHistory: Bool = false) {
        self.action = action
        stamp = action == .status ? nil : current?.stamp
        arch = (action == .install || action == .update) ? current?.arch : nil
        self.config = action == .configure ? config : nil
        self.password = current?.root == false && action != .status && !password.isEmpty ? password : nil
        self.deleteConfig = action == .uninstall ? deleteConfig : nil
        self.deleteHistory = action == .uninstall ? deleteHistory : nil
    }

    // One stdin stream, with no passwords or paths in the remote command.
    func input() throws -> Data {
        guard action == .status || stamp != nil else { throw Failure(tr("Refresh the agent status and try again.")) }
        var header = self
        var image = Data()
        if action == .install || action == .update {
            let release = try AgentRelease.bundled()
            guard let arch, let meta = release.images[arch],
                  let url = Bundle.main.url(forResource: "vaultmonitor-agent-" + arch, withExtension: "gz") else {
                throw Failure(tr("The bundled agent is missing or damaged."))
            }
            image = try Data(contentsOf: url, options: .mappedIfSafe)
            guard image.count == meta.size else { throw Failure(tr("The bundled agent is missing or damaged.")) }
            header.version = release.version
            header.sha256 = meta.sha256
            header.size = meta.size
        }
        var data = try JSONEncoder().encode(header)
        data.append(10)
        data.append(image)
        return data
    }

    func send(_ connection: SSHSession) async throws -> AgentStatus {
        let output = try await connection.execute(RemoteTool.python(.agent), timeout: action == .status ? 15 : 180, input: input())
        return try JSONDecoder().decode(AgentStatus.self, from: Data(output.utf8))
    }
}
