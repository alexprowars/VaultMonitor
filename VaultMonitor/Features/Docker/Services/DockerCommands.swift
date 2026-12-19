import Foundation

extension Debian {
    static func validateContainer(_ id: String) throws {
        guard id.wholeMatch(of: /[0-9a-f]{12,64}/) != nil else { throw Failure(tr("Invalid container ID.")) }
    }

    static func containerShell(id: String, bash: Bool = false) throws -> String {
        try validateContainer(id)
        return "exec docker exec -it \(id) \(bash ? "/bin/bash" : "/bin/sh")"
    }

    static let dockerStats = "docker stats --no-stream --no-trunc --format '{{json .}}'"

    static let containers = "docker container ls -a --no-trunc --format '{{json .}}'"

    enum ContainerAction: String, CaseIterable {
        case start, stop, restart
        var title: String {
            switch self {
            case .start: tr("Start")
            case .stop: tr("Stop")
            case .restart: tr("Restart")
            }
        }

        func command(id: String) throws -> String {
            try Debian.validateContainer(id)
            return "docker container \(rawValue) \(id)"
        }
    }
}
