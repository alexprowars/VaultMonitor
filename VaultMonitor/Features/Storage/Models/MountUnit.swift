import Foundation

struct MountUnit: Codable, Identifiable, Sendable {
    let name, what, device, file, boot, status: String
    let location: String
    let loaded: Bool
    enum CodingKeys: String, CodingKey {
        case name, what, device, file, boot, status, loaded
        case location = "where"
    }
    var id: String { name }
    var running: Bool { status == "active" }
    var configured: Bool { !file.isEmpty }
    var adjustable: Bool { configured && loaded && PartitionRequest.allowed(location) }
    var statusTitle: String {
        switch status {
        case "active": tr("Unit active")
        case "inactive": tr("Unit inactive")
        case "failed": tr("Failed")
        default: status
        }
    }
    var bootTitle: String {
        switch boot {
        case "enabled": tr("At boot")
        case "disabled": tr("Manual start")
        case "generated": tr("Generated")
        case "": "—"
        default: boot
        }
    }
    var canEnable: Bool { adjustable && ["enabled","disabled"].contains(boot) }

    static func fetch(_ connection: SSHSession) async throws -> [Self] {
        let raw = try await connection.execute(RemoteTool.python(.partition), input: Data(#"{"action":"units"}"#.utf8))
        return try JSONDecoder().decode([Self].self, from: Data(raw.utf8))
    }
    func change(autostart: Bool) throws -> RemoteChange {
        struct Request: Encodable {
            let action = "unit"
            let unit: MountUnit
            let operation: String
        }
        guard adjustable, autostart ? canEnable : ["active","inactive","failed"].contains(status) else {
            throw Failure(tr("This unit is managed by the system."))
        }
        let disable = autostart ? boot == "enabled" : running
        let op = autostart ? (disable ? "disable" : "enable") : (disable ? "stop" : "start")
        let title = autostart ? (disable ? tr("Disable autostart") : tr("Enable autostart")) : (disable ? tr("Stop") : tr("Start"))
        let note = autostart ? tr("The current service state will remain unchanged.") :
            tr("Dependent units may also change state. An active automount can mount the directory again when accessed.")
        return try RemoteChange(title: title + " · " + name + "?", detail: location + "\n" + file + "\n" + note,
                                command: RemoteTool.python(.partition), destructive: disable,
                                input: JSONEncoder().encode(Request(unit:self, operation: op)))
    }
}
