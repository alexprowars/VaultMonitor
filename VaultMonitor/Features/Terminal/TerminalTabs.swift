import Foundation
import Observation

@MainActor
struct TerminalTab: Identifiable {
    let id = UUID()
    let title: String
    let command: String?
    let shell: ShellController

    init(title: String, command: String?, guest: VMGuest? = nil) {
        self.title = title
        self.command = command
        shell = ShellController(guest: guest)
    }
}

/// A terminal always has a selected tab, even before its PTY is started.
@MainActor @Observable
final class TerminalTabs {
    private(set) var tabs = [TerminalTab(title: "SSH 1", command: nil)]
    var dockHeight: CGFloat?
    private var selected = 0
    private var nextNumber = 2
    var active: TerminalTab { tabs[selected] }

    func select(_ id: UUID) {
        if let index = tabs.firstIndex(where: { $0.id == id }) { selected = index }
    }

    func open(title: String? = nil, command: String? = nil, guest: VMGuest? = nil) {
        let tab = TerminalTab(title: title ?? "SSH \(nextNumber)", command: command, guest: guest)
        if title == nil { nextNumber += 1 }
        tabs.append(tab)
        selected = tabs.count - 1
    }

    /// Return true when closing the last tab also ends terminal presentation.
    @discardableResult
    func close(_ id: UUID) -> Bool {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return false }
        if tabs.count == 1 { reset(); return true }
        tabs[index].shell.stop()
        if index < selected || selected == tabs.count - 1 { selected -= 1 }
        tabs.remove(at: index)
        return false
    }

    func reset() {
        for tab in tabs { tab.shell.stop() }
        selected = 0
        tabs = [TerminalTab(title: "SSH 1", command: nil)]
        nextNumber = 2
    }
}
