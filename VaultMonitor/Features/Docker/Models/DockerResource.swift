import Foundation

enum DockerSection: String, CaseIterable, Identifiable {
    case containers = "Containers", compose = "Compose", images = "Images", volumes = "Volumes", networks = "Networks"
    var id: String { rawValue }

    var title: String {
        switch self {
        case .containers: tr("Containers")
        case .compose: "Compose"
        case .images: tr("Images")
        case .volumes: tr("Volumes")
        case .networks: tr("Networks")
        }
    }

    var symbol: String {
        switch self {
        case .containers: "cube"
        case .compose: "shippingbox"
        case .images: "square.stack.3d.up"
        case .volumes: "externaldrive"
        case .networks: "network"
        }
    }

    var list: String {
        switch self {
        case .containers: Debian.containers
        case .compose: ComposeProject.list
        case .images: "docker image ls --no-trunc --format '{{json .}}'"
        case .volumes: "docker volume ls --format '{{json .}}'"
        case .networks: "docker network ls --no-trunc --format '{{json .}}'"
        }
    }

    func change(_ value: String, remove: Bool) throws -> String {
        let noun: String
        switch self {
        case .containers, .compose: throw Failure(tr("Select a Docker resource category."))
        case .images:
            guard value.wholeMatch(of: /[a-zA-Z0-9][a-zA-Z0-9._:@\/-]{0,255}/) != nil else {
                throw Failure(tr("Enter an image name, such as nginx:stable."))
            }
            return remove ? "docker image rm -- \(value)" : "docker image pull -- \(value)"
        case .volumes: noun = "volume"
        case .networks: noun = "network"
        }
        guard value.wholeMatch(of: /[a-zA-Z0-9][a-zA-Z0-9_.-]{0,199}/) != nil else {
            throw Failure(tr("Use Latin letters, digits, hyphens, periods or underscores."))
        }
        return "docker \(noun) \(remove ? "rm" : "create") -- \(value)"
    }
}

struct DockerResource: Identifiable, Sendable {
    let name, reference, subtitle, detail: String
    // A tag may point to a different image after a pull.
    var imageID: String? = nil
    var id: String { reference + "|" + name + (imageID.map { "|" + $0 } ?? "") }

    static func parse(_ output: String, section: DockerSection) throws -> [Self] {
        var seen = Set<String>()
        return try output.split(whereSeparator: \.isNewline).compactMap { line in
            guard let obj = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { return nil }
            func field(_ key: String) -> String { obj[key] as? String ?? "" }
            let name = field("Name"), id = field("ID")
            var resource: Self
            switch section {
            case .containers, .compose: return nil
            case .images:
                let repo = field("Repository"), tag = field("Tag")
                let ref = repo == "<none>" || tag == "<none>" ? id : "\(repo):\(tag)"
                resource = Self(name: ref, reference: ref, subtitle: field("CreatedSince"), detail: field("Size"),
                                imageID: id.isEmpty ? nil : id)
            case .volumes:
                resource = Self(name: name, reference: name, subtitle: field("Driver"), detail: field("Scope"))
            case .networks:
                resource = Self(name: name, reference: id, subtitle: field("Driver") + " · " + field("Scope"),
                                detail: String(id.prefix(12)))
            }
            guard !resource.reference.isEmpty, seen.insert(resource.id).inserted else { return nil }
            return resource
        }
    }
}
