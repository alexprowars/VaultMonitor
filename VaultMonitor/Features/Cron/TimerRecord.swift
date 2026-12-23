import Foundation

struct TimerRecord: Identifiable, Sendable {
    enum Input: Sendable { case calendar }
    typealias Issue = FormIssue<Input>
    let id, state, next, last, service, enabled: String
    let calendar: [String]
    let managed: Bool
    var displayStatus: StatusPresentation {
        .systemd(state, active: tr("Active timer"), inactive: tr("Inactive timer"))
    }

    // list-unit-files includes templates. Passing even one uninstantiated
    // template to systemctl show fails the query for all timers.
    static let command = #"""
    export LC_ALL=C
    files=$(systemctl list-unit-files --no-legend --no-pager --type=timer) || exit 1
    set -- '*.timer'
    for name in $(printf '%s\n' "$files" | awk '$1 ~ /^[a-zA-Z0-9_][a-zA-Z0-9_.@:-]*\.timer$/ && $1 !~ /@\.timer$/ {print $1}'); do
      set -- "$@" "$name"
    done
    systemctl show --no-pager --all -p Id -p ActiveState -p UnitFileState -p NextElapseUSecRealtime \
      -p NextElapseUSecMonotonic -p LastTriggerUSec -p Unit -p TimersCalendar -p DropInPaths -- "$@"
    """#
    static func parse(_ text: String) -> [Self] {
        var seen = Set<String>()
        return text.components(separatedBy: "\n\n").compactMap { block in
            var values: [String: String] = [:]
            var calendar: [String] = []
            for row in block.split(separator: "\n") {
                if row.hasPrefix("TimersCalendar="), let start = row.range(of: "OnCalendar=") {
                    let expression = row[start.upperBound...].prefix { $0 != ";" && $0 != "}" }.trimmingCharacters(in: .whitespaces)
                    if !expression.isEmpty { calendar.append(expression) }
                }
                let pair = row.split(separator: "=", maxSplits: 1)
                if pair.count == 2 { values[String(pair[0])] = String(pair[1]) }
            }
            guard let name = values["Id"], name.hasSuffix(".timer"), !name.hasSuffix("@.timer"),
                  seen.insert(name).inserted else { return nil }
            let real = values["NextElapseUSecRealtime"]
            let mono = values["NextElapseUSecMonotonic"]
            let next = real.flatMap { $0 == "n/a" ? nil : $0 } ?? mono.map { tr("Since boot · \($0)") } ?? "—"
            return Self(id: name, state: values["ActiveState"] ?? "—", next: next, last: values["LastTriggerUSec"] ?? "—",
                        service: values["Unit"] ?? String(name.dropLast(6)) + ".service", enabled: values["UnitFileState"] ?? "—",
                        calendar: calendar, managed: values["DropInPaths"]?.contains("/90-vaultmonitor.conf") == true)
        }.sorted { $0.id < $1.id }
    }
    enum Action: String {
        case start, stop, enable, disable
        var title: String {
            switch self {
            case .start: tr("Start")
            case .stop: tr("Stop")
            case .enable: tr("Enable at Boot")
            case .disable: tr("Disable at Boot")
            }
        }
    }
    private func validate() throws {
        guard !id.hasSuffix("@.timer"), id.wholeMatch(of: /[a-zA-Z0-9_][a-zA-Z0-9_.@:-]*\.timer/) != nil else {
            throw Failure(tr("Invalid timer name."))
        }
    }

    /// Keep vendor files and other administrator drop-ins untouched. Resetting writes
    /// a comment-only drop-in, leaving the underlying schedule in effect.
    func schedule(_ expression: String?) throws -> RemoteChange {
        try validate()
        var payload = "# VaultMonitor\n"
        var validation = ""
        if let value = expression?.trimmingCharacters(in: .whitespaces) {
            guard value.wholeMatch(of: /[a-zA-Z0-9*][a-zA-Z0-9*.,:~\/_+ -]{0,179}/) != nil else {
                throw Issue(.calendar, tr("Enter a systemd calendar expression on one line."))
            }
            validation = "systemd-analyze calendar -- '\(value)' >/dev/null || exit 1"
            payload += "[Timer]\nOnCalendar=\nOnCalendar=\(value)\n"
        } else if !managed { throw Failure(tr("No VaultMonitor schedule was found.")) }
        let command = #"""
        export LC_ALL=C
        path='/etc/systemd/system/\#(id).d/90-vaultmonitor.conf'
        if [ -L "$path" ] || { [ -e "$path" ] && [ "$(head -n 1 "$path")" != '# VaultMonitor' ]; }; then
            echo 'VAULTMONITOR_TIMER' >&2
            exit 1
        fi
        \#(validation)
        printf '%s' '\#(payload)' | systemctl edit --no-ask-password --stdin --drop-in=90-vaultmonitor.conf -- \#(id) || exit 1
        systemctl --no-ask-password try-restart -- \#(id)
        """#
        let detail = expression.map { tr("One schedule will replace all calendar and relative intervals\n\($0)") }
            ?? tr("The timer’s original intervals will apply again.")
        return RemoteChange(title: tr("Edit \(id)?"),
                            detail: tr("\(detail)\nThe active timer will restart. This may start \(service) immediately."),
                            command: command)
    }

    func change(_ action: Action) throws -> RemoteChange {
        try validate()
        return RemoteChange(title: tr("\(action.title) for \(id)?"), detail: tr("Associated service · \(service)"),
                            command: "systemctl --no-ask-password \(action.rawValue) -- \(id)", destructive: action == .stop || action == .disable)
    }
}
