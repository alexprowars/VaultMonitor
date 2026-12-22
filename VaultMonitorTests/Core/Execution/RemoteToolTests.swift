import XCTest
@testable import VaultMonitor

extension RemoteChange {
    func pythonRequest(_ script: RemoteTool.Script, file: StaticString = #filePath, line: UInt = #line) throws -> Data {
        let tool = try RemoteTool.python(script)
        let bytes = try XCTUnwrap(input, file: file, line: line)
        XCTAssertEqual(command, tool.command, file: file, line: line)
        XCTAssertTrue(bytes.starts(with: tool.source), file: file, line: line)
        return Data(bytes.dropFirst(tool.source.count))
    }
}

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
            let tool = try RemoteTool.python(script)
            XCTAssertEqual(tool.source, Data(code.utf8))
            XCTAssertTrue(tool.command.hasPrefix("python3 -I -c "))
            XCTAssertLessThan(tool.command.utf8.count, 512, script.rawValue)
            XCTAssertTrue(tool.command.hasSuffix(" " + script.rawValue + " " + String(code.utf8.count)))
        }
    }

    @MainActor func testWebScriptReadsItsOwnBytesThenTheJSONRequest() async throws {
        let tool = try RemoteTool.python(.web)
        let request = try JSONEncoder().encode(["action": "targets", "extra": String(repeating: "тест'\n", count: 16000)])
        let process = try Command("/bin/sh", ["-c", tool.command], data: tool.input(request))
        let result = try await process.result()
        _ = try JSONDecoder().decode([PHPDestination].self, from: Data(result.checked().utf8))

        let truncated = try Command("/bin/sh", ["-c", tool.command], data: Data(tool.source.dropLast()))
        let failure = try await truncated.result()
        XCTAssertNotEqual(failure.code, 0)
        XCTAssertTrue(failure.error.contains("Incomplete script"))
    }
}
