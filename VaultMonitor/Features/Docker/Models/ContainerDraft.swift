import Foundation

struct ContainerDraft {
    struct Port: Identifiable {
        let id = UUID()
        var host = "", target = "", transport = "tcp"
        var local = true
    }
    struct Mount: Identifiable {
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

    func change() throws -> RemoteChange {
        guard name.wholeMatch(of: /[a-zA-Z0-9][a-zA-Z0-9_.-]{0,127}/) != nil,
              ["no", "unless-stopped", "always", "on-failure"].contains(policy) else {
            throw Failure(tr("Use letters, digits, periods, hyphens or underscores for the container name."))
        }
        _ = try DockerSection.images.change(image, remove: false)
        var args = ["docker", "container", "create", "--pull=missing", "--name", name, "--restart", policy]
        if !network.isEmpty {
            _ = try DockerSection.networks.change(network, remove: false)
            args += ["--network", network]
        }
        var detail = [image, network.isEmpty ? "bridge" : network]
        var bindings = Set<String>()
        for port in ports {
            guard let host = UInt16(port.host), let target = UInt16(port.target), host > 0, target > 0,
                  ["tcp", "udp"].contains(port.transport), bindings.insert("\(host)/\(port.transport)").inserted else {
                throw Failure(tr("Use unique host ports from 1 to 65535."))
            }
            let spec = (port.local ? "127.0.0.1" : "0.0.0.0") + ":\(host):\(target)/\(port.transport)"
            args += ["--publish", spec]
            detail.append(spec)
        }
        if ports.contains(where: { !$0.local }) { detail.append(tr("Some ports will be published on all IPv4 interfaces.")) }
        var paths = Set<String>()
        for mount in mounts {
            _ = try DockerSection.volumes.change(mount.volume, remove: false)
            guard mount.target.hasPrefix("/"), mount.target.count > 1, !mount.target.contains(":"),
                  !mount.target.contains("\0"), !mount.target.contains("\n"), !mount.target.split(separator: "/").contains(".."),
                  paths.insert(mount.target).inserted else { throw Failure(tr("Enter a unique absolute path in the container.")) }
            let spec = mount.volume + ":" + mount.target + (mount.readOnly ? ":ro" : ":rw")
            args += ["--volume", spec]
            detail.append(spec)
        }
        let env = try EnvironmentField.serialize(environment)
        guard environment.allSatisfy({ $0.key.wholeMatch(of: /[A-Za-z_][A-Za-z_0-9]*/) != nil &&
                                       !$0.value.contains(where: \.isNewline) }) else {
            throw Failure(tr("Use single-line values and valid environment variable names."))
        }
        if !env.isEmpty { args += ["--env-file", "/dev/stdin"] }
        args += ["--", image] + arguments.split(whereSeparator: \.isNewline).map(String.init)
        guard !args.contains(where: { $0.contains("\0") }) else { throw Failure(tr("Invalid command.")) }
        let create = args.map(RemoteTool.quoted).joined(separator: " ")
        let command = start ? "id=$(\(create)) || exit 1\ndocker container start -- \"$id\"" : create
        return RemoteChange(title: (start ? tr("Create and start") : tr("Create container")) + " · \(name)?",
                            detail: detail.joined(separator: "\n"), command: command,
                            input: env.isEmpty ? nil : Data((env.joined(separator: "\n") + "\n").utf8),
                            success: tr("Container created.") + " " + name, timeout: 900)
    }
}
