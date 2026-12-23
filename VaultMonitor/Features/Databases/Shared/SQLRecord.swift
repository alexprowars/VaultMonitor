import Foundation

enum SQLInput: Sendable { case name, host, password }
typealias SQLIssue = FormIssue<SQLInput>

struct SQLRecord: Identifiable, Sendable {
    let name, host, detail: String
    let size: Double?
    let protected: Bool
    var id: String { name + "\0" + host }
    var title: String { host.isEmpty ? name : "\(name)@\(host)" }
}
