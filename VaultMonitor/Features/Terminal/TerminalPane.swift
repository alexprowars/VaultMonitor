import SwiftUI
import SwiftTerm

struct TerminalHost: NSViewRepresentable {
    let terminal: LocalProcessTerminalView

    func makeNSView(context: Context) -> LocalProcessTerminalView {
        Task { @MainActor [weak terminal] in
            guard let terminal else { return }
            terminal.window?.makeFirstResponder(terminal)
        }
        return terminal
    }

    final class Coordinator {
        var scheme: ColorScheme?
        var caret: SwiftUI.Color.Resolved?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func updateNSView(_ nsView: LocalProcessTerminalView, context: Context) {
        let scheme = context.environment.colorScheme
        let caret = SwiftUI.Color(nsColor: .textInsertionPointColor).resolve(in: context.environment)
        if context.coordinator.caret != caret {
            nsView.caretColor = NSColor(SwiftUI.Color(caret))
            context.coordinator.caret = caret
        }
        guard context.coordinator.scheme != scheme else { return }
        context.coordinator.scheme = scheme
        let dark = scheme == .dark
        // SwiftTerm caches concrete colours in its layer and its drawing snapshot.
        nsView.nativeBackgroundColor = NSColor(SwiftUI.Color(Palette.field.resolve(in: context.environment)))
        let foreground = SwiftUI.Color(nsColor: .textColor).resolve(in: context.environment)
        nsView.nativeForegroundColor = NSColor(SwiftUI.Color(foreground))
        nsView.caretTextColor = nsView.nativeBackgroundColor
        // Preserve the ANSI colour order while keeping prompts readable in both themes.
        let colors: [UInt32] = dark
            ? [0x202530, 0xFF747C, 0x62CD80, 0xE2B856, 0x669DFF, 0xC893EF, 0x53CAD7, 0xD6DAE0,
               0x858FA0, 0xFF96A0, 0x90E7A8, 0xF9D888, 0x95BEFF, 0xE0B8F9, 0x89E0F0, 0xFFFFFF]
            : [0x151923, 0xB02434, 0x167135, 0x906008, 0x154FC0, 0x853296, 0x056776, 0xA7AFBA,
               0x626C7C, 0xD72D3E, 0x14843A, 0xA66609, 0x1666E0, 0xA333B7, 0x007E94, 0xD7DBE3]
        nsView.installColors(colors.map { rgb in
            SwiftTerm.Color(red8: UInt16(rgb >> 16), green8: UInt16((rgb >> 8) & 255), blue8: UInt16(rgb & 255))
        })
        nsView.updateColorScheme(dark ? .dark : .light)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: LocalProcessTerminalView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}

struct TerminalPane: View {
    let shell: ShellController
    let connection: SSHSession
    var command: String?
    @State private var closing: TerminalTab?
    @Environment(Workspace.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let terminal = shell.view {
                TerminalHost(terminal: terminal).id(ObjectIdentifier(terminal))
                    .padding(.horizontal, Spacing.row).padding(.vertical, 7)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .onChange(of: model.page == .terminal) {
                        if command == nil { terminal.window?.makeFirstResponder(terminal) }
                    }
            } else { Spacer() }
        }
        .panel(Palette.field, radius: 11)
        .clipShape(RoundedRectangle(cornerRadius: 11))
        .onChange(of: ObjectIdentifier(shell), initial: true) {
            if shell.view == nil { shell.start(on: connection, command: command ?? model.terminal.active.command) }
        }
        .alert(tr("Close the “\(closing?.title ?? "")” tab?"), isPresented: .init(get: { closing != nil },
                                                                                set: { if !$0 { closing = nil } })) {
            Button(tr("Cancel"), role: .cancel) {}
            Button(tr("Close"), role: .destructive) { if let closing { model.closeTab(closing.id) } }
        } message: { Text(tr("Commands running in this terminal may be interrupted.")) }
    }

    private var header: some View {
        HStack(spacing: Spacing.small) {
            if command == nil && model.page != .terminal {
                IconButton("chevron.down", tr("Hide terminal panel (⌘J)")) { model.setTerminalDocked(false) }
            }
            if command == nil {
                TerminalTabStrip(terminal: model.terminal, address: connection.server.address) { tab in
                    if tab.shell.finished || tab.shell.view == nil { model.closeTab(tab.id) }
                    else { closing = tab }
                }
                IconButton("plus", tr("New SSH tab (⌘T)")) { model.newTab() }.pointerStyle(.link)
            } else {
                Label(connection.server.address, systemImage: "terminal").font(.panelText)
            }
            Spacer(minLength: 0)
            if shell.finished {
                Text(tr("Session ended") + (shell.exitCode.map { tr(" · exit code \(String($0))") } ?? ""))
                    .foregroundStyle(shell.exitCode == 0 ? Palette.muted : Palette.amber).fixedSize()
                if command == nil {
                    if let guest = shell.guest {
                        IconButton("slider.horizontal.3", tr("Guest SSH settings")) {
                            model.guestSSH.edit(guest, in: model, tab: model.terminal.active.id)
                        }.disabled(model.guestSSH.connecting != nil)
                        Button(tr("New Session")) {
                            model.guestSSH.connect(guest, in: model, tab: model.terminal.active.id)
                        }.buttonStyle(.link).disabled(model.guestSSH.connecting != nil)
                    } else {
                        Button(tr("New Session")) { shell.start(on: connection, command: model.terminal.active.command) }.buttonStyle(.link)
                    }
                }
            } else {
                IconButton("textformat.size.smaller", tr("Decrease font size")) { resize(-1) }
                IconButton("textformat.size.larger", tr("Increase font size")) { resize(1) }
            }
            if command == nil {
                Divider().frame(height: 16)
                if model.page == .terminal {
                    IconButton("arrow.down.right.and.arrow.up.left", tr("Dock at Bottom")) { model.setTerminalDocked(true) }
                } else {
                    IconButton("arrow.up.left.and.arrow.down.right", tr("Expand terminal (⌘4)")) { model.page = .terminal }
                }
            }
        }
        .lineLimit(1).padding(.horizontal, 9).frame(height: 36).background(Palette.panel)
    }

    private func resize(_ delta: CGFloat) {
        guard let view = shell.view else { return }
        view.font = .monospacedSystemFont(ofSize: min(28, max(10, view.font.pointSize + delta)), weight: .regular)
    }
}

struct TerminalTabStrip: View {
    let terminal: TerminalTabs
    let address: String
    let close: (TerminalTab) -> Void

    var body: some View {
        // Use the tabs' actual width until they overflow. The new-tab button
        // stays outside the scrolling region so it is always reachable.
        ViewThatFits(in: .horizontal) {
            tabs.fixedSize(horizontal: true, vertical: false)
            ScrollViewReader { reader in
                ScrollView(.horizontal) { tabs }
                    .scrollIndicators(.hidden)
                    .onChange(of: terminal.active.id, initial: true) {
                        reader.scrollTo(terminal.active.id, anchor: .center)
                    }
            }
        }
    }

    private var tabs: some View {
        HStack(spacing: 5) {
            ForEach(terminal.tabs) { tab in
                let selected = tab.id == terminal.active.id
                HStack(spacing: 7) {
                    Button { terminal.select(tab.id) } label: {
                        Label(tab.title, systemImage: tab.shell.guest != nil ? "desktopcomputer" : tab.command == nil ? "terminal" : "cube")
                            .font(.controlLabel).lineLimit(1)
                            .frame(maxWidth: 150).fixedSize(horizontal: true, vertical: false)
                    }.buttonStyle(.plain)
                    if tab.shell.finished { StatusDot(color: Palette.muted) }
                    Button { close(tab) } label: {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .medium))
                    }
                    .buttonStyle(TerminalCloseStyle()).pointerStyle(.link)
                    .help(tr("Close tab")).accessibilityLabel(tr("Close tab") + " · " + tab.title)
                }
                .padding(.leading, Spacing.control).padding(.trailing, 5).frame(height: 26)
                .background(selected ? Palette.selection : .clear, in: .rect(cornerRadius: 7))
                .foregroundStyle(selected ? Palette.text : Palette.muted)
                .id(tab.id).help("\(address) · \(tab.shell.endpoint ?? tab.title)")
            }
        }
    }
}

private struct TerminalCloseStyle: ButtonStyle {
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: 20, height: 20)
            .contentShape(Rectangle())
            .background(Palette.text.opacity(configuration.isPressed ? 0.24 : hovered ? 0.14 : 0),
                        in: RoundedRectangle(cornerRadius: 5))
            .onHover { hovered = $0 }
    }
}
