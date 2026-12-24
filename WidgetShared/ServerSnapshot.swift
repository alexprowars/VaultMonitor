import Foundation
import Darwin

/// Deliberately excludes the profile, addresses, users, commands and SSH credentials.
struct ServerSnapshot: Codable, Equatable, Sendable {
    static let lifetime: TimeInterval = 15 * 60
    let name: String
    let date: Date
    let cpu: Double?
    let memory, disk: Double
    let download, upload: Double?
    // Optional so an installed widget can still read a snapshot from an older app.
    var memoryCapacity, diskCapacity: Double?
    var history: History?

    struct History: Codable, Equatable, Sendable {
        static let duration: TimeInterval = 15 * 60
        static let intervals = 30
        let cpu, network: [Double?]
        let averageCPU: Double?
    }

    var speed: Double? {
        guard let download, let upload else { return nil }
        return download + upload
    }

    func current(at now: Date) -> Bool {
        (0..<Self.lifetime).contains(now.timeIntervalSince(date))
    }

    // The distributed app has an ad hoc signature and no team identifier.
    // The sandboxed extension can only read this one explicitly exported file.
    static var file: URL? {
        var entry = passwd()
        var result: UnsafeMutablePointer<passwd>?
        var buffer = [CChar](repeating: 0, count: 16_384)
        return buffer.withUnsafeMutableBufferPointer { ptr -> URL? in
            guard getpwuid_r(getuid(), &entry, ptr.baseAddress!, ptr.count, &result) == 0,
                  result != nil, let home = entry.pw_dir else { return nil }
            return URL(fileURLWithPath: String(cString: home), isDirectory: true)
                .appending(path: "Library/Application Support/VaultMonitor/Widgets/ServerSnapshot.json")
        }
    }

    static func load(from url: URL?) -> Self? {
        guard let url, let source = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? source.close() }
        guard let data = try? source.read(upToCount: 8192), data.count < 8192 else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }
}
