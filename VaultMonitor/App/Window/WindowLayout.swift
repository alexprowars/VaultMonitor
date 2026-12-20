import SwiftUI

struct PageContent<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.panel) {
            content()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct WindowLayout<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @State private var sidebarVisible = true

    var body: some View {
        GeometryReader { frame in
            let width = min(236, max(LayoutMetrics.minimumSidebarWidth, frame.size.width * 0.155))
            VStack(spacing: 0) {
                ConnectionBar(sidebarVisible: $sidebarVisible, sidebarWidth: width)
                Divider()
                HStack(spacing: 0) {
                    if sidebarVisible {
                        Sidebar().frame(width: width)
                        Divider()
                    }
                    content().padding(.horizontal, 19).padding(.vertical, Spacing.section)
                }
            }
        }
        .font(.panelText)
        .background(Palette.canvas).foregroundStyle(Palette.text).ignoresSafeArea()
    }
}
