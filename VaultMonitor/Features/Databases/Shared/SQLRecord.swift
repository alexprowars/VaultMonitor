import Foundation

struct SQLRecord: Identifiable, Sendable {
    let name, host, detail: String
    let size: Double?
    let protected: Bool
    var id: String { name + "\0" + host }
    var title: String { host.isEmpty ? name : "\(name)@\(host)" }
}
