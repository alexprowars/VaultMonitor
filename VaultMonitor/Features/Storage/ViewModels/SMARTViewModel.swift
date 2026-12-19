import Foundation

extension Feed where Value == SMARTReport {
    func loadSMART(on connection: SSHSession, disk: DiskRecord) async {
        await poll { try await SMARTReport(connection.read(disk.smartCommand(), timeout: 35, cacheFor: 15)) }
    }
}
