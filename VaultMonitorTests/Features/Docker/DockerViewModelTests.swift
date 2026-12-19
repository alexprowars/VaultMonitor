import XCTest
@testable import VaultMonitor

final class DockerViewModelTests: XCTestCase {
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
