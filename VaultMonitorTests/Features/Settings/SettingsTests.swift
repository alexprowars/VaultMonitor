import XCTest
@testable import VaultMonitor

final class SettingsTests: XCTestCase {
    func testSidebarPreferences() {
        let pages = SidebarPreferences.pages + [.servers]
        XCTAssertEqual(pages.count, Page.allCases.count)
        XCTAssertEqual(Set(pages), Set(Page.allCases))
        let hidden = SidebarPreferences.updating("", id: Page.files.rawValue, visible: false)
        XCTAssertFalse(SidebarPreferences.visible("Files", in: hidden))
        XCTAssertTrue(SidebarPreferences.visible("Servers", in: hidden))
        XCTAssertEqual(SidebarPreferences.updating(hidden, id: "Files", visible: false), hidden)
        let two = SidebarPreferences.updating(hidden, id: SidebarPreferences.keys, visible: false)
        XCTAssertFalse(SidebarPreferences.visible(SidebarPreferences.keys, in: two))
        XCTAssertEqual(SidebarPreferences.updating(two, id: SidebarPreferences.keys, visible: true), hidden)
    }
}
