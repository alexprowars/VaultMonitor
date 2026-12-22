import XCTest
@testable import VaultMonitor

final class VNCDisplayTests: XCTestCase {
    func testOptionsAreLocalToEachProfileAndGuest() throws {
        let suite = "VNCDisplayTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let host = UUID(), guest = UUID().uuidString
        let key = VNCDisplayOptions.key(host: host, guest: guest)
        let options = VNCDisplayOptions(mode: .dynamic, retina: true, zoom: 150, quality: 8,
                                        compression: 3, fpsLimit: 30, showStats: true)
        defaults.set(try JSONEncoder().encode(options), forKey: key)
        XCTAssertEqual(VNCDisplayOptions.load(defaults, key: key), options)
        XCTAssertEqual(VNCDisplayOptions.load(defaults, key: VNCDisplayOptions.key(host: UUID(), guest: guest)), VNCDisplayOptions())
        XCTAssertEqual(VNCDisplayOptions.load(defaults, key: VNCDisplayOptions.key(host: host, guest: "other")), VNCDisplayOptions())
        for invalid in [VNCDisplayOptions(zoom: 0), VNCDisplayOptions(quality: 10),
                        VNCDisplayOptions(compression: -1), VNCDisplayOptions(fpsLimit: -1)] {
            defaults.set(try JSONEncoder().encode(invalid), forKey: key)
            XCTAssertEqual(VNCDisplayOptions.load(defaults, key: key), VNCDisplayOptions())
        }
        defaults.set(Data([0]), forKey: key)
        XCTAssertEqual(VNCDisplayOptions.load(defaults, key: key), VNCDisplayOptions())
    }

    func testMetricsBoundsAndDisplayState() throws {
        let json = """
        {"width":1920,"height":1080,"targetWidth":2560,"targetHeight":1600,"fps":24,"hasFrame":true,
         "density":2,"incoming":34965,"outgoing":1024,"resize":"waiting","resizeID":1}
        """
        let metrics = try XCTUnwrap(VNCMetrics.decode(json))
        XCTAssertEqual(metrics.resolution, "1920 × 1080")
        XCTAssertEqual(metrics.target, "2560 × 1600")
        XCTAssertTrue(metrics.summary.contains("24 FPS"))
        XCTAssertNil(VNCMetrics.decode(json.replacingOccurrences(of: "1920", with: "65536")))
        XCTAssertNil(VNCMetrics.decode(json.replacingOccurrences(of: "34965", with: "-1")))
        XCTAssertNil(VNCMetrics.decode(json.replacingOccurrences(of: "waiting", with: "unknown")))
        XCTAssertNil(VNCMetrics.decode(json + String(repeating: " ", count: 1024)))
    }

    func testScreenshotNameAndInvalidData() {
        let name = VNCScreenshot.name("../Linux: тест/\n")
        XCTAssertTrue(name.hasPrefix("Linux тест - "))
        XCTAssertTrue(name.hasSuffix(".png"))
        XCTAssertTrue(VNCScreenshot.name("../:").hasPrefix("VM - "))
        XCTAssertThrowsError(try VNCScreenshot.decode("!"))
        XCTAssertThrowsError(try VNCScreenshot.decode(Data(repeating: 0, count: 512).base64EncodedString()))
    }
}
