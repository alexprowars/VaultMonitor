import Foundation

enum VMGuestChannel: String, Decodable, Sendable {
    case ready, missing, conflict
}

struct VMGuestAgentInfo: Decodable, Sendable {
    let version: String
    let commands: Set<String>

    var capabilities: [String] {
        var labels = [String]()
        if commands.contains("guest-get-osinfo") { labels.append(tr("Guest OS")) }
        if commands.contains("guest-network-get-interfaces") { labels.append("IP") }
        if commands.contains("guest-fstrim") { labels.append("TRIM") }
        if commands.isSuperset(of: ["guest-exec", "guest-exec-status"]) { labels.append("guest-exec") }
        return labels
    }

    static let virtioISO = "https://fedorapeople.org/groups/virt/virtio-win/direct-downloads/stable-virtio/virtio-win.iso"
}

extension VMGuest {
    var canAddAgentChannel: Bool { off && persistent && agentConfig == .missing }
    var agentDisplayStatus: StatusPresentation {
        if agentChannel == .conflict || agentChannel == .missing { return .init(agentStatus, .warning) }
        guard running else { return displayStatus }
        return .init(agentStatus, guestAgent == true ? .active : .warning)
    }
    var agentStatus: String {
        if agentChannel == .conflict { return tr("Channel conflict") }
        if agentChannel == .missing { return tr("No channel") }
        guard running else { return status }
        return guestAgent == true ? tr("Connected") : tr("No connection")
    }
}

// These are the only operations the guest terminal can request. Guest names,
// IP addresses, key data and credentials never enter the shell script.
enum VMGuestService: String, Identifiable, CaseIterable {
    case install, start, stop, restart, diagnose, remove
    var id: String { rawValue }

    var title: String {
        switch self {
        case .install: tr("Install or update")
        case .start: tr("Start")
        case .stop: tr("Stop")
        case .restart: tr("Restart")
        case .diagnose: tr("Diagnostics")
        case .remove: tr("Uninstall")
        }
    }

    var explanation: String {
        switch self {
        case .install: tr("Install or update qemu-guest-agent from the guest repositories and restart its service. The host can then request information and run enabled agent commands inside this VM.")
        case .start: tr("Start the QEMU Guest Agent service inside this VM.")
        case .stop: tr("Stop the service in this VM. It may start again on the next boot. Guest information, TRIM and automatic folder mounting will be unavailable.")
        case .restart: tr("Restart the service inside this VM. Agent operations will be interrupted briefly.")
        case .diagnose: tr("Show the guest package version, VirtIO port, service status and the last 40 journal entries.")
        case .remove: tr("Remove qemu-guest-agent inside this VM. Review the package list before confirming in the terminal. The VirtIO channel stays configured.")
        }
    }

    var destructive: Bool { self == .remove || self == .stop }
    var expectsAgent: Bool { self == .install || self == .start || self == .restart }

    func validate(_ guest: VMGuest) throws {
        guard guest.running else { throw Failure(tr("Start the VM before connecting over SSH.")) }
        if expectsAgent && guest.agentChannel != .ready {
            throw Failure(tr("Check the QEMU Guest Agent channel and start the VM again."))
        }
    }

    func command(for id: String) throws -> String {
        guard let uuid = UUID(uuidString: id), uuid.uuidString.lowercased() == id else {
            throw Failure(tr("Invalid VM identifier."))
        }
        guard let url = Bundle.main.url(forResource: "VMGuestService", withExtension: "sh") else {
            throw Failure(tr("Missing script in the app bundle."))
        }
        let script = try String(contentsOf: url, encoding: .utf8)
        let run = #"if [ "$(/usr/bin/id -u)" = 0 ]; then exec /bin/sh "$@"; else exec /usr/bin/sudo -- /bin/sh "$@"; fi"#
        return "exec /bin/sh -c " + RemoteTool.quoted(run) + " vaultmonitor -c " +
            RemoteTool.quoted(script) + " vaultmonitor " + rawValue + " " + id
    }
}
