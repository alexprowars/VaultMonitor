import Foundation

struct ProcessRow: Identifiable, Sendable {
    let id: Int
    let user: String
    let cpu: Double
    let memory: Double
    let state, name: String
    var parent = 0
    var depth = 0
    var branch = false

    static func parse(_ output: String) -> [Self] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            let f = line.split(maxSplits: 5, whereSeparator: \.isWhitespace)
            guard f.count == 6, let pid = Int(f[0]), let cpu = Double(f[2]), let rss = Double(f[3]),
                  cpu.isFinite, rss.isFinite else { return nil }
            return Self(id: pid, user: String(f[1]), cpu: cpu, memory: rss * 1024,
                        state: String(f[4]), name: String(f[5]).trimmingCharacters(in: .whitespaces))
        }
    }
}
