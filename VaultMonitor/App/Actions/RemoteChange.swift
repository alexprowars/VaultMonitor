import Foundation

struct RemoteChange: Identifiable {
    let id = UUID()
    let title: String
    let detail: String
    let command: String
    var destructive = false
    var previousCron: String?
    var input: Data?
    var processCheck: (String, ProcessRow)?
    var success: String?
    var showOutput = false
    var timeout: TimeInterval = 180
    var finderURL: URL?
}
