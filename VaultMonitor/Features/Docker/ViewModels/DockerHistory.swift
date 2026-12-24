import Foundation
import Observation

struct DockerSample: Identifiable, Sendable {
    let containerID: String
    let date: Date
    let cpu, memory: Double
    let ram, network, disk: String
    var id: Date { date }

    static func parse(_ output: String, date: Date = .now) -> [Self] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            guard let data = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let id = (data["ID"] ?? data["Container"]) as? String,
                  (try? Debian.validateContainer(id)) != nil else { return nil }
            func number(_ key: String) -> Double? {
                guard let text = data[key] as? String,
                      let n = Double(text.replacingOccurrences(of: "%", with: "")), n.isFinite, n >= 0 else { return nil }
                return n
            }
            guard let cpu = number("CPUPerc"), let memory = number("MemPerc") else { return nil }
            return Self(containerID: id, date: date, cpu: cpu, memory: memory,
                        ram: data["MemUsage"] as? String ?? "—", network: data["NetIO"] as? String ?? "—",
                        disk: data["BlockIO"] as? String ?? "—")
        }
    }
}

@MainActor @Observable
final class DockerHistory {
    private var series: [String: [DockerSample]] = [:]
    private(set) var error: String?
    func samples(for id: String) -> [DockerSample] { series[id] ?? series[String(id.prefix(12))] ?? [] }

    func update(on connection: SSHSession) async {
        while !Task.isCancelled {
            do {
                let output = try await connection.inspect(Debian.dockerStats)
                try Task.checkCancellation()
                var fresh: [String: [DockerSample]] = [:]
                for point in DockerSample.parse(output) {
                    fresh[point.containerID] = Array((series[point.containerID] ?? []).suffix(59)) + [point]
                }
                series = fresh
                error = nil
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
            do { try await Task.sleep(for: .seconds(3)) } catch { break }
        }
    }
}
