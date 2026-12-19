import Foundation

extension Feed where Value == HardwareInfo {
    func loadHardware(on connection: SSHSession) async {
        await poll {
            let output = try await connection.read(HardwareInfo.command, cacheFor: 60)
            return try JSONDecoder().decode(HardwareInfo.self, from: Data(output.utf8))
        }
    }
}
