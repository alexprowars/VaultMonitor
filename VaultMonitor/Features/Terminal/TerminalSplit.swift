import SwiftUI

/// The PTY view stays in the same position in the view hierarchy when a page changes.
struct TerminalSplit<Content: View>: View {
    let connection: SSHSession
    var latest: Reading? = nil
    @ViewBuilder let content: () -> Content
    @Environment(Workspace.self) private var model
    @GestureState private var drag: CGFloat = 0

    var body: some View {
        GeometryReader { area in
            let full = model.page == .terminal
            let pinned = model.terminalDocked && !full
            // Keep space for the heading, filters and list even in the smallest window.
            let limits: ClosedRange<CGFloat> = 148...max(148, area.size.height - 328)
            // Leave room for both summary tables and four rows at the default window size.
            let preferred = min(area.size.height * 0.30, area.size.height - 550)
            let defaultHeight = min(300, max(156, preferred))
            let base = min(model.terminal.dockHeight ?? defaultHeight, limits.upperBound)
            let adjusted = min(limits.upperBound, max(limits.lowerBound, base - drag)).rounded()
            let reserved = pinned ? adjusted + 12 : 0
            VStack(spacing: 0) {
                if !full {
                    let inline = area.size.width >= 970
                    HStack(spacing: Spacing.row) {
                        PageContent { content() }
                        if inline && model.inspectorVisible { inspector }
                    }
                    .frame(height: max(0, area.size.height - reserved))
                    .overlay(alignment: .trailing) {
                        if !inline && model.inspectorVisible { inspector.shadow(color: .black.opacity(0.13), radius: 8) }
                    }
                    .clipped()
                }
                if pinned {
                    divider(base: base, limits: limits)
                }
                if pinned || full {
                    TerminalPane(shell: model.terminal.active.shell, connection: connection)
                        .frame(height: full ? area.size.height : adjusted)
                }
            }
        }
    }

    private var inspector: some View {
        InspectorView(connection: connection, latest: latest).frame(width: 286)
    }

    private func divider(base: CGFloat, limits: ClosedRange<CGFloat>) -> some View {
        Capsule()
            .fill(drag == 0 ? Palette.muted.opacity(0.35) : Palette.accent)
            .frame(width: 38, height: 3)
            .frame(maxWidth: .infinity).frame(height: 12).contentShape(Rectangle())
            .pointerStyle(.rowResize)
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .updating($drag) { value, state, _ in state = value.translation.height }
                .onEnded { value in
                    model.terminal.dockHeight = min(limits.upperBound, max(limits.lowerBound, base - value.translation.height))
                })
            .onTapGesture(count: 2) { model.terminal.dockHeight = nil }
            .help(tr("Drag to resize the terminal. Double-click to restore the default height."))
            .accessibilityElement()
            .accessibilityLabel(tr("Terminal height"))
            .accessibilityAdjustableAction { direction in
                model.terminal.dockHeight = min(limits.upperBound, max(limits.lowerBound, base + (direction == .increment ? 20 : -20)))
            }
    }
}
