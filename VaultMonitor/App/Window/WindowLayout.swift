import SwiftUI

struct PageContent<Content: View>: View {
    @Environment(Workspace.self) private var model
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.panel) {
            if model.page != .dashboard {
                Text(model.page.title).font(.system(size: 24, weight: .bold)).tracking(-0.5)
            }
            content()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct WindowLayout<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            ConnectionBar()
            Palette.border.frame(height: 1)
            GeometryReader { frame in
                HStack(spacing: 0) {
                    Sidebar().frame(width: min(236, max(LayoutMetrics.minimumSidebarWidth, frame.size.width * 0.155)))
                    Palette.border.frame(width: 1)
                    content().padding(.horizontal, 19).padding(.vertical, Spacing.section)
                }
            }
        }
        .font(.panelText)
        .background(Palette.canvas).foregroundStyle(Palette.text).ignoresSafeArea()
    }
}
