import XCTest
@testable import VaultMonitor

final class FileStoreTests: XCTestCase {
    func testLocalFileGuardrails() throws {
        let temp = try SocketDirectory()
        defer { withExtendedLifetime(temp) {} }
        let dir = temp.path
        let store = try FileStore(nil)
        let path = dir + "/sample.conf"
        let bytes = Data("a=1\r\n# test\n".utf8)
        try store.save(path, data: bytes, expected: nil)
        XCTAssertEqual(try store.document(path).text, "a=1\r\n# test\n")
        XCTAssertThrowsError(try store.save(path, data: bytes, expected: nil))
        XCTAssertThrowsError(try store.save(path, data: bytes, expected: Data("old".utf8)))
        XCTAssertThrowsError(try store.save(path, data: Data([0,1]), expected: bytes))
        try store.chmod(path, mode: 0o640)
        try store.save(path, data: Data("a=2".utf8), expected: bytes)
        XCTAssertEqual(try store.stat(path).permissions, "640")
        let link = dir + "/link"
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: path)
        XCTAssertThrowsError(try store.document(link))
        XCTAssertThrowsError(try store.chmod(link, mode: 0o777))
        XCTAssertThrowsError(try store.transfer(store.stat(link), to: store, folder: dir) { _,_ in })
        XCTAssertEqual(try store.list(dir).entries.count, 2)
    }
}
