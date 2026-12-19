import XCTest
@testable import VaultMonitor

final class LogsTests: XCTestCase {
    func testJournalRows() {
        let event = LogEntry.journal(#"{"PRIORITY":"3","SYSLOG_IDENTIFIER":"db","MESSAGE":"Disk full","__REALTIME_TIMESTAMP":"1234567890000000"}"#)
        XCTAssertEqual(event.source, "db")
        XCTAssertTrue(event.matches("FULL"))
        XCTAssertFalse(event.matches("nginx"))
        XCTAssertEqual(event.priority, 3)
        XCTAssertEqual(event.date?.timeIntervalSince1970, 1234567890)
        XCTAssertEqual(LogEntry.journal(#"{"MESSAGE":[97,98,99]}"#).message, "abc")
        XCTAssertEqual(LogEntry.journal("plain text").message, "plain text")
    }
}
