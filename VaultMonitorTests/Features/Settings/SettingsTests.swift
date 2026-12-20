import XCTest
import SwiftUI
@testable import VaultMonitor

final class SettingsTests: XCTestCase {
    @MainActor func testSystemColorsAndNavigationContrastInBothAppearances() {
        var environment = EnvironmentValues()
        for scheme in [ColorScheme.light, .dark] {
            environment.colorScheme = scheme
            let canvas = Palette.canvas.resolve(in: environment)
            let sidebar = Palette.sidebar.resolve(in: environment)
            let panel = Palette.panel.resolve(in: environment)
            let selection = Palette.selection.resolve(in: environment)
            XCTAssertEqual(canvas, Color(nsColor: .windowBackgroundColor).resolve(in: environment))
            XCTAssertEqual(Palette.accent.resolve(in: environment),
                           Color(nsColor: .controlAccentColor).resolve(in: environment))
            XCTAssertEqual(Palette.text.resolve(in: environment), Color(nsColor: .labelColor).resolve(in: environment))
            XCTAssertEqual(panel.opacity, 1)
            XCTAssertEqual(sidebar.opacity, 1)
            XCTAssertLessThan(sidebar.red, canvas.red)
            XCTAssertEqual(panel.red > canvas.red, scheme == .dark)
            XCTAssertEqual(selection.red > sidebar.red, scheme == .dark)
            XCTAssertGreaterThan(selection.opacity, 0)
            for surface in [sidebar, panel, selection] {
                XCTAssertEqual(surface.red, surface.green, accuracy: 0.01)
                XCTAssertEqual(surface.green, surface.blue, accuracy: 0.01)
            }
        }
    }

    func testSidebarPreferences() {
        let pages = SidebarPreferences.pages + [.servers]
        XCTAssertEqual(pages.count, Page.allCases.count)
        XCTAssertEqual(Set(pages), Set(Page.allCases))
        let hidden = SidebarPreferences.updating("", id: Page.files.rawValue, visible: false)
        XCTAssertFalse(SidebarPreferences.visible("Files", in: hidden))
        XCTAssertTrue(SidebarPreferences.visible("Servers", in: hidden))
        XCTAssertEqual(SidebarPreferences.updating(hidden, id: "Files", visible: false), hidden)
        let two = SidebarPreferences.updating(hidden, id: Page.servers.rawValue, visible: false)
        XCTAssertFalse(SidebarPreferences.visible(Page.servers.rawValue, in: two))
        XCTAssertEqual(SidebarPreferences.updating(two, id: Page.servers.rawValue, visible: true), hidden)
    }
}
