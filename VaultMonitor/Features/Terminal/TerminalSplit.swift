import SwiftUI

struct TerminalDockLayout {
    static let dividerHeight: CGFloat = 12
    let limits: ClosedRange<CGFloat>
    let base: CGFloat

    init(height: CGFloat, page: Page, preferredHeight: CGFloat?) {
        let available = max(0, height - Self.dividerHeight)
        let minimum = min(148, available)
        let maximum = max(minimum, available - page.minimumContentHeight)
        limits = minimum...maximum
        // Leave room for the two summary tables at the default window size.
        let standard = min(300, max(156, min(height * 0.30, height - 550)))
        base = min(maximum, max(minimum, preferredHeight ?? standard))
    }

    func height(drag: CGFloat = 0) -> CGFloat {
        min(limits.upperBound, max(limits.lowerBound, (base - drag).rounded()))
    }
}

/// The PTY view stays in the same position in the view hierarchy when a page changes.
struct TerminalSplit<Content: View>: View {
    let connection: SSHSession
    var latest: Reading? = nil
    @ViewBuilder let content: () -> Content
    @Environment(Workspace.self) private var model
    @GestureState private var drag: CGFloat = 0

    var body: some View {
        GeometryReader { area in
            let full = model.page == .terminal && !connection.profile.readOnly
            let pinned = model.terminalDocked && !full
            let dock = TerminalDockLayout(height: area.size.height, page: model.page, preferredHeight: model.terminal.dockHeight)
            let adjusted = dock.height(drag: drag)
            let reserved = pinned ? adjusted + TerminalDockLayout.dividerHeight : 0
            VStack(spacing: 0) {
                if !full {
                    let layout = WorkspaceLayout(page: model.page, inspectorVisible: model.inspectorVisible)
                    WorkspacePanels(layout: layout, content: content) {
                        InspectorView(connection: connection, latest: latest)
                    }
                    .frame(height: max(0, area.size.height - reserved)).clipped()
                }
                if pinned {
                    divider(dock)
                }
                if pinned || full {
                    TerminalPane(shell: model.terminal.active.shell, connection: connection)
                        .frame(height: full ? area.size.height : adjusted)
                }
            }
        }
    }

    private func divider(_ dock: TerminalDockLayout) -> some View {
        Capsule()
            .fill(drag == 0 ? Palette.muted.opacity(0.35) : Palette.accent)
            .frame(width: 38, height: 3)
            .frame(maxWidth: .infinity).frame(height: TerminalDockLayout.dividerHeight).contentShape(Rectangle())
            .pointerStyle(.rowResize)
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .updating($drag) { value, state, _ in state = value.translation.height }
                .onEnded { value in
                    model.terminal.dockHeight = dock.height(drag: value.translation.height)
                })
            .onTapGesture(count: 2) { model.terminal.dockHeight = nil }
            .help(tr("Drag to resize the terminal. Double-click to restore the default height."))
            .accessibilityElement()
            .accessibilityLabel(tr("Terminal height"))
            .accessibilityAdjustableAction { direction in
                model.terminal.dockHeight = dock.height(drag: direction == .increment ? -20 : 20)
            }
    }
}
