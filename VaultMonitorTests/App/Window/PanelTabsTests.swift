import SwiftUI
import XCTest
@testable import VaultMonitor

@MainActor
final class PanelTabsTests: XCTestCase {
    private struct SambaBar: View {
        @Bindable var vm: SambaViewModel
        @Bindable var shares: SambaSharesViewModel

        var body: some View {
            PanelToolbar {
                PanelTabs(.primary, section: $vm.section, titles: SambaViewModel.tabTitles)
            } trailing: {
                SearchBox(query: $shares.query, hint: tr("Name or directory")).frame(minWidth: 210, maxWidth: 250)
            }
        }
    }

    private func tabControl(in view: NSView) -> PanelTabControl? {
        if let tabs = view as? PanelTabControl { return tabs }
        return view.subviews.lazy.compactMap { self.tabControl(in: $0) }.first
    }

    private struct GuardedTabs: View {
        @Bindable var vm: SQLViewModel
        let navigation: DraftNavigation
        let level: PanelTabLevel

        var body: some View {
            PanelTabs(level, section: navigation.selection($vm.section, dirty: vm.hasDraft),
                      titles: ["Databases", "Users"])
        }
    }

    func testNativeSelectionFollowsTheCommittedTabDuringDiscardAndCancel() async throws {
        for level in [PanelTabLevel.primary, .secondary] {
            let vm = SQLViewModel(postgres: false)
            vm.adding = true
            vm.name = "inventory"
            let navigation = DraftNavigation()
            let host = NSHostingView(rootView: GuardedTabs(vm: vm, navigation: navigation, level: level))
            let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 520, height: 32),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.contentView = host
            defer { window.contentView = nil }
            host.layoutSubtreeIfNeeded()
            let tabs = try XCTUnwrap(tabControl(in: host))
            let segments = tabs.segments
            XCTAssertEqual(segments.segmentCount, 2)
            for discard in [false, true] {
                segments.selectedSegment = 1
                XCTAssertTrue(segments.sendAction(segments.action, to: segments.target))
                XCTAssertEqual(segments.selectedSegment, 0)
                XCTAssertEqual(vm.section, 0)
                let proceed = try XCTUnwrap(navigation.pending)
                navigation.pending = nil
                if discard { proceed() }
                try await Task.sleep(for: .milliseconds(50))
                host.layoutSubtreeIfNeeded()
                XCTAssertEqual(segments.selectedSegment, discard ? 1 : 0)
                XCTAssertEqual(vm.section, discard ? 1 : 0)
                if !discard { XCTAssertEqual(vm.name, "inventory") }
            }
        }
    }

    private func checkTabs(_ control: PanelTabControl, titles: [String], selected: Int,
                           file: StaticString = #filePath, line: UInt = #line) {
        let segments = control.segments
        let visible = (0..<segments.segmentCount).map { segments.tag(forSegment: $0) }
        let hidden = control.more.itemArray.dropFirst().map(\.tag)
        XCTAssertTrue(visible.contains(selected), file: file, line: line)
        let expected = Array(titles.indices.prefix(visible.count))
        XCTAssertEqual(visible, expected.contains(selected) ? expected : Array(expected.dropLast()) + [selected],
                       file: file, line: line)
        XCTAssertEqual(control.more.itemArray.first?.title, tr("More tabs"), file: file, line: line)
        XCTAssertEqual(hidden.sorted(), hidden, file: file, line: line)
        XCTAssertEqual((visible + hidden).sorted(), Array(titles.indices), file: file, line: line)
        XCTAssertEqual(segments.selectedSegment, visible.firstIndex(of: selected), file: file, line: line)
        XCTAssertEqual(control.more.isHidden, hidden.isEmpty, file: file, line: line)
        XCTAssertLessThanOrEqual(segments.frame.maxX, control.bounds.width + 0.5, file: file, line: line)
        for (index, tag) in visible.enumerated() {
            XCTAssertEqual(segments.label(forSegment: index), titles[tag], file: file, line: line)
        }
        for item in control.more.itemArray.dropFirst() {
            XCTAssertEqual(item.title, titles[item.tag], file: file, line: line)
        }
        if !hidden.isEmpty {
            XCTAssertLessThan(segments.frame.maxX, control.more.frame.minX, file: file, line: line)
            XCTAssertLessThanOrEqual(control.more.frame.maxX, control.bounds.width + 0.5, file: file, line: line)
        }
    }

    func testTopLevelTabsMatchToolbarHeightAndNestedTabsKeepNativeSize() {
        let control = PanelTabControl()
        for level in [PanelTabLevel.primary, .secondary, .primary] {
            control.configure(level: level, titles: ["Users", "Groups"], selected: 0,
                              label: "Accounts", moreTitle: "More", enabled: true) { _ in }
            control.setFrameSize(CGSize(width: control.widthThatFits(.infinity), height: LayoutMetrics.toolbarItemHeight))
            control.layoutSubtreeIfNeeded()
            let segments = control.segments
            let height = segments.intrinsicContentSize.height * segments.frame.height / segments.bounds.height
            let expected = level == .primary ? LayoutMetrics.toolbarItemHeight : segments.intrinsicContentSize.height
            XCTAssertEqual(height, expected, accuracy: 0.5)
            XCTAssertEqual(segments.segmentCount, 2)
            XCTAssertTrue(control.more.isHidden)
        }
    }

    func testEveryTabIsReachableOnceForEachWidthAndSelection() {
        let previous = Localization.shared.selection.language
        defer { Localization.shared.select(previous) }
        let control = PanelTabControl()
        for language in [AppLanguage.ru, .en] {
            Localization.shared.select(language)
            let more = tr("More tabs")
            XCTAssertEqual(more, language == .ru ? "Ещё" : "More")
            if language == .ru { XCTAssertEqual(tr("More"), "Дополнительно") }
            for titles in [SambaViewModel.tabTitles, DockerSection.allCases.map(\.title), VMSection.hostTabs.map(\.title),
                           VMGuestTab.allCases.map(\.title), HardwareSection.allCases.map(\.title),
                           ["systemd", "Supervisor"]] {
                for selected in titles.indices {
                    control.configure(level: .primary, titles: titles, selected: selected, label: tr("Category"), moreTitle: more, enabled: true) { _ in }
                    let minimum = control.widthThatFits(0)
                    let ideal = control.widthThatFits(.infinity)
                    for width in [ideal, minimum, (ideal + minimum) / 2, ideal] {
                        control.setFrameSize(CGSize(width: width, height: 32))
                        control.layoutSubtreeIfNeeded()
                        checkTabs(control, titles: titles, selected: selected)
                        if width == ideal { XCTAssertEqual(control.segments.segmentCount, titles.count) }
                    }
                }
            }
        }
    }

    func testSambaNarrowMenuSelectionPersistsThroughWrappingAndExpansion() async throws {
        let previous = Localization.shared.selection.language
        Localization.shared.select(.ru)
        defer { Localization.shared.select(previous) }
        let vm = SambaViewModel()
        vm.resources.query = "Media"
        let host = NSHostingView(rootView: SambaBar(vm: vm, shares: vm.resources))
        host.sizingOptions = []
        let window = NSWindow(contentRect: .init(x: -3000, y: -3000, width: 672, height: 32),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        window.orderFront(nil)
        defer { window.orderOut(nil); window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        let control = try XCTUnwrap(tabControl(in: host))
        let titles = SambaViewModel.tabTitles
        checkTabs(control, titles: titles, selected: 0)
        XCTAssertFalse(control.more.isHidden)
        XCTAssertEqual(control.more.accessibilityLabel(), tr("More tabs"))
        XCTAssertTrue(window.makeFirstResponder(control.more))
        let menu = try XCTUnwrap(control.more.menu)
        // Send keys to the test application's own menu tracking loop.
        func key(_ text: String, _ code: UInt16) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                             timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                             context: nil, characters: text, charactersIgnoringModifiers: text,
                             isARepeat: false, keyCode: code)!
        }
        func keyboard(_ keys: [NSEvent]) {
            // Wait for this menu's tracking loop. A timer can miss the second
            // opening while AppKit is still dismissing the previous menu.
            var sent = false
            let send: @MainActor () -> Void = {
                for event in keys.reversed() { NSApp.postEvent(event, atStart: true) }
                sent = true
            }
            let token = NotificationCenter.default.publisher(for: NSMenu.didBeginTrackingNotification, object: menu).sink { _ in
                RunLoop.main.perform(inModes: [.eventTracking]) {
                    MainActor.assumeIsolated { send() }
                }
            }
            let stop: @MainActor () -> Void = { menu.cancelTrackingWithoutAnimation() }
            let cancel = Timer(timeInterval: 1.5, repeats: false) { _ in
                MainActor.assumeIsolated { stop() }
            }
            RunLoop.main.add(cancel, forMode: .common)
            defer { token.cancel(); cancel.invalidate() }
            control.more.keyDown(with: key(" ", 49))
            XCTAssertTrue(sent)
            XCTAssertTrue(cancel.isValid, "The menu should close before the safety timer fires")
        }
        keyboard([key("\u{1B}", 53)])
        await Task.yield()
        XCTAssertEqual(vm.section, 0)
        keyboard([key("t", 17), key("\r", 36)])
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(vm.section, 3)
        for width: CGFloat in [672, 368, 1200, 672] {
            window.setContentSize(NSSize(width: width, height: width == 368 ? 74 : 32))
            host.layoutSubtreeIfNeeded()
            XCTAssertTrue(tabControl(in: host) === control)
            checkTabs(control, titles: titles, selected: 3)
            XCTAssertEqual(vm.resources.query, "Media")
            XCTAssertEqual(control.more.isHidden, width == 1200)
            XCTAssertEqual(control.frame.height, 32, accuracy: 0.5)
            let frame = control.convert(control.bounds, to: host)
            XCTAssertEqual(abs(frame.midY - host.bounds.midY), width == 368 ? 21 : 0, accuracy: 1)
            if width == 1200 { XCTAssertEqual(control.segments.label(forSegment: 1), tr("Users")) }
        }
    }

    func testRowControlsKeepTheirHitAreas() {
        let row = NSHostingView(rootView: HStack(spacing: Spacing.tight) {
            IconButton("play.fill", tr("Start"), subject: "nginx") {}
            MoreMenu(subject: "nginx") { Text(tr("Logs")) }
        }.listRowSurface(header: false, height: LayoutMetrics.rowHeight))
        XCTAssertEqual(row.fittingSize.width, 2 * 28 + Spacing.tight, accuracy: 0.5)
        XCTAssertEqual(row.fittingSize.width, LayoutMetrics.rowActionsWidth(2), accuracy: 0.5)
        XCTAssertEqual(row.fittingSize.height, LayoutMetrics.rowHeight, accuracy: 0.5)
    }

    func testRowCommandsHaveDistinctNamesAndAvailableSymbols() {
        let first = IconButton("trash", tr("Delete"), subject: "admin@localhost") {}
        let second = IconButton("trash", tr("Delete"), subject: "admin@db") {}
        XCTAssertNotEqual(first.label, second.label)
        XCTAssertTrue(first.label.contains(tr("Delete")))
        XCTAssertTrue(first.label.contains("admin@localhost"))
        for symbol in ["arrow.right.circle", "cable.connector", "terminal", "power.circle.fill", "lock.open",
                       "waveform.path.ecg", "externaldrive.badge.plus", "eject", "clock.arrow.circlepath",
                       "arrow.uturn.backward", "link", "slider.horizontal.3", "minus.circle", "plus.circle"] {
            XCTAssertNotNil(NSImage(systemSymbolName: symbol, accessibilityDescription: nil), symbol)
        }
    }

    func testServiceAndContainerActionsFollowIDsAfterRefresh() throws {
        let vm = ServicesViewModel()
        func service(_ id: String, _ state: String = "active") -> ServiceRow {
            ServiceRow(id: id + ".service", activeState: state, substate: "running",
                       changedAt: nil, canStart: true, canStop: true, boot: "enabled")
        }
        let original = service("db")
        let other = service("queue")
        vm.records.value = [original, other]
        let boot = try vm.bootChange(for: original)
        vm.records.value = [other, original]
        XCTAssertTrue(boot.isAvailable())
        XCTAssertTrue(boot.command.contains(original.id))
        XCTAssertFalse(boot.command.contains(other.id))
        XCTAssertTrue(vm.canRun(.restart, for: original))
        vm.records.value = [other, service("db", "inactive")]
        XCTAssertFalse(vm.canRun(.restart, for: original))
        vm.records.value = [other]
        XCTAssertFalse(boot.isAvailable())
        XCTAssertFalse(vm.canRun(.stop, for: original))

        let docker = DockerViewModel()
        func container(_ id: String) -> ContainerRow {
            ContainerRow(id: id, name: "db", image: "mysql", state: "running", status: "Up", ports: "")
        }
        let db = container("0123456789ab")
        docker.containers.value = [db]
        XCTAssertTrue(docker.isCurrent(db))
        docker.containers.value = [container("123456789abc")]
        XCTAssertFalse(docker.isCurrent(db))
    }

    func testPendingCommandsAreInvalidatedWhenTargetsChange() throws {
        let supervisor = SupervisorViewModel()
        let worker = SupervisorProcess(id: "worker", state: "RUNNING", detail: "", pid: 101)
        supervisor.records.value = [worker]
        let restart = try supervisor.change(.restart, for: worker)
        XCTAssertTrue(restart.isAvailable())
        supervisor.records.value = [SupervisorProcess(id: worker.id, state: worker.state, detail: "", pid: 102)]
        XCTAssertFalse(restart.isAvailable())

        let docker = DockerViewModel()
        docker.section = .networks
        let network = DockerResource(name: "app", reference: "a1b2c3", subtitle: "", detail: "")
        docker.resources.value = [network]
        let removal = try docker.change(for: network, remove: true)
        XCTAssertTrue(removal.isAvailable())
        docker.resources.value = [DockerResource(name: network.name, reference: "d4e5f6", subtitle: "", detail: "")]
        XCTAssertFalse(removal.isAvailable())

        let project = ComposeProject(name: "app", files: ["/app/compose.yml"])
        docker.compose.selected = project
        docker.compose.services.value = ["db", "web"]
        let stop = try docker.compose.change(.stop, for: project, service: "web")
        XCTAssertTrue(stop.isAvailable())
        docker.compose.services.value = ["db"]
        XCTAssertFalse(stop.isAvailable())
    }
}
