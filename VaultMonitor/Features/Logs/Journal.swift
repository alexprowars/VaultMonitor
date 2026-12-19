import Foundation
import Synchronization
import Observation

enum LogSource: Equatable, Sendable {
    case journal(String?)
    case container(id: String, name: String)

    var title: String {
        switch self {
        case .journal(let service): service ?? tr("System Journal")
        case .container(_, let name): "Docker · \(name)"
        }
    }

    func command(live: Bool = true, errors: Bool = false) throws -> String {
        switch self {
        case .container(let id, _):
            try Debian.validateContainer(id)
            return "docker logs --timestamps --tail \(live ? 250 : 6) \(live ? "--follow " : "")\(id) 2>&1"
        case .journal(let unit):
            var args = "journalctl --no-pager -q -o json -n \(live ? 300 : 6)"
            if live { args += " --follow" }
            if errors { args += " --priority=err" }
            if let unit {
                guard unit.wholeMatch(of: /[a-zA-Z0-9_][a-zA-Z0-9_.@:-]*\.(service|timer)/) != nil else {
                    throw Failure(tr("Invalid service name."))
                }
                args += " --unit=\(unit)"
            }
            return args
        }
    }

    func entry(_ line: String) -> LogEntry {
        switch self {
        case .journal: return LogEntry.journal(line)
        case .container(_, let name):
            let parts = line.split(separator: " ", maxSplits: 1)
            if parts.count == 2, let date = try? Date(String(parts[0]), strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) {
                return LogEntry(date: date, source: name, priority: nil, message: String(parts[1]))
            }
            return LogEntry(date: nil, source: name, priority: nil, message: line)
        }
    }
}

struct LogEntry: Identifiable, Sendable {
    let id = UUID()
    let date: Date?
    let source: String
    let priority: Int?
    let message: String

    static func journal(_ line: String) -> Self {
        guard let json = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else {
            return Self(date: nil, source: "journalctl", priority: nil, message: line)
        }
        let unit = json["_SYSTEMD_UNIT"] as? String ?? json["SYSLOG_IDENTIFIER"] as? String ?? "system"
        let text = json["MESSAGE"] as? String ?? (json["MESSAGE"] as? [UInt8]).map { String(decoding: $0, as: UTF8.self) }
        let micros = Double(json["__REALTIME_TIMESTAMP"] as? String ?? "")
        let date = micros.flatMap { $0.isFinite && $0 >= 0 && $0 < 1e17 ? Date(timeIntervalSince1970: $0 / 1e6) : nil }
        return Self(date: date, source: unit, priority: Int(json["PRIORITY"] as? String ?? ""),
                    message: text ?? tr("Entry without a message"))
    }

    func matches(_ text: String) -> Bool {
        text.isEmpty || message.localizedCaseInsensitiveContains(text) || source.localizedCaseInsensitiveContains(text)
    }
}

/// Batch updates so a busy journal cannot enqueue unbounded UI work.
@MainActor @Observable
final class LiveLog {
    private(set) var rows: [LogEntry] = []
    private(set) var error: String?
    private(set) var running = false
    private var generation = UUID()

    func follow(_ source: LogSource, errors: Bool, on connection: SSHSession) async {
        let token = UUID()
        generation = token
        rows = []
        error = nil
        running = true
        defer { if token == generation { running = false } }
        let inbox = Mutex<[LogEntry]>([])
        func drain() {
            let new = inbox.withLock { buffer -> [LogEntry] in
                let value = buffer
                buffer = []
                return value
            }
            guard token == generation, !new.isEmpty else { return }
            rows = Array((rows + new).suffix(1500))
        }
        do {
            try Task.checkCancellation()
            let args = connection.arguments(tty: false) + [try source.command(errors: errors)]
            let child = try Command("/usr/bin/ssh", args, lines: { batch in
                let events = batch.suffix(1500).map { source.entry(String($0.prefix(16384))) }
                inbox.withLock { buffer in
                    buffer.append(contentsOf: events)
                    if buffer.count > 1500 { buffer.removeFirst(buffer.count - 1500) }
                }
            })
            defer { child.stop() }
            while child.process.isRunning && token == generation {
                try await Task.sleep(for: .milliseconds(300))
                drain()
            }
            guard token == generation else { return }
            let result = try await child.result()
            drain()
            _ = try result.checked()
        } catch {
            if token == generation && !Task.isCancelled { self.error = error.localizedDescription }
        }
    }
}
