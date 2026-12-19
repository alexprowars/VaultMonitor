import Foundation

struct OpenDocument: Identifiable, Sendable {
    static let maxBytes = 2 * 1024 * 1024
    let id = UUID()
    let path: String
    let original: Data
    let remote: Bool
    var isNew = false
    var text: String { String(decoding: original, as: UTF8.self) }
    var name: String { (path as NSString).lastPathComponent }
}
