import XCTest
@testable import VaultMonitor

@MainActor
final class ConfigHistoryTests: XCTestCase {
    func testRestoreAlwaysReviewsServerBytesAndKeepsValidation() throws {
        let path = "/etc/php/8.4/cli/php.ini"
        let row = ConfigVersion(id: "a1", path: path, kind: "cli", time: 0, size: 12)
        let preview = ConfigVersion.Preview(text: "memory_limit=64M", kind: "cli", previous: "memory_limit=128M", project: nil)
        let draft = try row.draft(preview)
        XCTAssertEqual(draft.check?.kind, "cli")
        XCTAssertEqual(draft.version, "a1")
        XCTAssertNotNil(draft.review)
        let request = try ConfigRequest.write(draft.document, text: draft.text, check: XCTUnwrap(draft.check), version: draft.version)
        XCTAssertEqual(request.previous, preview.previous)
        XCTAssertEqual(request.action, "restore")
        XCTAssertEqual(request.path, path)
        XCTAssertEqual(request.text, preview.text)
        XCTAssertEqual(ConfigurationCheck.inferred("/etc/php/8.4/fpm/php.ini")?.kind, "fpm")
        XCTAssertEqual(ConfigurationCheck.inferred("/etc/php/8.4/fpm/pool.d/shop.conf")?.kind, "fpm")
        XCTAssertNil(ConfigurationCheck.inferred("/etc/php/8.4/cli/../php.ini"))
        XCTAssertNil(ConfigurationCheck.inferred("/etc/nginx/sites-available/../nginx.conf"))
        XCTAssertThrowsError(try row.draft(.init(text: "new", kind: "fpm", previous: "old", project: nil)))
        XCTAssertThrowsError(try row.draft(.init(text: "same", kind: "cli", previous: "same", project: nil)))
    }

    func testComposeCreationAndImport() throws {
        let vm = ComposeCreatorModel()
        vm.name = "invalid name"
        XCTAssertThrowsError(try vm.makeDraft(existing: []))
        vm.name = "demo"
        let draft = try vm.makeDraft(existing: [])
        let validation = try ConfigRequest.write(draft.document, text: draft.text, check: XCTUnwrap(draft.check), test: true)
        XCTAssertEqual(validation.path, "/srv/demo/compose.yaml")
        XCTAssertTrue(validation.createProject)
        XCTAssertEqual(validation.action, "check")
        XCTAssertNil(validation.previous)
        XCTAssertTrue(draft.text.contains("127.0.0.1:8080"))
        XCTAssertThrowsError(try vm.makeDraft(existing: [ComposeProject(name: "demo", files: ["/srv/other.yaml"])]))
        vm.source = 2
        XCTAssertThrowsError(try vm.makeDraft(existing: []))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".yaml")
        defer { try? FileManager.default.removeItem(at: file) }
        try ComposeCreatorModel.cache.write(to: file, atomically: true, encoding: .utf8)
        vm.load(file)
        XCTAssertEqual(try vm.makeDraft(existing: []).text, ComposeCreatorModel.cache)
        vm.directory = "/srv/../etc"
        XCTAssertThrowsError(try vm.makeDraft(existing: []))
    }
}
