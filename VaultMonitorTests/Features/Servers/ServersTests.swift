import XCTest
@testable import VaultMonitor

final class ServersTests: XCTestCase {
    func testRecoveryAndPower() {
        XCTAssertEqual([1,2,3,4,5,32].map(RecoveryStatus.delay), [1,2,4,8,12,12])
        XCTAssertTrue(RecoveryStatus.transient("Connect to host vault: Connection refused"))
        XCTAssertFalse(RecoveryStatus.transient("Permission denied (publickey)"))
        XCTAssertFalse(RecoveryStatus.transient("REMOTE HOST IDENTIFICATION HAS CHANGED!"))
        XCTAssertNil(ServerUtility.hardware.powerCommand)
        XCTAssertEqual(ServerUtility.poweroff.powerCommand,"systemctl --no-ask-password --no-block poweroff")
        XCTAssertEqual(ServerUtility.reboot.powerCommand,"systemctl --no-ask-password --no-block reboot")
    }
}
