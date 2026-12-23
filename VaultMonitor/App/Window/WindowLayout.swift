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
                // Keep one hierarchy through resizes. When the user explicitly
                // reopens the sidebar, only the page needs to scroll sideways.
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
    @Environment(Workspace.self) private var model
    @Environment(\.pixelLength) private var pixel
    @State private var sidebarVisible = true
    @State private var showWhileNarrow = false

    var body: some View {
        GeometryReader { frame in
            let width = WorkspaceLayout.sidebarWidth(in: frame.size.width)
            let layout = WorkspaceLayout(page: model.page, inspectorVisible: model.session != nil && model.inspectorVisible)
            let narrow = layout.shouldCollapseSidebar(windowWidth: frame.size.width, divider: pixel)
            let sidebar = Binding(
                get: { sidebarVisible && (!narrow || showWhileNarrow) },
                set: { visible in
                    sidebarVisible = visible
                    showWhileNarrow = narrow && visible
                }
            )
            VStack(spacing: 0) {
                ConnectionBar(sidebarVisible: sidebar, sidebarWidth: width)
                Divider()
                HStack(spacing: 0) {
                    if sidebar.wrappedValue {
                        Sidebar().frame(width: width)
                        Divider().frame(width: pixel)
                    }
                    content().padding(.horizontal, Spacing.workspace).padding(.vertical, Spacing.section)
                }
            }
            .onChange(of: narrow) { if !narrow { showWhileNarrow = false } }
        }
        .font(.panelText)
        .background(Palette.canvas).foregroundStyle(Palette.text).ignoresSafeArea()
    }
}
