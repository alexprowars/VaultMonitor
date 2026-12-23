import Foundation

extension Debian {
    static let services = """
    LC_ALL=C systemctl show --no-pager --all -p Id -p ActiveState -p SubState \
    -p UnitFileState -p StateChangeTimestampMonotonic -p CanStart -p CanStop '*.service'
    """

    static let installedServices = services + """

    status=$?; test "$status" -eq 0 || exit 1
    printf '\\n--vault-unit-files--\\n'
    LC_ALL=C systemctl list-unit-files --type=service --no-pager --no-legend --plain --state=enabled,disabled
    """

    enum ServiceAction: String, CaseIterable, Identifiable {
        case start, stop, restart
        var id: String { rawValue }

        var label: String {
            switch self {
            case .start: tr("Start")
            case .stop: tr("Stop")
            case .restart: tr("Restart")
            }
        }

        var symbol: String {
            switch self {
            case .start: "play.fill"
            case .stop: "stop.fill"
            case .restart: "arrow.triangle.2.circlepath"
            }
        }

        func command(for unit: String) throws -> String {
            guard unit.wholeMatch(of: /[a-zA-Z0-9_][a-zA-Z0-9_@.:-]*\.service/) != nil else {
                throw Failure(tr("Invalid systemd service name."))
            }
            return "systemctl --no-ask-password \(rawValue) -- \(unit)"
        }
    }
}

struct ServiceRow: Identifiable, Equatable, Sendable {
    let id: String
    let activeState, substate: String
    let changedAt: Double?
    let canStart, canStop: Bool
    var boot = ""
    var autoStart: Bool { boot == "enabled" || boot == "enabled-runtime" }
    var configurable: Bool { boot == "enabled" || boot == "disabled" }
    var bootTitle: String { boot.isEmpty ? "—" : Format.unitState(boot) }
    var bootAction: String {
        guard configurable else { return tr("Start at boot") }
        return autoStart ? tr("Disable autostart") : tr("Enable autostart")
    }

    func elapsed(at uptime: Double?, compact: Bool = false) -> String {
        guard let changedAt, let uptime, uptime >= changedAt else { return "—" }
        return Format.elapsed(uptime - changedAt, compact: compact)
    }

    func toggleBoot() throws -> RemoteChange {
        guard configurable else { throw Failure(tr("This unit cannot be enabled or disabled directly.")) }
        _ = try Debian.ServiceAction.start.command(for: id)
        let command = """
        current=$(systemctl is-enabled -- \(id)) || :
        [ "$current" = "\(boot)" ] || exit 1
        systemctl --no-ask-password \(autoStart ? "disable" : "enable") -- \(id)
        """
        return RemoteChange(title: bootAction + " · " + id + "?",
                            detail: tr("The current service state will remain unchanged."), command: command, destructive: autoStart)
    }

    var name: String { String(id.dropLast(".service".count)) }
    var running: Bool { activeState == "active" }
    var failed: Bool { activeState == "failed" }
    var status: String { displayStatus.text }
    var displayStatus: StatusPresentation {
        .systemd(activeState, active: substate == "running" ? tr("Running") : tr("Active"),
                 inactive: tr("Inactive"), failure: tr("Service failed"))
    }
    var symbol: String {
        switch name {
        case "mysql", "mariadb", "postgresql": "cylinder"
        case "nginx", "apache2": "globe"
        case "docker", "containerd": "cube"
        case "ssh", "sshd": "terminal"
        default: "square.3.layers.3d"
        }
    }

    private var priority: Int {
        if failed { return 0 }
        if substate == "running" { return 1 }
        return running ? 2 : 3
    }

    func supports(_ action: Debian.ServiceAction) -> Bool {
        guard activeState == "active" || activeState == "inactive" || failed,
              (try? action.command(for: id)) != nil else { return false }
        switch action {
        case .start: return canStart && !running
        case .stop: return canStop && running
        case .restart: return canStart && canStop && running
        }
    }

    static func parse(_ output: String) -> [Self] {
        let parts = output.components(separatedBy: "\n--vault-unit-files--\n")
        var rows = parts[0].components(separatedBy: "\n\n").compactMap { block -> Self? in
            var values: [String: String] = [:]
            for line in block.split(separator: "\n") {
                let fields = line.split(separator: "=", maxSplits: 1)
                if fields.count == 2 { values[String(fields[0])] = String(fields[1]) }
            }
            guard let id = values["Id"], id.hasSuffix(".service"),
                  let active = values["ActiveState"], let sub = values["SubState"] else { return nil }
            let micros = Double(values["StateChangeTimestampMonotonic"] ?? "") ?? 0
            return ServiceRow(id: id, activeState: active, substate: sub,
                              changedAt: micros.isFinite && micros > 0 ? micros / 1_000_000 : nil,
                              canStart: values["CanStart"] == "yes", canStop: values["CanStop"] == "yes", boot: values["UnitFileState"] ?? "")
        }
        // Unit files can be disabled and unloaded. Template units need an
        // instance name, so show only concrete services here.
        if parts.count == 2 {
            var known = Set(rows.map(\.id))
            for line in parts[1].split(whereSeparator: \.isNewline) {
                let fields = line.split(whereSeparator: \.isWhitespace).map(String.init)
                guard fields.count >= 2, ["enabled","disabled"].contains(fields[1]),
                      !fields[0].hasSuffix("@.service"), (try? Debian.ServiceAction.start.command(for: fields[0])) != nil,
                      known.insert(fields[0]).inserted else { continue }
                rows.append(Self(id: fields[0], activeState: "inactive", substate: "dead", changedAt: nil,
                                 canStart: true, canStop: false, boot: fields[1]))
            }
        }
        return rows.sorted { ($0.priority, $0.id) < ($1.priority, $1.id) }
    }
}
