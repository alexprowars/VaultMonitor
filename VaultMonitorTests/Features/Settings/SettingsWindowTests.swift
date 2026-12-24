import SwiftData
import SwiftUI
import XCTest
@testable import VaultMonitor

@MainActor
final class SettingsWindowTests: XCTestCase {
    func testEscapeRestoresSectionBeforeClosingAndRespectsAuthentication() {
        let vm = SettingsViewModel()
        vm.section = .terminal
        vm.query = "Liquid Glass"
        XCTAssertEqual(vm.current, .appearance)
        XCTAssertFalse(vm.requestClose(.escape, busy: false))
        XCTAssertEqual(vm.current, .terminal)
        XCTAssertTrue(vm.query.isEmpty)
        XCTAssertTrue(vm.requestClose(.escape, busy: false))

        vm.query = "not-a-section"
        XCTAssertNil(vm.current)
        XCTAssertFalse(vm.requestClose(.done, busy: true))
        XCTAssertFalse(vm.requestClose(.escape, busy: true))
        XCTAssertEqual(vm.current, .terminal)
        XCTAssertFalse(vm.requestClose(.escape, busy: true))
        XCTAssertTrue(vm.requestClose(.done, busy: false))
    }

    func testEscapeWithFocusedSearchRestoresUnderlyingSection() async throws {
        let suite = "SettingsSearch.\(UUID().uuidString)"
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        let workspace = Workspace(access: AppLock(defaults: store), preferences: store)
        defer { workspace.shutdown() }
        let vm = workspace.settings
        vm.section = .terminal
        vm.query = "Liquid Glass"
        let host = NSHostingView(rootView: SettingsView(vm: vm).environment(workspace).defaultAppStorage(store))
        host.sizingOptions = []
        let window = TestWindow(size: LayoutMetrics.settingsWindow)
        window.appearance = NSAppearance(named: .accessibilityHighContrastDarkAqua)
        window.contentView = host
        defer { window.detach() }
        host.layoutSubtreeIfNeeded()
        let search = try XCTUnwrap(descendants(NSTextField.self, in: host).first)
        XCTAssertTrue(window.makeFirstResponder(search))
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(window.firstResponder === search.currentEditor())
        XCTAssertEqual(vm.current, .appearance)
        let escape = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53))
        window.sendEvent(escape)
        try await Task.sleep(for: .milliseconds(90))
        XCTAssertEqual(vm.query, "")
        XCTAssertEqual(vm.current, .terminal)
        XCTAssertEqual(search.stringValue, "")
    }

    func testSettingsLayoutAndControlsInBothLanguages() async throws {
        let suite = "SettingsWindowTests.\(UUID().uuidString)"
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        let previous = Localization.shared.selection.language
        defer {
            Localization.shared.select(previous)
            store.removePersistentDomain(forName: suite)
        }
        let owner = TestOwner()
        let access = AppLock(defaults: store) { owner }
        let workspace = Workspace(access: access, preferences: store)
        defer { workspace.shutdown() }
        let box = try ModelContainer(for: SavedServer.self, SSHKey.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let profile = Server(name: "Production Frontend · Europe West", host: "edge-02.internal.production.example.org", user: "deploy", port: 2202)
        box.mainContext.insert(SavedServer(profile))
        try box.mainContext.save()
        store.set(profile.id.uuidString, forKey: Preferences.startupServerKey)
        store.set(Preferences.sizes.upperBound, forKey: Preferences.fontKey)
        store.set("/Applications/Example long name for a code editor.app", forKey: EditorApplication.key)
        let size = LayoutMetrics.settingsWindow
        let vm = workspace.settings
        for language in [AppLanguage.ru, .en] {
            Localization.shared.select(language)
            store.set(language == .ru ? "dark" : "light", forKey: "appearance")
            let host = NSHostingView(rootView: SettingsView(vm: vm).environment(workspace)
                .modelContainer(box).defaultAppStorage(store))
            host.sizingOptions = []
            let window = TestWindow(size: size)
            window.appearance = NSAppearance(named: language == .ru ? .darkAqua : .aqua)
            window.contentView = host
            defer { window.detach() }
            for section in SettingsSection.allCases {
                vm.section = section
                try await Task.sleep(for: .milliseconds(90))
                host.layoutSubtreeIfNeeded()
                XCTAssertEqual(host.bounds.size, size)
                let scroll = try XCTUnwrap(descendants(NSScrollView.self, in: host).first { $0.bounds.width > 330 })
                let document = try XCTUnwrap(scroll.documentView)
                let viewport = scroll.convert(scroll.bounds, to: host)
                XCTAssertEqual(viewport.minX, LayoutMetrics.settingsSidebarWidth, accuracy: 1)
                XCTAssertEqual(viewport.maxY, size.height - LayoutMetrics.settingsFooterHeight, accuracy: 1)
                XCTAssertLessThanOrEqual(document.bounds.width, viewport.width + 1)
                let switches = descendants(NSSwitch.self, in: document)
                let expected: Int = switch section {
                case .monitoring: 3
                case .sidebar: Page.allCases.count
                case .appearance: 1
                case .security: 2
                default: 0
                }
                XCTAssertEqual(switches.count, expected, section.rawValue)
                let positions = switches.map { $0.convert($0.bounds, to: document) }
                for frame in positions {
                    XCTAssertGreaterThanOrEqual(frame.minX, 0)
                    XCTAssertLessThanOrEqual(frame.maxX, document.bounds.width)
                }
                if section == .appearance {
                    let glass = try XCTUnwrap(switches.first)
                    for enabled in [false, true] {
                        glass.performClick(nil)
                        await Task.yield()
                        host.layoutSubtreeIfNeeded()
                        XCTAssertEqual(glass.state, enabled ? .on : .off)
                        XCTAssertEqual(store.object(forKey: Preferences.glassKey) as? Bool, enabled)
                        XCTAssertEqual(vm.current, .appearance)
                        XCTAssertLessThanOrEqual(glass.convert(glass.bounds, to: host).maxY, viewport.maxY)
                    }
                }
                if section == .monitoring {
                    let keepInMenuBar = try XCTUnwrap(switches.first { $0.state == .off })
                    keepInMenuBar.performClick(nil)
                    XCTAssertTrue(store.bool(forKey: Preferences.menuKey))
                    keepInMenuBar.performClick(nil)
                    XCTAssertFalse(store.bool(forKey: Preferences.menuKey))
                    let tabs = try XCTUnwrap(descendants(PanelTabControl.self, in: document).first)
                    XCTAssertTrue(tabs.more.isHidden)
                    XCTAssertEqual(tabs.segments.segmentCount, Preferences.intervals.count)
                    XCTAssertEqual(tabs.segments.selectedSegment, 1)
                    tabs.segments.selectedSegment = 4
                    XCTAssertTrue(tabs.segments.sendAction(tabs.segments.action, to: tabs.segments.target))
                    XCTAssertEqual(store.integer(forKey: Preferences.refreshKey), 15)
                    tabs.segments.selectedSegment = 1
                    XCTAssertTrue(tabs.segments.sendAction(tabs.segments.action, to: tabs.segments.target))
                    XCTAssertEqual(store.integer(forKey: Preferences.refreshKey), 3)
                }
            }
        }
        XCTAssertEqual(store.string(forKey: Preferences.startupServerKey), profile.id.uuidString)
        XCTAssertEqual(store.integer(forKey: Preferences.fontKey), Preferences.sizes.upperBound)
        XCTAssertTrue(owner.requests.isEmpty)
    }
}
