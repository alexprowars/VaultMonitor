import SwiftUI

struct Sidebar: View {
    let collapsed: Bool
    @AppStorage(Preferences.sidebarKey) private var hidden = ""
    @Environment(Workspace.self) private var model

    var body: some View {
        VStack(spacing: 2) {
            ScrollViewReader { reader in
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(SidebarPreferences.pages.filter { SidebarPreferences.visible($0.rawValue, in: hidden) }) { page in
                            entry(page).id(page)
                        }
                    }
                }
                .onChange(of: model.page, initial: true) { reader.scrollTo(model.page) }
            }
            Divider().padding(.horizontal, Spacing.tight).padding(.vertical, Spacing.small)
            if SidebarPreferences.visible(Page.servers.rawValue, in: hidden) { entry(.servers) }
            SidebarItem(title: tr("Settings"), icon: "gearshape", iconOnly: collapsed) { model.showSettings = true }
        }
        .padding(.vertical, Spacing.small).padding(.horizontal, collapsed ? Spacing.small : Spacing.control)
        .frame(maxWidth: .infinity).background(Palette.sidebar)
    }

    private func entry(_ page: Page) -> some View {
        SidebarItem(title: page == .vm && !collapsed ? "VM" : page.title, icon: page.symbol,
                    selected: page == model.page, iconOnly: collapsed) {
            model.page = page
        }.contextMenu { hide(page.rawValue) }
    }
    private func hide(_ id: String) -> some View {
        Button(tr("Hide from sidebar")) {
            hidden = SidebarPreferences.updating(hidden, id: id, visible: false)
        }
    }
}

struct SidebarItem: View {
    let title: String
    let icon: String
    var selected = false
    var iconOnly = false
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Button(action: action) {
            label.frame(height: 32).contentShape(Rectangle())
                .background {
                    let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
                    if selected {
                        shape.fill(Palette.selection)
                        if contrast == .increased { shape.strokeBorder(Palette.muted) }
                    } else if hovering { shape.fill(Color(nsColor: .tertiarySystemFill)) }
                }
        }.buttonStyle(.plain).onHover { hovering = $0 }
            .accessibilityLabel(title)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private var label: some View {
        if iconOnly {
            symbol.frame(maxWidth: .infinity, maxHeight: .infinity).help(title)
        } else {
            HStack(spacing: Spacing.compact) {
                symbol
                Text(title).font(.system(size: 13, weight: selected ? .semibold : .regular)).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .foregroundStyle(Color(nsColor: .textColor))
            .padding(.leading, Spacing.row).padding(.trailing, 9)
        }
    }

    private var symbol: some View {
        Group {
            if icon == "cube" { ContainerShip().frame(width: 22, height: 18) }
            else { Image(systemName: icon).font(.panelSymbol) }
        }.frame(width: 21).foregroundStyle(Palette.accent)
    }
}

private struct ContainerShip: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let w = rect.width / 22, h = rect.height / 18
        for (row, columns) in [(0, 3...3), (1, 1...3), (2, 0...4)] {
            for column in columns {
                path.addRect(CGRect(x: (1 + Double(column) * 3.2) * w, y: (0.7 + Double(row) * 3.2) * h,
                                    width: 2.4 * w, height: 2.4 * h))
            }
        }
        path.move(to: CGPoint(x: 0.6*w, y: 10.1*h))
        path.addLine(to: CGPoint(x: 16.8*w, y: 10.1*h))
        path.addQuadCurve(to: CGPoint(x: 17.6*w, y: 6*h), control: CGPoint(x: 16.2*w, y: 7.5*h))
        path.addLine(to: CGPoint(x: 19*w, y: 8.3*h))
        path.addLine(to: CGPoint(x: 22*w, y: 8.3*h))
        path.addQuadCurve(to: CGPoint(x: 18*w, y: 10.8*h), control: CGPoint(x: 21*w, y: 10.8*h))
        path.addCurve(to: CGPoint(x: 0.6*w, y: 10.1*h), control1: CGPoint(x: 15*w, y: 18*h),
                      control2: CGPoint(x: 2*w, y: 21*h))
        return path.strokedPath(StrokeStyle(lineWidth: 1.1, lineCap: .round, lineJoin: .round))
    }
}
