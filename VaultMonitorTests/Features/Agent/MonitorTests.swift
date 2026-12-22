import XCTest
@testable import VaultMonitor

final class MonitorTests: XCTestCase {
    let guest = "017fd297-0ae9-450d-bdeb-12481d869ce1"
    private func sample(_ time: Double, _ value: Double?, segment: Int64 = 1) -> MonitorSample {
        MonitorSample(date: Date(timeIntervalSince1970: time), segment: segment,
                      values: [value, 1, 2, nil, nil, nil, nil, nil, nil])
    }

    func testHistoryWireFormatBoundsAndIdentity() throws {
        for period in MonitorPeriod.allCases where period != .live {
            let input = try MonitorRequest(series: guest, period: period).input()
            XCTAssertEqual(input.last, 10)
            let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: input) as? [String: Any])
            XCTAssertEqual(Set(fields.keys), ["action", "series", "hours"])
            XCTAssertEqual(fields["hours"] as? Int, period.rawValue)
        }
        XCTAssertThrowsError(try MonitorRequest(series: "../other", period: .day).input())
        XCTAssertThrowsError(try MonitorRequest(series: "host", period: .live).input())
        let query = MonitorRequest(series: "host", period: .hour)
        let data = """
        {"series":"host","state":"active","hours":1,"retention":30,
        "history":{"now":1800000000000,"step":60000,"points":[
          {"time":1799999999000,"segment":1,"values":[33,12,16,1040,512,600,700,7,null]}
        ]}}
        """
        let point = try XCTUnwrap(query.decode(data).history?.points.first)
        XCTAssertEqual(point[.cpu], 33)
        XCTAssertEqual(point[.received], 600)
        XCTAssertEqual(point[.readOps], 7)
        XCTAssertNil(point[.writeOps])
        XCTAssertThrowsError(try MonitorRequest(series: guest, period: .hour).decode(data))
        XCTAssertThrowsError(try MonitorRequest(series: "host", period: .week).decode(data))
        XCTAssertThrowsError(try query.decode(data.replacingOccurrences(of: "1799999999000", with: "1800000000001")))
        XCTAssertThrowsError(try query.decode(data.replacingOccurrences(of: "7,null]", with: "7]")))
    }

    func testGapsRebootsAndUnavailableMetricsBreakLines() {
        let points = [sample(5, 1), sample(10, 0), sample(15, nil), sample(20, 5), sample(25, 4, segment: 2), sample(60, 5, segment: 2)]
        let trace = MonitorTrace(.cpu, samples: points, step: 5000)
        XCTAssertEqual(trace.points.map(\.value), [1, 0, 5, 4, 5])
        XCTAssertEqual(trace.points.map(\.line), [1, 1, 2, 3, 4])
        XCTAssertTrue(MonitorTrace(.read, samples: points, step: 5000).points.isEmpty)
    }

    func testOverviewTailAccountsForBootClockOffsetAndDuplicates() {
        let points = [sample(100, 1), sample(160, 2, segment: 2), sample(220, 3, segment: 2), sample(280, 4, segment: 2)]
        let history = MonitorHistory(now: 280_000, step: 60000, points: points)
        let received = Date(timeIntervalSince1970: 1280)
        let before = received.addingTimeInterval(-2)
        let recent = history.tail(before: before, uptime: 1000, received: received)
        XCTAssertEqual(recent.map(\.time), [1160000, 1220000])
        XCTAssertTrue(history.tail(before: before, uptime: 20, received: received).isEmpty)
    }

    func testAgentlessAndStoppedStates() throws {
        let request = MonitorRequest(series: "host", period: .hour)
        for state in ["absent", "upgrade", "denied", "inactive", "failed"] {
            let result = try request.decode("""
            {"series":"host","state":"\(state)","hours":1,"retention":30}
            """)
            XCTAssertNil(result.history)
            XCTAssertNotNil(result.message)
        }
    }

    func testPreviewRequiresAPNGAndScreenRequestIsReadOnly() throws {
        XCTAssertThrowsError(try GuestPreview.decode(Data("invalid".utf8)))
        XCTAssertThrowsError(try VMRequest(.screen).change())
        XCTAssertThrowsError(try VMRequest(.guestInfo).change())
        let png = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M/wHwAF/gL+X2NDWQAAAABJRU5ErkJggg=="))
        XCTAssertEqual(try GuestPreview.decode(png).width, 1)
    }
}
