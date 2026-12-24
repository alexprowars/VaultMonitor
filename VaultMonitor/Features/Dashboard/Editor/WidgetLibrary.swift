import SwiftUI

struct WidgetLibrary: View {
    let widgets: [DashboardWidget]
    let add: (DashboardKind) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    enum Category: CaseIterable {
        case cards, overview, charts, hardware, tables

        var title: String {
            switch self {
            case .cards: tr("Metrics")
            case .overview: tr("Overview")
            case .charts: tr("Charts")
            case .hardware: tr("Hardware")
            case .tables: tr("Services, containers and VMs")
            }
        }

        var kinds: [DashboardKind] {
            switch self {
            case .cards: [.cpu, .memory, .disk, .network, .swap, .temperature, .load]
            case .overview: [.serverInfo, .summary, .traffic]
            case .charts: [.cpuChart, .memoryChart, .networkChart, .diskChart, .iops]
            case .hardware: [.processor, .cores, .cpuHeatmap, .gpu, .diskActivity, .power]
            case .tables: [.services, .docker, .machines]
            }
        }
    }

    var body: some View {
        let categories = Category.allCases.filter { !matches($0).isEmpty }
        VStack(alignment: .leading, spacing: Spacing.section) {
            HStack(spacing: Spacing.panel) {
                Text(tr("Add widget")).font(.dialogTitle)
                Spacer()
                SearchBox(query: $query, hint: tr("Search widgets")).frame(width: 245)
                IconButton("xmark", tr("Close")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Hairline()
            if categories.isEmpty {
                EmptyMessage(icon: "magnifyingglass", title: tr("No matching widgets"), detail: tr("Try another search."))
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: Spacing.section) {
                        ForEach(categories, id: \.self) { category in
                            VStack(alignment: .leading, spacing: Spacing.compact) {
                                Text(category.title).font(.groupHeading)
                                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Spacing.control), count: 3),
                                          spacing: Spacing.control) {
                                    ForEach(matches(category), id: \.self) { kind in
                                        let count = widgets.filter { $0.kind == kind }.count
                                        WidgetChoice(kind: kind, count: count) {
                                            add(kind)
                                            dismiss()
                                        }
                                    }
                                }
                            }
                        }
                    }.padding(Spacing.tight)
                }.id(query)
            }
        }.frame(height: 484).sheetBody(width: 690)
    }

    private func matches(_ category: Category) -> [DashboardKind] {
        category.kinds.filter { kind in
            var terms = [kind.title, category.title, kind.rawValue]
            if kind == .memory || kind == .memoryChart { terms += ["RAM", "ОЗУ"] }
            if kind == .services { terms.append("systemd") }
            if kind == .machines { terms += ["KVM", "libvirt", "виртуализация"] }
            if kind == .power { terms += ["watts", "ватт", "мощность", "Agent"] }
            if kind == .serverInfo { terms += ["uptime", "hostname", "ядро"] }
            return query.isEmpty || terms.contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }
}

private struct WidgetChoice: View {
    let kind: DashboardKind
    let count: Int
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: Spacing.small) {
                HStack(spacing: Spacing.control) {
                    Image(systemName: kind.symbol).font(.panelSymbol).foregroundStyle(kind.tint)
                    miniature.frame(width: 54, height: 22).accessibilityHidden(true)
                    Spacer(minLength: 0)
                    Image(systemName: hovered ? "plus.circle.fill" : "plus.circle")
                        .font(.featureSymbol).foregroundStyle(Palette.accent)
                }
                Text(kind.title).font(.groupHeading).lineLimit(1).minimumScaleFactor(0.75)
                HStack {
                    Text(kind.sizes.map(\.rawValue).joined(separator: "  ·  "))
                    if kind == .power { Text("Agent 1.2+") }
                    if kind == .machines { Text("libvirt") }
                    Spacer()
                    if count > 0 { Label(String(count), systemImage: "square.grid.2x2") }
                }.font(.detailText).foregroundStyle(Palette.muted)
            }
            .padding(Spacing.row).panel(hovered ? Palette.selection : Palette.panel)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovered = $0 }
        .accessibilityLabel(tr("Add widget") + " · " + kind.title)
    }

    @ViewBuilder private var miniature: some View {
        if kind.chart != nil || kind == .power {
            Sparkline(values: [1, 3, 2, 4, 3, 7, 4, 5, 3, 6], color: kind.tint)
        } else if kind == .cpuHeatmap {
            VStack(spacing: 2) {
                ForEach(0..<3) { row in
                    HStack(spacing: 2) {
                        ForEach(0..<7) { col in
                            RoundedRectangle(cornerRadius: 1.5)
                                .fill(CoreHeatmap.color(for: Double((row * 47 + col * 27) % 100)))
                        }
                    }
                }
            }
        } else if kind.isTable || [.processor, .diskActivity, .serverInfo, .summary].contains(kind) {
            VStack(spacing: 3) {
                ForEach(0..<3) { index in
                    HStack(spacing: 3) {
                        Circle().fill(kind.tint).frame(width: 4, height: 4)
                        Capsule().fill(kind.tint.opacity(0.28)).frame(width: [36, 45, 28][index], height: 4)
                        Spacer(minLength: 0)
                    }
                }
            }
        } else {
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(0..<7) { index in
                    Capsule().fill(kind.tint.opacity(0.65)).frame(height: [8, 15, 11, 18, 12, 21, 14][index])
                }
            }
        }
    }
}
