import XCTest
@testable import VaultMonitor

final class SambaProtocolTests: XCTestCase {
    func testSMBVersions() {
        XCTAssertEqual(SMBDialect.canonical("SMB3"),"SMB3_11")
        XCTAssertTrue(SMBDialect.valid("SMB2_02","SMB3_11"))
        XCTAssertFalse(SMBDialect.valid("SMB3_02","SMB2_10"))
        XCTAssertFalse(SMBDialect.valid("NT1","SMB3_11"))
    }
}
