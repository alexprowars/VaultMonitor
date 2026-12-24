import XCTest
import SwiftUI
@testable import VaultMonitor

final class NetworkTests: XCTestCase {
    @MainActor func testTabsStayInPlaceWithoutSearch() async throws {
        let workspace = Workspace()
        workspace.sections.software.value = try ServerSoftware("ID=debian\npkg=iproute2\npkg=ufw\nVM_SOFTWARE_END")
        let vm = workspace.sections.network
        let previous = Localization.shared.selection.language
        defer { Localization.shared.select(previous) }
        func segmentedControl(in view: NSView) -> NSSegmentedControl? {
            if let control = view as? NSSegmentedControl { return control }
            for child in view.subviews where !child.isHidden {
                if let control = segmentedControl(in: child) { return control }
            }
            return nil
        }
        for language in [AppLanguage.ru, .en] {
            Localization.shared.select(language)
            // Narrowest inline inspector, minimum window, and a regular window.
            for width: CGFloat in [672, 761, 1017] {
                let bar = NetworkToolbar(vm: vm).frame(width: width).environment(workspace).environment(\.useLiquidGlass, false)
                let host = NSHostingView(rootView: bar)
                let frame = NSRect(x: 0, y: 0, width: width, height: LayoutMetrics.buttonHeight)
                let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
                window.contentView = host
                defer { window.contentView = nil }
                var previousFrame: NSRect?
                for tab in NetworkTab.allCases {
                    vm.section = tab
                    try await Task.sleep(for: .milliseconds(30))
                    host.layoutSubtreeIfNeeded()
                    let control = try XCTUnwrap(segmentedControl(in: host))
                    // Compare rendered edges after AppKit scales the native segmented control.
                    let rect = host.backingAlignedRect(control.convert(control.bounds, to: host), options: .alignAllEdgesNearest)
                    XCTAssertEqual(control.segmentCount, NetworkTab.allCases.count)
                    XCTAssertEqual(host.fittingSize.height, frame.height, accuracy: 0.5)
                    XCTAssertEqual(rect.height, LayoutMetrics.toolbarItemHeight)
                    XCTAssertGreaterThanOrEqual(rect.minX, -0.5)
                    XCTAssertGreaterThanOrEqual(width - rect.maxX, 110)
                    if let previousFrame { XCTAssertEqual(rect, previousFrame, "\(language) \(width) \(tab)") }
                    previousFrame = rect
                }
            }
        }
    }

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
