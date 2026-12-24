import XCTest
@testable import VaultMonitor

final class DockerTests: XCTestCase {
    func testContainerDecoding() throws {
        let rows = try ContainerRow.parse(#"{"ID":"0123456789ab","Names":"web","State":"running","Image":"nginx:stable","Status":"Up 2 hours","Ports":"80/tcp"}"#)
        XCTAssertEqual(rows.first?.name, "web")
        XCTAssertEqual(rows.first?.state, "running")
        XCTAssertTrue(try ContainerRow.parse("").isEmpty)
        XCTAssertThrowsError(try ContainerRow.parse("bad json"))
    }

    func testDockerCommandsAndMeasurements() throws {
        let image = try DockerResource.parse(#"{"ID":"sha256:0123456789ab","Repository":"local:5000/web","Tag":"v1"}"#, section: .images)
        XCTAssertEqual(image.first?.reference, "local:5000/web:v1")
        XCTAssertEqual(try DockerSection.images.change("local:5000/web:v1", remove: false), "docker image pull -- local:5000/web:v1")
        XCTAssertEqual(try DockerSection.volumes.change("backup", remove: true), "docker volume rm -- backup")
        XCTAssertEqual(try DockerSection.networks.change("backend", remove: false), "docker network create -- backend")
        for value in ["-f", "name;id", "a b", "foo\nbar", "a$HOME", ""] {
            for section in DockerSection.allCases { XCTAssertThrowsError(try section.change(value, remove: true)) }
            XCTAssertThrowsError(try Debian.containerShell(id: value))
        }
        let output = #"{"ID":"0123456789ab","CPUPerc":"158.7%","MemPerc":"7.2%"}"#
        XCTAssertEqual(DockerSample.parse(output).first?.cpu, 158.7)
        XCTAssertTrue(DockerSample.parse(output.replacingOccurrences(of: "7.2%", with: "NaN%")).isEmpty)
    }

    func testComposeAndStandaloneUpdate() throws {
        let item = ContainerRow(id: "123456789abc", name: "example", image: "app:2", state: "running", status: "", ports: "")
        let raw = "\"app:2\"\n" + #"{"com.docker.compose.project":"web","com.docker.compose.service":"app","com.docker.compose.project.config_files":"/srv/project's files/compose.yml,/srv/overrides.yml"}"#
        let service = try ContainerDeployment(item, raw: raw)
        let update = try service.change()
        XCTAssertTrue(update.command.contains("config --quiet && cd "))
        XCTAssertTrue(update.command.contains("--no-deps app"))
        XCTAssertTrue(update.command.contains("project'\\''s files"))
        XCTAssertThrowsError(try service.change(environment: []))
        XCTAssertThrowsError(try service.project?.change(.update, service: "--bad"))
        XCTAssertThrowsError(try ComposeProject(name: "web;date", files: ["/srv/app.yml"]).prefix)
        let standalone = try ContainerDeployment(item, raw: "\"app:2\"\nnull")
        let vars = try EnvironmentField.parse(#"["NAME=hidden=test","EMPTY="]"#)
        XCTAssertTrue(vars.allSatisfy { !$0.visible })
        let change = try standalone.change(environment: vars)
        XCTAssertFalse((change.detail + change.command).contains("hidden=test"))
        XCTAssertTrue(String(decoding: try XCTUnwrap(change.input), as: UTF8.self).contains("hidden=test"))
        XCTAssertThrowsError(try EnvironmentField.serialize(vars + vars))
        XCTAssertThrowsError(try ContainerDeployment.environment("-id"))
        XCTAssertNotNil(try standalone.change().input)
    }

    func testContainerCommandUsesStandardInput() throws {
        var draft = ContainerDraft(name: "docs", image: "nginx:stable")
        draft.ports = [.init(host: "8080", target: "80")]
        draft.mounts = [.init(volume: "docs", target: "/data dir", readOnly: true)]
        draft.environment = [.init(key: "APP_TOKEN", value: "private=123")]
        draft.arguments = "example\nit's one argument"
        let change = try draft.change()
        XCTAssertTrue(change.command.contains("127.0.0.1:8080:80/tcp"))
        XCTAssertTrue(change.command.contains("'docs:/data dir:ro'"))
        XCTAssertTrue(change.command.contains(RemoteTool.quoted("it's one argument")))
        XCTAssertTrue(change.command.contains("docker container start"))
        XCTAssertFalse((change.command + change.detail).contains("private=123"))
        XCTAssertEqual(change.input, Data("APP_TOKEN=private=123\n".utf8))
        draft.start = false
        XCTAssertFalse(try draft.change().command.contains("container start"))
        draft.ports.append(.init(host: "8080", target: "90"))
        XCTAssertThrowsError(try draft.change())
        draft.ports = [.init(host: "65536", target: "1")]
        XCTAssertThrowsError(try draft.change())
        draft.ports = []
        draft.mounts[0].volume = "/"
        XCTAssertThrowsError(try draft.change())
        draft.mounts = []
        draft.environment[0].value = "bad\nNEW=x"
        XCTAssertThrowsError(try draft.change())
        draft.environment = []
        draft.name = "--bad"
        XCTAssertThrowsError(try draft.change())
    }

    func testCleanupUsesReviewedObjectsOnly() throws {
        struct Request: Decodable {
            let action: String
            let items: [DockerCandidate]
        }
        let row = DockerCandidate(kind: "volume", key: "backup", name: "backup", stamp: "123", bytes: 1024)
        let network = DockerCandidate(kind: "network", key: "net1", name: "backup", stamp: "456", bytes: 0)
        XCTAssertThrowsError(try DockerTools.cleanup([]))
        XCTAssertThrowsError(try DockerTools.cleanup([row,row]))
        let action = try DockerTools.cleanup([row, network])
        XCTAssertTrue(action.destructive)
        XCTAssertTrue(action.detail.contains("backup"))
        let request = try JSONDecoder().decode(Request.self, from: action.pythonRequest(.docker))
        XCTAssertEqual(request.action, "cleanup")
        XCTAssertEqual(request.items, [row, network])
    }

    func testPublishedPortLinkTargets() throws {
        let server = Server(name: "Vault", host: "debian.example", user: "alice")
        let http = try XCTUnwrap(PublishedPort.parse("0.0.0.0:1234->8080/tcp").first)
        XCTAssertEqual(http.preferredAddress(server)?.absoluteString, "http://debian.example:1234/")
        XCTAssertEqual(http.address(server, secure: true)?.scheme, "https")
        for spec in ["0.0.0.0:8443->443/tcp", "[::]:443->8443/tcp"] {
            let port = try XCTUnwrap(PublishedPort.parse(spec).first)
            XCTAssertEqual(port.preferredAddress(server)?.scheme, "https")
            XCTAssertEqual(port.address(server, secure: false)?.scheme, "http")
        }
        let local = try XCTUnwrap(PublishedPort.parse("127.0.0.1:8000->80/tcp").first)
        XCTAssertNil(local.preferredAddress(server))
        XCTAssertEqual(local.preferredAddress(Server(name: "Local", host: "localhost", user: "alice"))?.host, "localhost")
    }

    func testPublishedPortsAndLimits() throws {
        let ports = PublishedPort.parse("80/tcp, 0.0.0.0:8080->80/tcp, [::]:8080->80/tcp, 127.0.0.1:8082-8083->81-82/tcp, 0.0.0.0:53->53/udp")
        XCTAssertEqual(ports.map(\.host),[8080,8082,8083])
        let server = Server(name:"Vault",host:"debian.example",user:"alice")
        XCTAssertEqual(ports.first?.address(server,secure:false)?.absoluteString,"http://debian.example:8080/")
        XCTAssertNil(ports.last?.address(server,secure:false))
        let limits = try ContainerResources.values(cpu:"1,5",memory:"384")
        XCTAssertEqual(limits.0,1_500_000_000)
        XCTAssertEqual(limits.1,402653184)
        XCTAssertThrowsError(try ContainerResources.values(cpu:"nan",memory:""))
        XCTAssertThrowsError(try ContainerResources.values(cpu:"",memory:"1"))
    }

    func testRegistryComparisonWithoutPulling() throws {
        let a = "sha256:" + String(repeating: "a", count: 64)
        let b = "sha256:" + String(repeating: "b", count: 64)
        let local = "[\"nginx@\(a)\"]\n"
        XCTAssertEqual(ImageUpdate.parse(local + "Digest: \(a)"), .current)
        XCTAssertEqual(ImageUpdate.parse(local + "Digest: \(b)\n  Name: nginx@\(a)"), .current)
        XCTAssertEqual(ImageUpdate.parse(local + "Digest: \(b)"), .available)
        XCTAssertEqual(ImageUpdate.parse(local + "{\"Descriptor\":{\"digest\":\"\(a)\"}}"), .current)
        guard case .unknown = ImageUpdate.parse("[]\nDigest: \(a)") else { return XCTFail("No local digest") }
        XCTAssertFalse(try ImageUpdate.command("nginx:stable").contains("pull"))
        XCTAssertThrowsError(try ImageUpdate.command("image:tag; echo"))
        XCTAssertThrowsError(try ImageUpdate.command(a))
    }
}
