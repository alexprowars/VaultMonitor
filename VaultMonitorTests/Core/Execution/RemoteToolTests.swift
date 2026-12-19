import XCTest
@testable import VaultMonitor

final class RemoteToolTests: XCTestCase {
    func testBundledScriptsMatchTheirSources() throws {
        let root = TestProject.root.appending(path: "Scripts")
        let urls = try XCTUnwrap(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
        var sources = [String: String]()
        for case let file as URL in urls where file.pathExtension == "py" {
            let name = file.deletingPathExtension().lastPathComponent
            XCTAssertNil(sources[name], "Resource names must be unique in the app bundle")
            sources[name] = try String(contentsOf: file, encoding: .utf8)
        }
        let scripts = RemoteTool.Script.allCases
        XCTAssertEqual(Set(sources.keys), Set(scripts.flatMap(\.resources)))
        for script in scripts {
            let code = try script.resources.map { try XCTUnwrap(sources[$0]) }.joined(separator: "\n")
            XCTAssertEqual(try RemoteTool.python(script), "python3 -I -c " + RemoteTool.quoted(code))
        }
    }
}
