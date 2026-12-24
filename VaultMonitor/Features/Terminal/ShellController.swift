import SwiftUI
import SwiftTerm

/// Keep the PTY and its scrollback alive even when SwiftUI detaches the view.
@Observable @MainActor
final class ShellController: LocalProcessTerminalViewDelegate {
    private let input = TerminalInput()
    let guest: VMGuest?
    private(set) var endpoint: String?
    @ObservationIgnored private var guestAgent: ImportAgent?
    private(set) var view: LocalProcessTerminalView?
    private(set) var finished = false
    private(set) var exitCode: Int32?

    init(guest: VMGuest? = nil) { self.guest = guest }

    func start(on connection: SSHSession, command: String? = nil) {
        // A stopped guest tab must never fall back to a host shell.
        guard !connection.profile.readOnly, guest == nil else { finished = true; return }
        var args = connection.arguments(tty: true)
        if let command { args.append(command) }
        launch(args)
    }

    func startGuest(_ ssh: VMSSHLaunch) {
        guard guest != nil, view == nil || finished else { return }
        endpoint = ssh.endpoint
        guestAgent = ssh.agent
        launch(ssh.arguments, environment: ssh.environment)
    }

    private func launch(_ args: [String], environment: [String: String] = [:]) {
        guard view == nil || finished else { return }
        let terminal = LocalProcessTerminalView(frame: NSRect(x: 0, y: 0, width: 800, height: 480))
        let fontSize = Preferences.fontSize(UserDefaults.standard.integer(forKey: Preferences.fontKey))
        terminal.font = .monospacedSystemFont(ofSize: CGFloat(fontSize), weight: .regular)
        terminal.resolvesLinksAgainstShellDirectory = false
        terminal.processDelegate = self
        // Do not expose the Mac pasteboard to remote OSC 52 reads or writes.
        terminal.terminalDelegate = input
        view = terminal
        finished = false
        exitCode = nil
        let env = ["TERM=xterm-256color", "LANG=en_US.UTF-8", "PATH=/usr/bin:/bin"]
        terminal.startProcess(executable: "/usr/bin/ssh", args: args,
                              environment: env + environment.map { "\($0.key)=\($0.value)" })
    }

    func stop() {
        if !finished { view?.terminate() }
        guestAgent = nil
        view = nil
        finished = false
        exitCode = nil
    }

    func processTerminated(source: TerminalView, exitCode: Int32?) {
        guard source === view else { return }
        guestAgent = nil
        self.exitCode = exitCode
        finished = true
    }

    func processFailedToStart(source: TerminalView, error: LocalProcessError) {
        processTerminated(source: source, exitCode: nil)
    }

    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}
    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
}

@MainActor private final class TerminalInput: TerminalViewDelegate {
    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        (source as? LocalProcessTerminalView)?.send(source: source, data: data)
    }
    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        (source as? LocalProcessTerminalView)?.sizeChanged(source: source, newCols: newCols, newRows: newRows)
    }
    func setTerminalTitle(source: TerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func scrolled(source: TerminalView, position: Double) {}
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
    func progressReport(source: TerminalView, report: Terminal.ProgressReport) {}
    func notification(source: TerminalView, title: String, body: String) {}
    func clipboardRead(source: TerminalView) -> Data? { nil }
    func clipboardCopy(source: TerminalView, content: Data) {}
}
