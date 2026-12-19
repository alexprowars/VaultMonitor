import XCTest
@testable import VaultMonitor

final class ProcessesTests: XCTestCase {
    func testProcessesPreserveNamesAndFilterInvalidRows() {
        let rows = ProcessRow.parse("  45  www-data  12.5  2500  S+  worker process\n hello\n 12 root nan 9 R x")
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.name, "worker process")
        XCTAssertEqual(rows.first?.memory, 2500 * 1024)
        XCTAssertEqual(rows.first?.cpu, 12.5)
    }

    func testTreeFilteringCollapseAndOrphans() {
        let rows = ProcessRow.parseTree("""
        1 4 root 0.1 4123 S nginx
        0 1 root 0.1 200 S systemd
        4 20 www-data 1.0 2600 R worker
        78 19 alice 1.0 400 S other
        """)
        XCTAssertEqual(ProcessRow.tree(rows, collapsed: [], query: "").map(\.depth),[0,1,2,0])
        XCTAssertEqual(ProcessRow.tree(rows, collapsed: [4], query: "").map(\.id),[1,4,19])
        XCTAssertEqual(ProcessRow.tree(rows, collapsed: [1], query: "worker").map(\.id),[1,4,20])
        let cyclic = ProcessRow.parseTree("5 4 root 1 40 S a\n4 5 root 1 40 S b")
        XCTAssertEqual(ProcessRow.tree(cyclic,collapsed:[],query:"").count,2)
    }
}
