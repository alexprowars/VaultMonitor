import Foundation

struct PackageRow: Identifiable, Sendable {
    @concurrent static func load(from connection: SSHSession) async throws -> [PackageRow] {
        let output = try await connection.execute(Debian.packages, timeout: 45)
        try Task.checkCancellation()
        return try parse(output)
    }

    let name, version, architecture: String
    let update: String?
    var id: String { name + ":" + architecture }

    static func parse(_ output: String) throws -> [Self] {
        let sections = output.components(separatedBy: "---upgrades---\n")
        guard sections.count == 2 else { throw Failure(tr("Could not parse the APT response.")) }
        var updates: [String: String] = [:]
        for line in sections[1].split(whereSeparator: \.isNewline) {
            let parts = line.split(whereSeparator: \.isWhitespace)
            guard parts.count >= 3, let slash = parts[0].firstIndex(of: "/") else { continue }
            updates["\(parts[0][..<slash]):\(parts[2])"] = String(parts[1])
        }
        return sections[0].split(whereSeparator: \.isNewline).compactMap { line in
            let f = line.split(separator: "\t")
            guard f.count == 4, f[0] == "installed", let base = f[1].split(separator: ":").first else { return nil }
            return Self(name: String(f[1]), version: String(f[2]), architecture: String(f[3]),
                        update: updates["\(base):\(f[3])"])
        }
    }
}
