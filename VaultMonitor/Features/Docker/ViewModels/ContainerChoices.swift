import Foundation
import Observation

@MainActor @Observable
final class ContainerChoices {
    private(set) var images: [String] = []
    private(set) var networks: [String] = []
    private(set) var volumes: [String] = []

    func load(on connection: SSHSession) async {
        async let imageNames = Self.names(.images, on: connection)
        async let networkNames = Self.names(.networks, on: connection)
        async let volumeNames = Self.names(.volumes, on: connection)
        let result = await (imageNames, networkNames, volumeNames)
        guard !Task.isCancelled else { return }
        images = result.0.filter { !$0.hasPrefix("sha256:") }
        networks = result.1
        volumes = result.2
    }

    private static func names(_ section: DockerSection, on connection: SSHSession) async -> [String] {
        do { return try await DockerResource.parse(connection.read(section.list), section: section).map(\.reference).sorted() }
        catch { return [] }
    }
}
