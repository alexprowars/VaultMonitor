import XCTest
@testable import VaultMonitor

final class VNCFileTests: XCTestCase {
    func testGuestAskpassDeliversEachReplyOnce() async throws {
        let directory = try SocketDirectory()
        defer { withExtendedLifetime(directory) {} }
        let pipe = try PassphrasePipe(in: directory.path, purpose: .guest)
        defer { pipe.close() }
        for (question, response) in [("Enter passphrase for key '/test/key': ", #" $test\key"#),
                                     ("debian@192.168.10.3's password: ", "test ' пароль ")] {
            let helper = try Command(pipe.helper, [question])
            for _ in 0..<100 where !pipe.requested { try await Task.sleep(for: .milliseconds(20)) }
            XCTAssertEqual(try pipe.takePrompt(), question)
            XCTAssertFalse(pipe.requested)
            try pipe.send(response)
            let output = try await helper.result(timeout: 3).checked()
            XCTAssertEqual(output, response + "\n")
        }
        XCTAssertThrowsError(try pipe.send("one\ntwo"))
    }

    func testGuestLoginPrompts() throws {
        XCTAssertEqual(try VMFilePrompt("debian@192.168.10.3's password: "), .password)
        XCTAssertEqual(try VMFilePrompt("Enter passphrase for key '/test/key': "), .passphrase("'/test/key'"))
        let fingerprint = "SHA256:" + String(repeating: "a", count: 43)
        let prompt = "The authenticity of host 'vm' can't be established.\nED25519 key fingerprint is \(fingerprint).\n"
        XCTAssertEqual(try VMFilePrompt(prompt), .trust(fingerprint))
        for invalid in ["", "Arbitrary server message", "Password:", "The authenticity of host 'unknown'", "Verify \(fingerprint)"] {
            XCTAssertThrowsError(try VMFilePrompt(invalid))
        }
    }
}
