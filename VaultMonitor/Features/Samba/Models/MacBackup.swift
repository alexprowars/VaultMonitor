import Foundation

struct MacBackup: Decodable, Identifiable, Sendable {
    let name: String
    let bytes: UInt64
    let modified: Double
    var id: String { name }
}
