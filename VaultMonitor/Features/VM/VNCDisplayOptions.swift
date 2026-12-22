import Foundation

struct VNCDisplayOptions: Codable, Equatable, Sendable {
    enum Mode: String, Codable, CaseIterable {
        case fit, dynamic, native, custom

        var label: String {
            switch self {
            case .fit: tr("Fit")
            case .dynamic: tr("Dynamic")
            case .native: "1:1"
            case .custom: tr("Zoom")
            }
        }
    }

    var mode: Mode = .fit
    var retina = false
    var zoom = 100
    var quality = 6
    var compression = 2
    var fpsLimit = 0
    var showStats = false
    static let limits = [0, 10, 15, 24, 30, 60]

    static func key(host: UUID, guest: String) -> String {
        "vm.vnc.display.\(host.uuidString).\(guest)"
    }

    static func load(_ defaults: UserDefaults, key: String) -> Self {
        guard let data = defaults.data(forKey: key),
              let options = try? JSONDecoder().decode(Self.self, from: data),
              (25...300).contains(options.zoom), (0...9).contains(options.quality),
              (0...9).contains(options.compression), limits.contains(options.fpsLimit) else { return Self() }
        return options
    }

    var parameters: [String: Any] {
        ["mode": mode.rawValue, "retina": retina, "zoom": zoom, "quality": quality,
         "compression": compression, "fpsLimit": fpsLimit]
    }
}

struct VNCMetrics: Decodable, Equatable, Sendable {
    enum Resize: String, Decodable {
        case off, unavailable, waiting, applied, rejected, unchanged
    }

    let width, height, targetWidth, targetHeight, fps: Int
    let hasFrame: Bool
    let density, incoming, outgoing: Double
    let resizeID: Int
    var resize: Resize

    var resolution: String { "\(width) × \(height)" }
    var target: String { "\(targetWidth) × \(targetHeight)" }
    var traffic: String { "↓ " + Format.rate(incoming) + "   ↑ " + Format.rate(outgoing) }
    var summary: String { resolution + "   ·   \(fps) FPS   ·   " + traffic }

    static func decode(_ text: String) -> Self? {
        guard text.utf8.count <= 1024,
              let value = try? JSONDecoder().decode(Self.self, from: Data(text.utf8)),
              [value.width, value.height, value.targetWidth, value.targetHeight].allSatisfy({ (0...65535).contains($0) }),
              value.fps >= 0, value.incoming >= 0, value.outgoing >= 0,
              value.density > 0 && value.density <= 16 else { return nil }
        return value
    }
}

enum VNCScreenshot {
    static func name(_ guest: String, now: Date = Date()) -> String {
        let safe = guest.filter { $0.isLetter || $0.isNumber || "-_ ".contains($0) }.prefix(64)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return "\(safe.isEmpty ? "VM" : String(safe)) - \(formatter.string(from: now)).png"
    }

    static func decode(_ string: String) throws -> Data {
        guard string.utf8.count <= 90_000_000, let png = Data(base64Encoded: string),
              png.count <= 64 * 1024 * 1024, png.count >= 33,
              png.starts(with: [137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82]) else {
            throw Failure(tr("Could not capture the VM display. Wait for a frame or reduce the resolution."))
        }
        return png
    }
}
