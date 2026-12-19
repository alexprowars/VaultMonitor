import XCTest
@testable import VaultMonitor

final class NetworkTests: XCTestCase {
    func testSpeedTestListenerSelection() {
        let header = "VM_IPERF_BIND 192.0.2.1\n"
        let owner = #" users:(("iperf3",pid=123,fd=5))"#
        let row = "LISTEN 0 4096 *:5201 *:*"
        XCTAssertEqual(SpeedTestPort.parse(header, port: 5201), .free)
        XCTAssertEqual(SpeedTestPort.parse(header + row + owner, port: 5201), .iperf)
        XCTAssertEqual(SpeedTestPort.parse(header + row, port: 5201), .hidden)
        XCTAssertEqual(SpeedTestPort.parse(header + row + owner, port: 5202), .free)
        XCTAssertEqual(SpeedTestPort.parse(header + "LISTEN 0 128 127.0.0.1:5201 0.0.0.0:*" + owner, port: 5201), .free)
        XCTAssertEqual(SpeedTestPort.parse(header + row + owner.replacingOccurrences(of:"iperf3",with:"nginx"), port:5201), .occupied("nginx"))
        XCTAssertEqual(SpeedTestPort.parse("VM_IPERF_BIND 2001:db8::1\ntcp LISTEN 0 10 [::]:5201 [::]:*" + owner,port:5201), .iperf)
        XCTAssertEqual(SpeedTestPort.parse("ss: not found",port:5201), .unavailable)
        XCTAssertEqual(SpeedTestPort.iperf.plan(existingOnly:false), .direct)
        XCTAssertEqual(SpeedTestPort.free.plan(existingOnly:false), .confirmTemporary)
        XCTAssertEqual(SpeedTestPort.hidden.plan(existingOnly:false), .blocked)
        XCTAssertEqual(SpeedTestPort.hidden.plan(existingOnly:true), .direct)
        XCTAssertEqual(SpeedTestPort.unavailable.plan(existingOnly:true), .direct)
        XCTAssertEqual(SpeedTestPort.occupied("nginx").plan(existingOnly:true), .blocked)
    }

    func testSpeedTestListenerRace() throws {
        let message = "iperf3: error - unable to start listener for connections: Address already in use\n\niperf3: exiting"
        XCTAssertThrowsError(try SpeedTestPort.checkListenerExit(.init(code:1,output:"",error:message))) {
            XCTAssertTrue($0 is SpeedTestPort.Conflict)
        }
        XCTAssertThrowsError(try SpeedTestPort.checkListenerExit(.init(code:127,output:"",error:"iperf3: not found"))) {
            XCTAssertEqual($0.localizedDescription, "iperf3: not found")
        }
        try SpeedTestPort.checkListenerExit(.init(code:0,output:"",error:""))
    }

    func testMetrics() throws {
        let memory = RedisMemory("# Memory\r\nused_memory:4096\r\nmem_fragmentation_ratio:1.04\r\nbad:NaN\r\n")
        XCTAssertEqual(memory.values, ["used_memory":4096,"mem_fragmentation_ratio":1.04])
        XCTAssertEqual(try SpeedTest.parse(#"{"end":{"sum_received":{"bits_per_second":950500000}}}"#),950.5)
        XCTAssertThrowsError(try SpeedTest.parse(#"{"error":"unreachable"}"#))
    }

    func testSocketTypes() {
        let records = SocketRow.parse("""
        tcp LISTEN 0 128 [::]:443 [::]:* users:(("nginx",pid=50,fd=4),("nginx",pid=51,fd=4))
        udp UNCONN 0 0 0.0.0.0:53 0.0.0.0:*
        tcp ESTAB 0 0 192.0.2.1:22 192.0.2.2:43434
        bad input
        """)
        XCTAssertEqual(records.map(\.listener), [true,true,false])
        XCTAssertEqual(records.first?.owners, ["nginx · 50","nginx · 51"])
        XCTAssertEqual(records.first?.local, "[::]:443")
        XCTAssertTrue(records.last?.owners.isEmpty == true)
    }
}
