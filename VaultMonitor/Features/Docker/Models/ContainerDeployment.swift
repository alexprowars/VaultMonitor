import Foundation

struct EnvironmentField: Identifiable, Equatable, Sendable {
    enum Input: Hashable, Sendable {
        case key(UUID), value(UUID)
        var row: UUID {
            switch self {
            case .key(let id), .value(let id): id
            }
        }
    }
    typealias Issue = FormIssue<Input>
    let id = UUID()
    var key, value: String
    var visible = false

    static func parse(_ raw: String) throws -> [Self] {
        let values = try JSONDecoder().decode([String]?.self, from: Data(raw.utf8)) ?? []
        return values.map { text in
            let parts = text.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            return Self(key: String(parts[0]), value: parts.count == 2 ? String(parts[1]) : "")
        }
    }

    static func serialize(_ rows: [Self]) throws -> [String] {
        var seen = Set<String>()
        return try rows.map { field in
            guard !field.key.isEmpty else { throw Issue(.key(field.id), tr("Enter a variable name.")) }
            guard !field.key.contains("="), !field.key.contains("\0") else {
                throw Issue(.key(field.id), tr("Remove the equals sign or null character from the name."))
            }
            guard seen.insert(field.key).inserted else {
                throw Issue(.key(field.id), tr("This variable name is already in use."))
            }
            guard !field.value.contains("\0") else {
                throw Issue(.value(field.id), tr("A value cannot contain a null character."))
            }
            return field.key + "=" + field.value
        }
    }
}

struct ContainerDeployment: Identifiable, Sendable {
    var id: String { item.id }
    let item: ContainerRow
    let image: String
    let project: ComposeProject?
    let service: String?
    var managed: Bool { project != nil }

    static func inspect(_ id: String) throws -> String {
        try Debian.validateContainer(id)
        return "docker inspect --type container --format '{{json .Config.Image}}{{println}}{{json .Config.Labels}}' \(id)"
    }

    static func environment(_ id: String) throws -> String {
        try Debian.validateContainer(id)
        return "docker inspect --type container --format '{{json .Config.Env}}' \(id)"
    }

    init(_ item: ContainerRow, raw: String) throws {
        self.item = item
        let lines = raw.split(separator: "\n")
        guard lines.count == 2 else { throw Failure(tr("Invalid Docker metadata.")) }
        let image = try JSONDecoder().decode(String.self, from: Data(lines[0].utf8))
        let labels = try JSONDecoder().decode([String: String]?.self, from: Data(lines[1].utf8)) ?? [:]
        self.image = labels["io.vaultmonitor.image"] ?? image
        if let name = labels["com.docker.compose.project"] {
            guard let service = labels["com.docker.compose.service"], let paths = labels["com.docker.compose.project.config_files"],
                  labels["com.docker.compose.oneoff"]?.lowercased() != "true" else {
                throw Failure(tr("Open the original Compose project to manage this container."))
            }
            let project = ComposeProject(name: name, files: paths.components(separatedBy: ","),
                                         directory: labels["com.docker.compose.project.working_dir"])
            _ = try project.prefix
            self.project = project
            self.service = service
        } else { project = nil; service = nil }
    }

    func change(environment: [EnvironmentField]? = nil) throws -> RemoteChange {
        if let project {
            guard environment == nil else { throw Failure(tr("Edit the Compose source to change service variables.")) }
            return try project.change(.update, service: service)
        }
        try Debian.validateContainer(item.id)
        _ = try DockerSection.images.change(image, remove: false)
        var data: [String: Any] = ["id": item.id, "image": image, "name": item.name, "pull": environment == nil]
        if let environment { data["env"] = try EnvironmentField.serialize(environment) }
        return try RemoteChange(title: environment == nil ? tr("Update container \(item.name)?") : tr("Apply environment to \(item.name)?"),
                                detail: image + "\n" + tr("The container will be recreated. The old container is kept stopped. Data outside mounts stays in the old container."),
                                command: RemoteTool.python(.container), destructive: true, input: JSONSerialization.data(withJSONObject: data),
                                success: tr("Docker operation completed. Previous container or result"), showOutput: true, timeout: 1100)
    }
}
