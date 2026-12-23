import Foundation

struct ContainerDraft: Equatable {
    enum Section: Hashable, Sendable { case ports, mounts, environment, arguments }
    enum Input: Hashable, Sendable {
        case name, image, network, host(UUID), target(UUID), volume(UUID), path(UUID), key(UUID), value(UUID), arguments
        var section: Section? {
            switch self {
            case .host, .target: .ports
            case .volume, .path: .mounts
            case .key, .value: .environment
            case .arguments: .arguments
            default: nil
            }
        }
    }
    typealias Issue = FormIssue<Input>

    struct Port: Identifiable, Equatable {
        let id = UUID()
        var host = "", target = "", transport = "tcp"
        var local = true
    }
    struct Mount: Identifiable, Equatable {
        let id = UUID()
        var volume = "", target = ""
        var readOnly = false
    }
    var name = "", image = "", network = "", policy = "no"
    var start = true
    var ports: [Port] = []
    var mounts: [Mount] = []
    var environment: [EnvironmentField] = []
    var arguments = ""

    var portSummary: String {
        guard ports.count == 1, let port = ports.first, !port.host.isEmpty, !port.target.isEmpty else { return String(ports.count) }
        return port.host + " → " + port.target + " · " + port.transport.uppercased()
    }

    var mountSummary: String {
        guard mounts.count == 1, let mount = mounts.first, !mount.volume.isEmpty, !mount.target.isEmpty else { return String(mounts.count) }
        return mount.volume + " → " + mount.target + (mount.readOnly ? " · " + tr("Read only") : "")
    }

    func change() throws -> RemoteChange {
        guard name.wholeMatch(of: /[a-zA-Z0-9][a-zA-Z0-9_.-]{0,127}/) != nil,
              ["no", "unless-stopped", "always", "on-failure"].contains(policy) else {
            throw Issue(.name, tr("Use letters, digits, periods, hyphens or underscores for the container name."))
        }
        _ = try Issue.check(.image) { try DockerSection.images.change(image, remove: false) }
        var args = ["docker", "container", "create", "--pull=missing", "--name", name, "--restart", policy]
        if !network.isEmpty {
            _ = try Issue.check(.network) { try DockerSection.networks.change(network, remove: false) }
            args += ["--network", network]
        }
        var detail = [image, network.isEmpty ? "bridge" : network]
        var bindings = Set<String>()
        for port in ports {
            guard let host = UInt16(port.host), host > 0 else {
                throw Issue(.host(port.id), tr("Enter a port between 1 and 65535."))
            }
            guard ["tcp", "udp"].contains(port.transport), bindings.insert("\(host)/\(port.transport)").inserted else {
                throw Issue(.host(port.id), tr("Use unique host ports from 1 to 65535."))
            }
            guard let target = UInt16(port.target), target > 0 else {
                throw Issue(.target(port.id), tr("Enter a port between 1 and 65535."))
            }
            let spec = (port.local ? "127.0.0.1" : "0.0.0.0") + ":\(host):\(target)/\(port.transport)"
            args += ["--publish", spec]
            detail.append(spec)
        }
        if ports.contains(where: { !$0.local }) { detail.append(tr("Some ports will be published on all IPv4 interfaces.")) }
        var paths = Set<String>()
        for mount in mounts {
            _ = try Issue.check(.volume(mount.id)) { try DockerSection.volumes.change(mount.volume, remove: false) }
            guard mount.target.hasPrefix("/"), mount.target.count > 1, !mount.target.contains(":"),
                  !mount.target.contains("\0"), !mount.target.contains("\n"), !mount.target.split(separator: "/").contains(".."),
                  paths.insert(mount.target).inserted else { throw Issue(.path(mount.id), tr("Enter a unique absolute path in the container.")) }
            let spec = mount.volume + ":" + mount.target + (mount.readOnly ? ":ro" : ":rw")
            args += ["--volume", spec]
            detail.append(spec)
        }
        var names = Set<String>()
        for field in environment {
            guard field.key.wholeMatch(of: /[A-Za-z_][A-Za-z_0-9]*/) != nil else {
                throw Issue(.key(field.id), tr("Use single-line values and valid environment variable names."))
            }
            guard names.insert(field.key).inserted else {
                throw Issue(.key(field.id), tr("This variable name is already in use."))
            }
            guard !field.value.contains(where: \.isNewline), !field.value.contains("\0") else {
                throw Issue(.value(field.id), tr("Use single-line values and valid environment variable names."))
            }
        }
        let env = try EnvironmentField.serialize(environment)
        if !env.isEmpty { args += ["--env-file", "/dev/stdin"] }
        args += ["--", image] + arguments.split(whereSeparator: \.isNewline).map(String.init)
        guard !args.contains(where: { $0.contains("\0") }) else { throw Issue(.arguments, tr("Invalid command.")) }
        let create = args.map(RemoteTool.quoted).joined(separator: " ")
        let command = start ? "id=$(\(create)) || exit 1\ndocker container start -- \"$id\"" : create
        return RemoteChange(title: (start ? tr("Create and start") : tr("Create container")) + " · \(name)?",
                            detail: detail.joined(separator: "\n"), command: command,
                            input: env.isEmpty ? nil : Data((env.joined(separator: "\n") + "\n").utf8),
                            success: tr("Container created.") + " " + name, timeout: 900)
    }
}
