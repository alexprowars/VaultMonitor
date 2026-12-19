import SwiftUI

struct Sidebar: View {
    @AppStorage(Preferences.sidebarKey) private var hidden = ""
    @Environment(Workspace.self) private var model

    var body: some View {
        VStack(spacing: 2) {
            ScrollViewReader { reader in
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(SidebarPreferences.pages.filter { SidebarPreferences.visible($0.rawValue, in: hidden) }) { page in
                            entry(page).id(page)
                        }
                    }
                }
                .onChange(of: model.page) { reader.scrollTo(model.page) }
            }
            Divider().padding(.horizontal, Spacing.tight).padding(.vertical, Spacing.small)
            if SidebarPreferences.visible(Page.servers.rawValue, in: hidden) { entry(.servers) }
            if SidebarPreferences.visible(SidebarPreferences.keys, in: hidden) {
                SidebarItem(title: tr("SSH Keys"), icon: "key") { model.showKeys = true }
                    .contextMenu { hide(SidebarPreferences.keys) }
            }
            SidebarItem(title: tr("Settings"), icon: "gearshape") { model.showSettings = true }
        }
        .padding(.vertical, 11).padding(.horizontal, 11)
        .frame(maxWidth: .infinity).background(Palette.sidebar)
    }

    private func entry(_ page: Page) -> some View {
        SidebarItem(title: page.title, icon: page.symbol, selected: page == model.page) {
            model.page = page
        }.contextMenu { hide(page.rawValue) }
    }
    private func hide(_ id: String) -> some View {
        Button(tr("Hide from sidebar")) {
            hidden = SidebarPreferences.updating(hidden, id: id, visible: false)
        }
    }
}

private struct SidebarItem: View {
    let title: String
    let icon: String
    var selected = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Spacing.control) {
                Group {
                    if icon == "cube" { ContainerShip().frame(width: 22, height: 18) }
                    else { Image(systemName: icon).font(.panelSymbol) }
                }.frame(width: 21)
                    .foregroundStyle(selected ? .white : Palette.symbol)
                Text(title).font(.itemLabel).lineLimit(1).minimumScaleFactor(0.82)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .foregroundStyle(selected ? .white : Palette.text)
            .padding(.leading, Spacing.row).padding(.trailing, 9).frame(height: 30).contentShape(Rectangle())
            .background {
                if selected { RoundedRectangle(cornerRadius: 9).fill(Palette.selection) }
                else if hovering { RoundedRectangle(cornerRadius: 9).fill(Palette.text.opacity(0.055)) }
            }
        }.buttonStyle(.plain).onHover { hovering = $0 }
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct BrandMark: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6).fill(LinearGradient(colors: [Palette.brandLight, Palette.brandDark],
                                                                    startPoint: .topLeading, endPoint: .bottomTrailing))
            VStack(spacing: 3) {
                ForEach(0..<2, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 2).fill(.white).frame(width: 17, height: 5)
                        .overlay(alignment: .trailing) {
                            Circle().fill(Palette.brandDot).frame(width: 2, height: 2).padding(.trailing, 3)
                        }
                }
            }
        }.accessibilityHidden(true)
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
