import XCTest
@testable import VaultMonitor

final class DockerViewModelTests: XCTestCase {
    @MainActor func testExitDetailsAreLocalizedAndRawStatusRemainsSearchable() {
        let previous = Localization.shared.selection.language
        defer { Localization.shared.select(previous) }
        let docker = DockerViewModel()
        func stopped(_ status: String) -> ContainerRow {
            ContainerRow(id: "0123456789ab", name: "worker", image: "worker:2", state: "exited", status: status, ports: "")
        }
        let item = stopped("Exited (137) 3 hours ago")
        docker.containers.value = [item]
        Localization.shared.select(.ru)
        XCTAssertEqual(item.runtimeTitle, "Код выхода 137 · 3 часа назад")
        for search in ["код выхода", "3 часа", "Exited (137)"] {
            docker.query = search
            XCTAssertEqual(docker.visibleContainers.first?.id, item.id)
        }
        Localization.shared.select(.en)
        XCTAssertEqual(item.runtimeTitle, "Exit code 137 · 3 hours ago")
        XCTAssertEqual(stopped("Exited (0)").runtimeTitle, "Exit code 0")
        let unknown = "Exited (1) with an unexpected error"
        XCTAssertEqual(stopped(unknown).runtimeTitle, unknown)
    }

    @MainActor func testPortLinksTrackBindingsIndependentlyOfHealthAndState() throws {
        let docker = DockerViewModel()
        func item(_ ports: String, _ state: String = "running") -> ContainerRow {
            ContainerRow(id: "0123456789ab", name: "web", image: "app/web:2", state: state,
                         status: state == "running" ? "Up 3 hours (unhealthy)" : "Exited (0)", ports: ports)
        }
        let web = item("0.0.0.0:8080->80/tcp, :::8080->80/tcp")
        XCTAssertEqual(PublishedPort.parse(web.ports).map(\.title), ["8080 → 80/tcp"])
        XCTAssertEqual(web.displayStatus.kind, .active)
        XCTAssertEqual(web.healthStatus?.kind, .failure)
        docker.containers.value = [web]
        XCTAssertTrue(docker.isCurrent(web, matchingPorts: true))
        docker.containers.value = [item("0.0.0.0:8081->80/tcp")]
        XCTAssertFalse(docker.isCurrent(web, matchingPorts: true))
        XCTAssertTrue(docker.isCurrent(web))
        docker.containers.value = [item("", "exited")]
        XCTAssertFalse(docker.isCurrent(web))
        XCTAssertNil(docker.visibleContainers.first?.healthStatus)
        docker.runningOnly = true
        XCTAssertTrue(docker.visibleContainers.isEmpty)
    }

    @MainActor func testFilterAndSectionState() throws {
        let docker = DockerViewModel()
        docker.containers.value = [
            ContainerRow(id: "1", name: "web", image: "nginx:stable", state: "running", status: "Up", ports: "80/tcp"),
            ContainerRow(id: "2", name: "old", image: "nginx:latest", state: "exited", status: "Exited", ports: "")
        ]
        docker.query = "NGINX"
        XCTAssertEqual(docker.visibleContainers.map(\.id), ["1", "2"])
        docker.runningOnly = true
        XCTAssertEqual(docker.visibleContainers.map(\.id), ["1"])
        docker.section = .images
        XCTAssertTrue(docker.query.isEmpty)
        docker.resources.value = [DockerResource(name: "test", reference: "test", subtitle: "stable", detail: "10 MB")]
        docker.query = "10 mb"
        XCTAssertEqual(docker.visibleResources.count, 1)
        docker.name = "test"
        docker.toggleChecks()
        XCTAssertTrue(docker.checking)
        docker.section = .volumes
        XCTAssertNil(docker.checkID)
        XCTAssertFalse(docker.checking)
        XCTAssertTrue(docker.visibleResources.isEmpty)
        XCTAssertTrue(docker.name.isEmpty)
        let change = try docker.change("data", remove: true)
        XCTAssertTrue(change.destructive)
        XCTAssertEqual(change.command, "docker volume rm -- data")
        XCTAssertThrowsError(try docker.change("../bad", remove: false))
    }
}
