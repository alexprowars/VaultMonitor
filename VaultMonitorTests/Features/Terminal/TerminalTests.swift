import XCTest
@testable import VaultMonitor

final class TerminalTests: XCTestCase {
    @MainActor func testTerminalSelectionAndNumbering() {
        let terminal = TerminalTabs()
        let first = terminal.active.id
        terminal.open(title: "db", command: "echo test")
        let container = terminal.active.id
        terminal.open()
        let last = terminal.active.id
        XCTAssertEqual(terminal.active.title, "SSH 2")
        terminal.select(container)
        XCTAssertFalse(terminal.close(first))
        XCTAssertEqual(terminal.active.command, "echo test")
        XCTAssertFalse(terminal.close(container))
        XCTAssertEqual(terminal.active.id, last)
        XCTAssertFalse(terminal.close(first))
        XCTAssertTrue(terminal.close(last))
        XCTAssertEqual(terminal.tabs.count, 1)
        XCTAssertEqual(terminal.active.title, "SSH 1")
        XCTAssertNotEqual(terminal.active.id, first)
        XCTAssertNil(terminal.active.shell.view)
    }

    @MainActor func testDockRequiresActiveConnection() {
        let offline = Workspace()
        offline.setTerminalDocked(true)
        XCTAssertFalse(offline.terminalDocked)
        XCTAssertNil(offline.terminal.active.shell.view)
    }
}
