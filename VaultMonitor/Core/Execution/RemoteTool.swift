import Foundation

/// Only explicitly registered scripts can run. Requests are sent on stdin.
enum RemoteTool {
    enum Script: String, CaseIterable, Sendable {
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

        var resources: [String] {
            switch self {
            case .web: ["ConfigStore", "ConfigFiles", "PHPRuntime", "SiteReport", "SiteDatabase", rawValue]
            case .opcache: ["PHPRuntime", rawValue]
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

    static func python(_ script: Script) throws -> String {
        let sources = try script.resources.map { name in
            guard let file = Bundle.main.url(forResource: name, withExtension: "py") else {
                throw Failure(tr("Missing script in the app bundle.") + " " + name + ".py")
            }
            return try String(contentsOf: file, encoding: .utf8)
        }
        return "python3 -I -c " + quoted(sources.joined(separator: "\n"))
    }
}
