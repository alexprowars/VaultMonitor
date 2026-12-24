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

    // A row can disappear or become ineligible while the confirmation is open.
    var isAvailable: @MainActor () -> Bool = { true }
    // Validate local inputs once after confirmation and authentication, off the view update path.
    var validateBeforeExecution: (@MainActor () async throws -> Void)?

    func requiring(_ check: @escaping @MainActor () -> Bool) -> Self {
        var change = self
        let previous = isAvailable
        change.isAvailable = { previous() && check() }
        return change
    }

    // Validate against the last successful, unfiltered list. A failed refresh
    // leaves a cached value on screen, but cannot authorize a command.
    func requiring<Value>(_ source: Feed<Value>, _ check: @escaping @MainActor (Value) -> Bool) -> Self {
        requiring { [weak source] in
            guard let source, source.error == nil, let value = source.value else { return false }
            return check(value)
        }
    }
}

extension RemoteChange {
    init(title: String, detail: String, command tool: RemoteTool.Python, destructive: Bool = false,
         input: Data, success: String? = nil, resultMessage: (@MainActor (String) -> String?)? = nil,
         showOutput: Bool = false, timeout: TimeInterval = 180) {
        self.init(title: title, detail: detail, command: tool.command, destructive: destructive,
                  input: tool.input(input), success: success, resultMessage: resultMessage, showOutput: showOutput, timeout: timeout)
    }
}
