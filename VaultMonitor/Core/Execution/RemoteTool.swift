import Foundation

/// Only explicitly registered scripts can run. Requests are sent on stdin.
enum RemoteTool {
    enum Script: String, CaseIterable, Sendable {
        case agent = "AgentTool"
        case vm = "VMTool"
        case vmImport = "VMImport"
        case iso = "VMISO"
        case archive = "ArchiveTool"
        case certificate = "CertificateTool"
        case container = "ContainerTool"
        case docker = "DockerTools"
        case database = "DatabaseTool"
        case fpm = "FPMTool"
        case config = "ConfigTool"
        case web = "WebTool"
        case opcache = "OPcacheTool"
        case partition = "PartitionTool"
        case repository = "RepositoryTool"
        case samba = "SambaTool"
        case sambaStatus = "SambaStatus"
        case supervisor = "SupervisorTool"

        var resources: [String] {
            switch self {
            case .vm: ["VMCore", "VMStorage", "VMTuning", "VMDomains", "VMBackups", "VMTemplates", "VMDisk", "VMShares", "VMUSB", "VMPCI", rawValue]
            case .iso: ["VMCore", "VMStorage", rawValue]
            case .vmImport: ["VMCore", "VMStorage", "VMDomains", "VMDisk", "VMExport", "VMArchive", rawValue]
            case .certificate: ["Certbot", rawValue]
            case .web: ["ConfigStore", "ConfigFiles", "PHPRuntime", "SiteReport", "SiteDashboard", "SiteReleases", "SiteMetadata", "SiteDatabase", "SiteTemplate", "SiteLaravel", "SupervisorRuntime", "SiteServices", "SiteProvision", "Certbot", "SiteResources", "SiteLogin", "SiteRemoval", rawValue]
            case .opcache: ["PHPRuntime", rawValue]
            case .supervisor: ["ConfigStore", "SupervisorRuntime", rawValue]
            case .config: ["ConfigStore", "ConfigFiles", rawValue]
            case .fpm, .samba: ["ConfigStore", rawValue]
            case .container, .docker: ["DockerEngine", rawValue]
            default: [rawValue]
            }
        }
    }

    static func quoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Keep ControlMaster requests small. The program and its JSON request share
    /// stdin. Reading the exact UTF-8 byte count leaves JSON in the same buffer.
    struct Python: Sendable {
        let command: String
        let source: Data

        fileprivate init(_ script: Script, code: String) {
            source = Data(code.utf8)
            let loader = """
            import sys
            size = int(sys.argv[2])
            source = sys.stdin.buffer.read(size)
            if len(source) != size:
                sys.exit("Incomplete script")
            exec(compile(source, sys.argv[1], "exec"))
            """
            command = "python3 -I -c " + quoted(loader) + " " + script.rawValue + " " + String(source.count)
        }

        func input(_ request: Data) -> Data {
            source + request
        }
    }

    static func python(_ script: Script) throws -> Python {
        let sources = try script.resources.map { name in
            guard let file = Bundle.main.url(forResource: name, withExtension: "py") else {
                throw Failure(tr("Missing script in the app bundle.") + " " + name + ".py")
            }
            return try String(contentsOf: file, encoding: .utf8)
        }
        return Python(script, code: sources.joined(separator: "\n"))
    }
}

extension SSHSession {
    func execute(_ tool: RemoteTool.Python, timeout: TimeInterval = 20, input: Data) async throws -> String {
        try await execute(tool.command, timeout: timeout, input: tool.input(input))
    }
}

extension RemoteTool.Script {
    /// Keep a private SSH channel for the duration of this transfer. The
    /// request goes only to stdin. Closing that pipe cancels the remote job.
    func events<Request: Encodable & Sendable, Event: Decodable & Sendable>(
        for request: Request, on session: SSHSession, invalid: String
    ) -> AsyncThrowingStream<Event, Error> {
        AsyncThrowingStream { stream in
            let pump = Task {
                do {
                    try Task.checkCancellation()
                    let tool = try RemoteTool.python(self)
                    var body = try JSONEncoder().encode(request)
                    body.append(10)
                    let command = try Command("/usr/bin/ssh", session.arguments(tty: false) + [tool.command],
                                              data: tool.input(body), keepInput: true) { batch in
                        for line in batch {
                            guard let progress = try? JSONDecoder().decode(Event.self, from: Data(line.utf8)) else {
                                stream.finish(throwing: Failure(invalid))
                                return
                            }
                            stream.yield(progress)
                        }
                    }
                    _ = try await command.result(timeout: 24 * 3600).checked()
                    stream.finish()
                } catch { stream.finish(throwing: error) }
            }
            stream.onTermination = { _ in pump.cancel() }
        }
    }
}
