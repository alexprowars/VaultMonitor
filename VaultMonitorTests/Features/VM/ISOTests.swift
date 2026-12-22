import XCTest
@testable import VaultMonitor

final class ISOTests: XCTestCase {
    let pool = VMPool(id: "pool", stamp: "pool-token", name: "Linux", path: "/mnt/HDD/ISO", active: true,
                      auto: true, usable: true, capacity: 10000000000, available: 5000000000)
    let link = "https://downloads.example.org/install%20disk.ISO?token=abc%2F123&v=1"
    let testDigest = String(repeating: "ae42", count: 16)

    func testURLAndName() {
        XCTAssertEqual(ISORequest.suggestedName(link), "install disk.ISO")
        XCTAssertEqual(ISORequest.suggestedName("https://downloads.example.org/file?id=abc.iso"), "")
        XCTAssertNotNil(ISORequest(pool: pool, url: "https://downloads.example.org/?id=123", name: "Диск.iso", sha256: ""))
        for bad in ["../bad.iso", "/bad.iso", ".a.iso", "bad.iso ", "a\\b.iso", "extra\n.iso", "disk.qcow2",
                    String(repeating: "я", count: 126) + ".iso"] {
            XCTAssertFalse(ISORequest.validName(bad), bad)
        }
        for bad in ["", "file:///test.iso", "ftp://example.org/a.iso", "https://abc:xyz@mirror.example.org/a.iso",
                    "https://example.org/a.iso#fragment", "https://example.org:90000/path", "http://localhost/a.iso",
                    "https://example.org/a.iso\nInjected: true"] {
            XCTAssertNil(ISORequest.link(bad), bad)
        }
    }

    func testSignedURLStaysInStdinAndPoolIsPinned() throws {
        let request = try XCTUnwrap(ISORequest(pool: pool, url: link, name: "Local ISO.iso", sha256: testDigest.uppercased()))
        let script = try RemoteTool.python(.iso)
        let input = try JSONEncoder().encode(request)
        XCTAssertFalse(script.command.contains("token="))
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: input) as? [String: String])
        XCTAssertEqual(json["op"], "download")
        XCTAssertEqual(json["poolStamp"], pool.stamp)
        XCTAssertEqual(json["poolPath"], pool.path)
        XCTAssertEqual(json["url"], link)
        XCTAssertEqual(json["sha256"], testDigest)
        XCTAssertNil(ISORequest(pool: pool, url: link, name: "disk.iso", sha256: "bad"))
        XCTAssertNil(ISORequest(pool: pool, url: link, name: "disk.iso", sha256: String(repeating: "z", count: 64)))
    }

    func testCompletionUsesServerSizeAndDigest() throws {
        let request = try XCTUnwrap(ISORequest(pool: pool, url: link, name: "disk.iso", sha256: testDigest, size: 1024))
        XCTAssertFalse(ISOProgress(bytes: 0, total: nil, rate: 0, sha256: nil).confirms(request))
        XCTAssertFalse(ISOProgress(bytes: 512, total: 1024, rate: 5000, sha256: testDigest).confirms(request))
        XCTAssertFalse(ISOProgress(bytes: 512, total: 512, rate: 0, sha256: testDigest).confirms(request))
        XCTAssertFalse(ISOProgress(bytes: 1024, total: 1024, rate: 0, sha256: String(repeating: "a", count: 64)).confirms(request))
        XCTAssertTrue(ISOProgress(bytes: 1024, total: 1024, rate: 0, sha256: testDigest).confirms(request))
    }
}
