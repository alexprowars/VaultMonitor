import XCTest
@testable import VaultMonitor

final class PackagesTests: XCTestCase {
    func testAPTMultiArchAndRemovedPackages() throws {
        let text = """
        installed\tlibc6:amd64\t2.40\tamd64
        installed\tlibc6:i386\t2.40\ti386
        config-files\tobsolete\t1.1\tall
        installed\thtop\t3.1\tamd64
        ---upgrades---
        Listing...
        libc6/stable-security 2.41 amd64 [upgradable from: 2.40]
        """
        let rows = try PackageRow.parse(text)
        XCTAssertEqual(rows.count, 3)
        XCTAssertEqual(rows[0].update, "2.41")
        XCTAssertNil(rows[1].update)
        XCTAssertNil(rows[2].update)
        XCTAssertThrowsError(try PackageRow.parse("dpkg failed"))
    }
}
