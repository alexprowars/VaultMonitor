import CoreGraphics

extension Page {
    /// Space for the section after its toolbar wraps. Keep the table's trailing
    /// actions, including the file and process columns, inside this width.
    var minimumContentWidth: CGFloat {
        switch self {
        case .terminal: 0
        case .dashboard, .servers, .problems, .hardware, .services, .cron, .security, .history: 560
        case .logs, .users, .storage: 600
        case .docker, .samba, .vm: 656
        case .processes, .packages, .files, .network, .databases, .web: 680
        }
    }

    var minimumContentHeight: CGFloat {
        switch self {
        case .docker, .samba, .web, .vm: 360
        default: 328
        }
    }
}

/// The window and the inner split use the same budget, even with a fractional
/// divider on a Retina display. The terminal spans the page and inspector together.
struct WorkspaceLayout {
    static let inspectorWidth: CGFloat = 286
    let page: Page
    let showsInspector: Bool

    init(page: Page, inspectorVisible: Bool) {
        self.page = page
        showsInspector = inspectorVisible && page != .terminal
    }

    static func sidebarWidth(in window: CGFloat) -> CGFloat {
        min(236, max(LayoutMetrics.minimumSidebarWidth, window * 0.155))
    }

    func shouldCollapseSidebar(windowWidth: CGFloat, divider: CGFloat) -> Bool {
        guard showsInspector else { return false }
        let available = windowWidth - Self.sidebarWidth(in: windowWidth) - divider - 2 * Spacing.workspace
        return pageViewport(in: available) < page.minimumContentWidth
    }

    func pageViewport(in workspace: CGFloat) -> CGFloat {
        max(0, workspace - (showsInspector ? Self.inspectorWidth + Spacing.row : 0))
    }
}
