import Foundation
import Observation

@MainActor @Observable
final class DockerViewModel {
    let history = DockerHistory()
    var section: DockerSection = .containers {
        didSet {
            guard section != oldValue else { return }
            resetChecks()
            query = ""
            resources = Feed()
        }
    }
    var query = ""
    private var drafts: [DockerSection: String] = [:]
    var name: String {
        get { drafts[section] ?? "" }
        set { drafts[section] = newValue }
    }

    func finishCreation(_ value: String, in section: DockerSection) {
        if drafts[section] == value { drafts[section] = nil }
    }
    var runningOnly = false
    let compose = ComposeViewModel()
    private(set) var inspecting = false
    let containers = Feed<[ContainerRow]>()
    private(set) var resources = Feed<[DockerResource]>()
    private(set) var updates = [String: ImageUpdate]()
    private(set) var checkID: UUID?
    private(set) var checking = false

    var visibleContainers: [ContainerRow] {
        (containers.value ?? []).filter {
            (!runningOnly || $0.isRunning) &&
            matches([$0.name, $0.image, $0.ports, $0.state, $0.stateTitle, $0.health, $0.statusTitle,
                     $0.health == "unhealthy" ? tr("Unhealthy") : "", $0.exitInfo?.title ?? ""])
        }
    }

    var visibleResources: [DockerResource] {
        (resources.value ?? []).filter { matches([$0.name, $0.subtitle, $0.detail]) }
    }

    func isCurrent(_ item: ContainerRow, matchingPorts: Bool = false) -> Bool {
        guard containers.error == nil, let row = containers.value?.first(where: { $0.id == item.id }) else { return false }
        return row.state == item.state && (!matchingPorts || row.ports == item.ports)
    }

    private func matches(_ parts: [String]) -> Bool {
        query.isEmpty || parts.contains { $0.localizedCaseInsensitiveContains(query) }
    }

    func pollContainers(on connection: SSHSession, revision: UUID) async {
        await containers.poll(every: 8, revision: revision, freshFor: 8) {
            try await ContainerRow.parse(connection.read(Debian.containers))
        }
    }

    func pollResources(on connection: SSHSession, revision: UUID) async {
        let current = section
        await resources.poll(every: 30, revision: revision, freshFor: 30) {
            try await DockerResource.parse(connection.read(current.list), section: current)
        }
    }

    func resetChecks() {
        checkID = nil
        checking = false
        updates.removeAll()
    }

    func toggleChecks() {
        if checking {
            checkID = nil
            checking = false
        } else if section == .images {
            checkID = UUID()
            checking = true
        }
    }

    func checkImages(on connection: SSHSession) async {
        guard section == .images, checking, let token = checkID else { return }
        updates.removeAll()
        defer { if token == checkID { checking = false; checkID = nil } }
        for item in resources.value ?? [] {
            guard !Task.isCancelled, token == checkID else { return }
            let result: ImageUpdate
            do {
                let output = try await connection.execute(ImageUpdate.command(item.reference), timeout: 40)
                result = ImageUpdate.parse(output)
            } catch { result = .unknown(error.localizedDescription) }
            guard !Task.isCancelled, token == checkID else { return }
            updates[item.id] = result
        }
    }

    func change(for item: DockerResource, remove: Bool) throws -> RemoteChange {
        try change(item.reference, remove: remove, title: item.name).requiring { [weak self, weak resources] in
            guard let resources, self?.resources === resources, resources.error == nil else { return false }
            return resources.value?.contains { $0.id == item.id } == true
        }
    }

    func change(_ value: String, remove: Bool, title: String? = nil) throws -> RemoteChange {
        let action = remove ? tr("Delete") : section == .images ? tr("Pull") : tr("Create")
        var detail = "Docker · \(section.title)"
        if remove && section == .volumes { detail += tr("\nAll data in this volume will be permanently lost.") }
        return RemoteChange(title: "\(action) \(title ?? value)?", detail: detail,
                            command: try section.change(value, remove: remove), destructive: remove)
    }

    func inspect(_ item: ContainerRow, edit: Bool, on connection: SSHSession, workspace: Workspace,
                 open: @escaping @MainActor (ContainerDeployment) -> Void) {
        inspecting = true
        workspace.runRead(on: connection) { [self] in
            defer { inspecting = false }
            let info = try await ContainerDeployment(item, raw: connection.execute(ContainerDeployment.inspect(item.id)))
            try Task.checkCancellation()
            guard section == .containers else { return }
            if edit { open(info) }
            else { workspace.propose { try info.change() } }
        }
    }
}
