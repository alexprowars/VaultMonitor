import Foundation

struct CronJob: Identifiable, Sendable {
    enum Input: Sendable { case schedule, command }
    typealias Issue = FormIssue<Input>
    let id: Int
    let schedule, command: String
    let enabled: Bool

    static let disabled = "# VaultMonitor:off "

    static func parse(_ line: String, index: Int) -> Self? {
        let enabled = !line.hasPrefix(disabled)
        let text = (enabled ? line : String(line.dropFirst(disabled.count))).trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, !text.hasPrefix("#"), text.firstMatch(of: /^[A-Za-z_][A-Za-z_0-9]*\s*=/) == nil else { return nil }
        let count = text.hasPrefix("@") ? 1 : 5
        let fields = text.split(maxSplits: count, whereSeparator: \.isWhitespace)
        guard fields.count == count + 1 else { return nil }
        return Self(id: index, schedule: fields.prefix(count).joined(separator: " "),
                    command: String(fields[count]), enabled: enabled)
    }

    func line() throws -> String {
        let fields = schedule.split(whereSeparator: \.isWhitespace)
        let macro = ["@reboot", "@yearly", "@annually", "@monthly", "@weekly", "@daily", "@midnight", "@hourly"]
        let value = fields.joined(separator: " ")
        guard !schedule.contains(where: \.isNewline),
              macro.contains(value) || (fields.count == 5 && fields.allSatisfy({ $0.wholeMatch(of: /[a-zA-Z0-9*,\/-]+/) != nil })) else {
            throw Issue(.schedule, tr("Enter five cron fields or a macro such as @daily."))
        }
        guard !command.contains(where: \.isNewline), !command.utf8.contains(0),
              !command.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw Issue(.command, tr("Enter a command on one line."))
        }
        return (enabled ? "" : Self.disabled) + value + " " + command
    }
}

struct Crontab: Sendable {
    let text: String
    var lines: [String] {
        if text.isEmpty { return [] }
        var result = text.components(separatedBy: "\n")
        if result.last == "" { result.removeLast() }
        return result
    }
    var jobs: [CronJob] { lines.enumerated().compactMap { CronJob.parse($0.element, index: $0.offset) } }

    static func read(on connection: SSHSession) async throws -> Self {
        do { return Self(text: try await connection.execute("LC_ALL=C crontab -l")) }
        catch let failure as Failure where failure.message.hasPrefix("no crontab for ") { return Self(text: "") }
    }

    func change(_ job: CronJob, deleting: Bool = false) throws -> RemoteChange {
        guard !text.contains("\u{fffd}"), !text.utf8.contains(0) else { throw Failure(tr("The crontab must use UTF-8 for editing.")) }
        var updated = lines
        if job.id == -1 && !deleting { updated.append(try job.line()) }
        else {
            guard jobs.contains(where: { $0.id == job.id }) else { throw Failure(tr("The job has changed. Refresh the list.")) }
            if deleting { updated.remove(at: job.id) } else { updated[job.id] = try job.line() }
        }
        let contents = updated.isEmpty ? "" : updated.joined(separator: "\n") + "\n"
        // Stage the complete table first. A broken SSH channel must not install a
        // truncated table by delivering an early EOF to crontab.
        let install = #"""
        export LC_ALL=C
        umask 077
        tmp=$(mktemp) || exit 1
        trap 'rm -f -- "$tmp"' EXIT
        cat > "$tmp" || exit 1
        [ "$(wc -c < "$tmp")" -eq \#(contents.utf8.count) ] || { echo 'VAULTMONITOR_CRON' >&2; exit 1; }
        crontab - < "$tmp"
        """#
        return RemoteChange(title: deleting ? tr("Delete cron job?") : tr("Save cron schedule?"),
                            detail: tr("\(job.schedule) · \(job.command)\nThis will update the current SSH user’s crontab."),
                            command: install, destructive: deleting, previousCron: text, input: Data(contents.utf8))
    }
}
