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
    var resultMessage: (@MainActor (String) -> String?)?
    var showOutput = false
    var timeout: TimeInterval = 180
    var finderURL: URL?
}

extension RemoteChange {
    init(title: String, detail: String, command tool: RemoteTool.Python, destructive: Bool = false,
         input: Data, success: String? = nil, showOutput: Bool = false, timeout: TimeInterval = 180) {
        self.init(title: title, detail: detail, command: tool.command, destructive: destructive,
                  input: tool.input(input), success: success, showOutput: showOutput, timeout: timeout)
    }
}
