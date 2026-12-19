import Foundation

struct ContainerResources: Codable, Sendable {
    struct Check: Codable, Sendable { let time: String; let exit: Int }
    let cpu, memory, swap, quota, period: Int64
    let health: String
    let failures: Int
    let checks: [Check]
    var cores: Double {
        cpu > 0 ? Double(cpu)/1e9 : quota > 0 ? Double(quota)/Double(period > 0 ? period : 100000) : 0
    }
    static func values(cpu: String, memory: String) throws -> (Int64?,Int64?) {
        var cores: Int64?, ram: Int64?
        if !cpu.isEmpty {
            guard let n = Double(cpu.replacingOccurrences(of: ",", with: ".")), n.isFinite, (0.01...4096).contains(n) else {
                throw Failure(tr("Enter a CPU limit between 0.01 and 4096 cores."))
            }
            cores = Int64((n*1e9).rounded())
        }
        if !memory.isEmpty {
            guard let n = Int64(memory), (6...1073741824).contains(n) else { throw Failure(tr("Enter a whole number of MiB, at least 6.")) }
            ram = n * 1_048_576
        }
        return (cores,ram)
    }

    func change(item: ContainerRow, cpu: String, memory: String) throws -> RemoteChange {
        struct Request: Encodable {
            let action = "limits"
            let id: String
            let before: ContainerResources
            let cpu, memory: Int64?
        }
        try Debian.validateContainer(item.id)
        let (limit,ram) = try Self.values(cpu: cpu, memory: memory)
        guard limit != nil || ram != nil else { throw Failure(tr("No changes to save.")) }
        var changes = [item.name]
        if limit != nil { changes.append("CPU · " + cpu) }
        if let ram {
            changes.append("RAM · " + memory + " MiB")
            if swap > 0 && swap < ram { changes.append("RAM + swap · " + memory + " MiB") }
        }
        changes.append(tr("A lower memory limit can stop the container. Compose may reset these limits when recreating it."))
        return try RemoteChange(title: tr("Apply resource limits?"),detail: changes.joined(separator: "\n"),
            command: RemoteTool.python(.docker), destructive: ram != nil,
            input: JSONEncoder().encode(Request(id:item.id,before:self,cpu:limit,memory:ram)))
    }
}

struct DockerNode: Decodable, Identifiable, Sendable {
    let name: String
    let networks, volumes: [String]
    let running: Bool
    var id: String { name }
}

extension ContainerRow {
    var health: String {
        if status.hasSuffix("(unhealthy)") { return "unhealthy" }
        if status.hasSuffix("(healthy)") { return "healthy" }
        if status.hasSuffix("(health: starting)") { return "starting" }
        return ""
    }
}
