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

struct WorkspacePanels<Content: View, Inspector: View>: View {
    let layout: WorkspaceLayout
    @ViewBuilder let content: () -> Content
    @ViewBuilder let inspector: () -> Inspector

    var body: some View {
        GeometryReader { area in
            let viewport = layout.pageViewport(in: area.size.width)
            let width = max(viewport, layout.page.minimumContentWidth)
            HStack(spacing: Spacing.row) {
                // Only the page scrolls horizontally. Both side panels stay in place.
                ScrollView(.horizontal) {
                    PageContent(content: content).frame(width: width)
                }
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                .frame(width: viewport)
                if layout.showsInspector {
                    inspector().frame(width: WorkspaceLayout.inspectorWidth)
                }
            }
        }
    }
}

struct WindowLayout<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @Environment(\.pixelLength) private var pixel
    @AppStorage(Preferences.sidebarCollapsedKey) private var sidebarCollapsed = false

    var body: some View {
        GeometryReader { frame in
            let width = WorkspaceLayout.sidebarWidth(in: frame.size.width, collapsed: sidebarCollapsed)
            VStack(spacing: 0) {
                ConnectionBar(sidebarCollapsed: $sidebarCollapsed, sidebarWidth: width)
                Divider()
                HStack(spacing: 0) {
                    Sidebar(collapsed: sidebarCollapsed).frame(width: width)
                    Divider().frame(width: pixel)
                    content().padding(.horizontal, Spacing.workspace).padding(.vertical, Spacing.section)
                }
            }
        }
        .font(.panelText)
        .background(Palette.canvas).foregroundStyle(Palette.text).ignoresSafeArea()
    }
}
