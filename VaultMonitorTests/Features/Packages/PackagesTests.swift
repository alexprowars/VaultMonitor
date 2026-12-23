import XCTest
@testable import VaultMonitor

final class PackagesTests: XCTestCase {
    @MainActor func testUpgradeScopeTracksChecksAndSearchAndUsesTheCurrentIndex() throws {
        let vm = PackagesViewModel()
        let rows = [
            PackageRow(name: "chromium", version: "1", architecture: "amd64", update: "2"),
            PackageRow(name: "chromium-common", version: "1", architecture: "amd64", update: "2"),
            PackageRow(name: "chromium-driver", version: "2", architecture: "amd64", update: nil),
            PackageRow(name: "libc6:i386", version: "1", architecture: "i386", update: "2")
        ]
        vm.records.value = rows
        XCTAssertNil(vm.upgradeBatch)
        vm.updates = true
        XCTAssertEqual(vm.updateCount, 3)
        let all = try XCTUnwrap(vm.upgradeBatch).command()
        XCTAssertTrue(all.contains("exec apt-get upgrade --with-new-pkgs --no-remove"))
        XCTAssertTrue(all.contains("exec sudo apt-get upgrade"))
        vm.checked = [rows[1].id, rows[3].id]
        let batch = try XCTUnwrap(vm.upgradeBatch)
        XCTAssertTrue(vm.isAvailable(batch))
        let selected = try batch.command()
        XCTAssertTrue(selected.contains("--only-upgrade -- chromium-common libc6:i386"))
        XCTAssertFalse(selected.contains(" chromium "))
        vm.query = "CHROMIUM"
        XCTAssertTrue(vm.checked.isEmpty)
        let matches = try XCTUnwrap(vm.upgradeBatch).command()
        XCTAssertTrue(matches.contains("--only-upgrade -- chromium chromium-common"))
        XCTAssertFalse(matches.contains("libc6") || matches.contains("chromium-driver"))
        for cmd in [all, selected, matches] {
            XCTAssertTrue(cmd.contains("--no-remove"))
            XCTAssertFalse(cmd.contains("-y") || cmd.contains("apt-get update"))
        }
        vm.query = "missing"
        XCTAssertNil(vm.upgradeBatch)
        vm.query = ""
        vm.records.error = "offline"
        XCTAssertFalse(vm.isAvailable(batch))
        XCTAssertNil(vm.upgradeBatch)
        vm.records.error = nil
        vm.records.value = [rows[2]]
        XCTAssertFalse(vm.isAvailable(batch))
        XCTAssertFalse(vm.isAvailable(.remove(rows[0].name)))
        XCTAssertTrue(vm.isAvailable(.remove(rows[2].name)))
        XCTAssertNil(vm.upgradeBatch)
        for invalid in [[], ["htop", "--allow-unauthenticated"], ["libc6:amd64", "bad;name"]] {
            XCTAssertThrowsError(try Debian.PackageAction.upgradeSelected(invalid).command())
        }
    }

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
