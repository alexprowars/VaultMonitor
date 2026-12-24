import SwiftData
import SwiftUI
import XCTest
@testable import VaultMonitor

@MainActor
final class WorkspaceLayoutTests: XCTestCase {
    func testSidebarWidthAndInspectorSpace() {
        for (window, expanded) in [(1024.0, 224.0), (1500, 232.5), (1720, 236)] {
            XCTAssertEqual(WorkspaceLayout.sidebarWidth(in: window, collapsed: false), expanded, accuracy: 0.01)
            XCTAssertEqual(WorkspaceLayout.sidebarWidth(in: window, collapsed: true), 56)
        }
        let workspace = LayoutMetrics.minimumWindowSize.width - LayoutMetrics.minimumSidebarWidth - 1 - 2 * Spacing.workspace
        for page in Page.allCases {
            let open = WorkspaceLayout(page: page, inspectorVisible: true)
            let closed = WorkspaceLayout(page: page, inspectorVisible: false)
            XCTAssertEqual(open.showsInspector, page != .terminal)
            XCTAssertEqual(workspace - open.pageViewport(in: workspace), page == .terminal ? 0 : 286 + 12)
            XCTAssertEqual(closed.pageViewport(in: workspace), workspace)
            XCTAssertGreaterThanOrEqual(workspace, page.minimumContentWidth, page.rawValue)
        }
    }

    func testSidebarModeSurvivesInspectorChangesAndWindowRecreation() async throws {
        let suite = "SidebarTests.\(UUID().uuidString)"
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        let container = try ModelContainer(for: SavedServer.self, SSHKey.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let size = LayoutMetrics.minimumWindowSize
        for collapsed in [false, true] {
            let model = Workspace(preferences: store)
            defer { model.shutdown() }
            model.page = .web
            let page = NSView(), inspector = NSView()
            let root = WindowLayout {
                WorkspacePanels(layout: .init(page: model.page, inspectorVisible: model.inspectorVisible)) {
                    Anchor(view: page)
                } inspector: {
                    Anchor(view: inspector)
                }
            }.environment(model).modelContainer(container).defaultAppStorage(store)
            let host = NSHostingView(rootView: root)
            host.sizingOptions = []
            let window = TestWindow(size: size)
            window.contentView = host
            window.orderFront(nil)
            defer { window.detach() }

            func checkLayout(collapsed: Bool) throws {
                host.layoutSubtreeIfNeeded()
                let scroll = try XCTUnwrap(page.enclosingScrollView)
                let viewport = scroll.convert(scroll.bounds, to: host)
                let sidebar: CGFloat = collapsed ? 56 : 224
                XCTAssertEqual(viewport.minX, sidebar + Spacing.workspace + 1, accuracy: 1)
                let right = size.width - Spacing.workspace
                if model.inspectorVisible {
                    XCTAssertEqual(inspector.convert(inspector.bounds, to: host).maxX, right, accuracy: 1)
                    XCTAssertEqual(viewport.maxX, right - WorkspaceLayout.inspectorWidth - Spacing.row, accuracy: 1)
                    XCTAssertLessThan(viewport.width, Page.web.minimumContentWidth)
                } else {
                    XCTAssertEqual(viewport.maxX, right, accuracy: 1)
                }
            }
            try checkLayout(collapsed: collapsed)
            model.inspectorVisible = true
            try await Task.sleep(for: .milliseconds(50))
            try checkLayout(collapsed: collapsed)
            let shortcut = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.control, .command],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: "s", charactersIgnoringModifiers: "s", isARepeat: false, keyCode: 1))
            XCTAssertTrue(window.performKeyEquivalent(with: shortcut))
            try await Task.sleep(for: .milliseconds(50))
            XCTAssertEqual(store.persistentDomain(forName: suite)?[Preferences.sidebarCollapsedKey] as? Bool, !collapsed)
            try checkLayout(collapsed: !collapsed)
            model.inspectorVisible = false
            try await Task.sleep(for: .milliseconds(50))
            try checkLayout(collapsed: !collapsed)
        }
    }

    func testDividerAndWrappedControlsKeepTheirSpaceWhenDragging() {
        for page in [Page.services, .docker, .samba, .vm, .dashboard] {
            for height: CGFloat in [650, 740, 790] {
                let area = height - LayoutMetrics.toolbarHeight - 0.5 - 2 * Spacing.section
                let dock = TerminalDockLayout(height: area, page: page, preferredHeight: 450)
                XCTAssertEqual(dock.height(drag: 1000), 148)
                XCTAssertEqual(dock.height(drag: -1000), dock.height())
                XCTAssertGreaterThanOrEqual(area - dock.height() - TerminalDockLayout.dividerHeight, page.minimumContentHeight)
            }
        }
        let restored = TerminalDockLayout(height: 900, page: .docker, preferredHeight: 450)
        XCTAssertEqual(restored.height(), 450)
        XCTAssertEqual(restored.height(drag: 20), 430)
        XCTAssertEqual(TerminalDockLayout(height: 565, page: .services, preferredHeight: nil).height(), 156)
    }

    func testTerminalTabsFitTheirTitlesAndScrollBeforeTheAddButton() async throws {
        let terminal = TerminalTabs()
        let add = NSView(), stripFrame = NSView()
        let bar = HStack(spacing: Spacing.small) {
            TerminalTabStrip(terminal: terminal, address: "vault") { _ in }
                .background(Anchor(view: stripFrame))
            IconButton("plus", "New SSH tab") { terminal.open() }.background(Anchor(view: add))
            Spacer(minLength: 0)
            Color.clear.frame(width: 80, height: 20)
        }.frame(height: 36)
        let host = NSHostingView(rootView: bar)
        host.sizingOptions = []
        let panel = TestWindow(size: .init(width: 510, height: 36))
        panel.contentView = host
        panel.orderFront(nil)
        defer { panel.detach() }

        func checkFit() {
            host.layoutSubtreeIfNeeded()
            let frame = stripFrame.convert(stripFrame.bounds, to: host)
            let button = add.convert(add.bounds, to: host)
            XCTAssertEqual(button.minX - frame.maxX, Spacing.small, accuracy: 0.5)
            XCTAssertLessThan(button.maxX, host.bounds.width - 80)
        }
        checkFit()
        XCTAssertLessThan(add.convert(add.bounds, to: host).minX, 120)
        terminal.open(title: "db", command: "db")
        try await Task.sleep(for: .milliseconds(50))
        checkFit()
        XCTAssertLessThan(add.convert(add.bounds, to: host).minX, 230)

        func scroll(in view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView { return scroll }
            return view.subviews.lazy.compactMap { scroll(in: $0) }.first
        }
        for _ in 0..<8 { terminal.open() }
        try await Task.sleep(for: .milliseconds(100))
        host.layoutSubtreeIfNeeded()
        let tabs = try XCTUnwrap(scroll(in: host))
        XCTAssertGreaterThan(tabs.contentView.bounds.minX, 0)
        let plus = add.convert(add.bounds, to: host)
        XCTAssertLessThanOrEqual(plus.maxX, host.bounds.width - 80)
        XCTAssertEqual(plus.minX - tabs.convert(tabs.bounds, to: host).maxX, Spacing.small, accuracy: 1)
        terminal.select(terminal.tabs[0].id)
        try await Task.sleep(for: .milliseconds(100))
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(tabs.contentView.bounds.minX, 0, accuracy: 1)
        XCTAssertEqual(add.convert(add.bounds, to: host), plus)
    }

    func testFittedPickerKeepsLabelsAndNeighbouringControlsAligned() {
        let cases: [(String, String, CGFloat)] = [
            ("Share", "TimeMachine", 250), ("Pool", "www", 200), ("DB", "db1 · 0", 145),
            ("Ресурс", String(repeating: "Длинное название ", count: 5), 250)
        ]
        for (label, value, limit) in cases {
            let menu = NSView(), next = NSView()
            let picker = Picker(label, selection: .constant(value)) { Text(value).tag(value) }.font(.panelText)
            let ideal = NSHostingView(rootView: picker).fittingSize.width
            let row = HStack(spacing: Spacing.control) {
                picker.background(Anchor(view: menu)).fittedPicker(maxWidth: limit)
                Anchor(view: next).frame(width: 20, height: 20)
                Spacer()
            }
            let host = NSHostingView(rootView: row)
            host.sizingOptions = []
            let window = TestWindow(size: .init(width: 560, height: 40))
            window.contentView = host
            defer { window.detach() }
            host.layoutSubtreeIfNeeded()
            let frame = menu.convert(menu.bounds, to: host)
            XCTAssertEqual(frame.minX, 0, accuracy: 1, label)
            XCTAssertEqual(frame.width, min(ideal, limit), accuracy: 1, label)
            XCTAssertEqual(next.convert(next.bounds, to: host).minX - frame.maxX, Spacing.control, accuracy: 1, label)
        }
    }

    func testPanelToolbarWrapsAtMeasuredGroupWidths() {
        let toolbar = PanelToolbar {
            Text("Actions").frame(width: 260, height: 32)
        } trailing: {
            SearchBox(query: .constant("test"), hint: tr("Search")).frame(minWidth: 200, maxWidth: 250)
        }
        for (width, height) in [(470.0, 32.0), (469, 74), (700, 32)] {
            let host = NSHostingView(rootView: toolbar.frame(width: width))
            XCTAssertEqual(host.fittingSize.height, height, accuracy: 0.5)
        }
    }

    func testPageCanScrollToLastActionWithoutMovingInspector() throws {
        let action = NSView(), inspector = NSView()
        let layout = WorkspaceLayout(page: .docker, inspectorVisible: true)
        let panels = WorkspacePanels(layout: layout) {
            HStack(spacing: 0) {
                Spacer()
                Anchor(view: action).frame(width: 28, height: 28)
            }
        } inspector: {
            Anchor(view: inspector)
        }
        let width: CGFloat = 1024 - 224 - 1 - 2 * Spacing.workspace
        let host = NSHostingView(rootView: panels.frame(width: width, height: 390))
        let window = TestWindow(size: .init(width: width, height: 390))
        window.contentView = host
        defer { window.detach() }
        host.layoutSubtreeIfNeeded()
        let scroll = try XCTUnwrap(action.enclosingScrollView)
        let right = inspector.convert(inspector.bounds, to: host)
        XCTAssertEqual(right.maxX, width, accuracy: 1)
        XCTAssertEqual(right.width, WorkspaceLayout.inspectorWidth, accuracy: 1)
        XCTAssertLessThan(scroll.bounds.width, Page.docker.minimumContentWidth)
        XCTAssertEqual(scroll.bounds.width, layout.pageViewport(in: width), accuracy: 1)
        action.scrollToVisible(action.bounds)
        host.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(scroll.contentView.bounds.minX, 0)
        let button = action.convert(action.bounds, to: host)
        XCTAssertTrue(scroll.convert(scroll.bounds, to: host).contains(button))
        XCTAssertLessThanOrEqual(button.maxX, right.minX - Spacing.row + 1)
        XCTAssertEqual(inspector.convert(inspector.bounds, to: host), right)
    }

    private struct Anchor: NSViewRepresentable {
        let view: NSView
        func makeNSView(context: Context) -> NSView { view }
        func updateNSView(_ nsView: NSView, context: Context) {}
    }
}
