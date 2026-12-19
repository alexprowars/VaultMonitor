import Foundation

struct ContainerRow: Decodable, Identifiable, Sendable {
    let id, name, image, state, status, ports: String

    enum CodingKeys: String, CodingKey {
        case id = "ID", name = "Names", image = "Image", state = "State", status = "Status", ports = "Ports"
    }

    static func parse(_ text: String) throws -> [Self] {
        try text.split(whereSeparator: \.isNewline).map {
            try JSONDecoder().decode(Self.self, from: Data($0.utf8))
        }
    }
}
