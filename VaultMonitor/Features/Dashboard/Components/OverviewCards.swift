import SwiftUI

struct DashboardTitle: View {
    let kind: DashboardKind

    var body: some View {
        HStack(spacing: Spacing.compact) {
            Image(systemName: kind.symbol).font(.panelSymbol).foregroundStyle(kind.tint)
            Text(kind.title).font(.groupHeading).lineLimit(1).minimumScaleFactor(0.8)
        }.frame(height: 21)
    }
}

struct ServerInfoCard: View {
    let sample: Reading

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.compact) {
            DashboardTitle(kind: .serverInfo)
            Grid(alignment: .leading, horizontalSpacing: Spacing.row, verticalSpacing: Spacing.compact) {
                entry(tr("OS"), sample.os)
                entry(tr("Kernel"), sample.kernel)
                entry(tr("Hostname"), sample.host)
                entry(tr("Uptime"), Format.uptime(sample.uptime))
                entry(tr("CPU cores"), sample.cores > 0 ? String(sample.cores) : "—")
            }.font(.panelText).textSelection(.enabled)
        }
        .padding(Spacing.panel).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).panel()
    }

    private func entry(_ title: String, _ value: String) -> some View {
        GridRow {
            Text(title).foregroundStyle(Palette.muted).fixedSize()
            Text(value).fontWeight(.medium).lineLimit(1).truncationMode(.middle).help(value)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
}

struct TrafficCard: View {
    let history: [Reading]
    let period: ActivityRange

    var body: some View {
        let volume = DashboardTraffic(history: history, period: period)
        VStack(alignment: .leading, spacing: Spacing.control) {
            HStack {
                DashboardTitle(kind: .traffic)
                Spacer(minLength: 0)
                Text(period.title).font(.detailLabel).foregroundStyle(Palette.muted)
            }
            if volume.seconds > 0 {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.compact) {
                    Text(Format.bytes(volume.total)).font(.metricValue).minimumScaleFactor(0.7)
                    Spacer(minLength: 0)
                    let coverage = min(100, 100 * volume.seconds / period.duration)
                    Text(tr("Coverage") + " " + Format.percent(coverage))
                        .font(.detailText).foregroundStyle(Palette.muted)
                }
                GeometryReader { area in
                    Capsule().fill(volume.total > 0 ? Palette.Chart.sent : Palette.track)
                        .overlay(alignment: .leading) {
                            if volume.received > 0 {
                                Rectangle().fill(Palette.Chart.received)
                                    .frame(width: area.size.width * (volume.received / volume.total))
                            }
                        }.clipShape(Capsule())
                }.frame(height: 10)
                HStack {
                    amount(tr("Download"), symbol: "arrow.down", value: volume.received, color: Palette.Chart.received)
                    Spacer()
                    amount(tr("Upload"), symbol: "arrow.up", value: volume.sent, color: Palette.Chart.sent)
                }.padding(.top, Spacing.tight)
            } else {
                PanelMessage(message: tr("Waiting for consecutive network samples."))
            }
        }
        .monospacedDigit().padding(Spacing.panel)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).panel()
        .help(tr("All interfaces except loopback. Bridges may count traffic more than once."))
    }

    private func amount(_ title: String, symbol: String, value: Double, color: Color) -> some View {
        HStack(spacing: Spacing.compact) {
            Image(systemName: symbol).font(.panelSymbol).foregroundStyle(color)
            VStack(alignment: .leading, spacing: Spacing.tight) {
                Text(title).font(.detailText).foregroundStyle(Palette.muted)
                Text(Format.bytes(value)).font(.groupHeading)
            }
        }
    }
}

struct ResourceSummary: View {
    let sample: Reading
    let history: [Reading]

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.row) {
            DashboardTitle(kind: .summary)
            Grid(alignment: .leading, horizontalSpacing: Spacing.control, verticalSpacing: Spacing.control) {
                gauge(.cpu, sample.cpu)
                gauge(.memory, sample.memoryPercent)
                gauge(.disk, sample.diskPercent)
                GridRow {
                    label(.network)
                    Sparkline(values: history.compactMap(\.networkRate), color: DashboardKind.network.tint)
                        .frame(maxWidth: .infinity).frame(height: 18)
                    Text(Format.rate(sample.networkRate)).gridColumnAlignment(.trailing)
                        .help("↓ " + Format.rate(sample.download) + "   ↑ " + Format.rate(sample.upload))
                }
            }.font(.panelText).lineLimit(1).monospacedDigit()
        }
        .padding(Spacing.panel).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).panel()
    }

    private func label(_ kind: DashboardKind) -> some View {
        HStack(spacing: Spacing.small) {
            Image(systemName: kind.symbol).foregroundStyle(kind.tint).frame(width: 16)
            Text(kind.title)
        }
    }

    private func gauge(_ kind: DashboardKind, _ percent: Double?) -> some View {
        GridRow {
            label(kind)
            GeometryReader { area in
                Capsule().fill(Palette.track).overlay(alignment: .leading) {
                    if let percent {
                        Capsule().fill(kind.tint).frame(width: area.size.width * min(1, max(0, percent / 100)))
                    }
                }
            }.frame(height: 8)
            Text(Format.percent(percent))
        }.frame(height: 18)
    }
}

struct CoreHeatmap: View {
    let cores: [CoreLoad]

    static func color(for percent: Double?) -> Color {
        guard let percent else { return Palette.track }
        if percent >= 90 { return Palette.red.opacity(0.8) }
        if percent >= 70 { return Palette.amber.opacity(0.62) }
        return Palette.Chart.cpu.opacity(0.12 + percent / 120)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.row) {
            HStack {
                DashboardTitle(kind: .cpuHeatmap)
                Spacer(minLength: Spacing.compact)
                HStack(spacing: 3) {
                    Text("0%")
                    ForEach([0, 20, 40, 60, 75, 95], id: \.self) { value in
                        RoundedRectangle(cornerRadius: 2).fill(Self.color(for: Double(value))).frame(width: 10, height: 10)
                    }
                    Text("100%")
                }.font(.detailText).foregroundStyle(Palette.muted).accessibilityHidden(true)
            }
            if cores.isEmpty {
                PanelMessage(message: tr("Unavailable"))
            } else {
                GeometryReader { area in cells(in: area.size) }
            }
        }
        .padding(Spacing.panel).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).panel()
    }

    private func cells(in size: CGSize) -> some View {
        let detailed = cores.count <= 12
        let gap = Spacing.tight
        let minWidth: CGFloat = detailed ? 64 : ((cores.last?.id ?? 0) > 99 ? 30 : 23)
        let rowCapacity = max(1, Int((size.height + gap) / (detailed ? 42 : 25)))
        let ideal = Int((size.width + gap) / (detailed ? 86 : 36))
        let maxColumns = max(1, Int((size.width + gap) / (minWidth + gap)))
        // Balance short rows and show only complete cells before the first scroll.
        let capacity = min(maxColumns, max(ideal, (cores.count + rowCapacity - 1) / rowCapacity))
        let rows = (cores.count + capacity - 1) / capacity
        let columns = (cores.count + rows - 1) / rows
        let visible = CGFloat(min(rows, rowCapacity))
        let height = max(20, min(detailed ? 72 : 38, floor((size.height + gap) / visible) - gap))
        return ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: gap), count: columns), spacing: gap) {
                ForEach(cores) { core in
                    let hint = "CPU \(core.id) · " + Format.percent(core.percent)
                    VStack(spacing: 2) {
                        Text(detailed ? "CPU \(core.id)" : String(core.id)).font(.detailLabel)
                        if detailed { Text(Format.percent(core.percent)).font(.groupHeading) }
                    }
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity).frame(height: height)
                    .background(Self.color(for: core.percent), in: RoundedRectangle(cornerRadius: 6))
                    .help(hint).accessibilityElement(children: .ignore).accessibilityLabel(hint)
                }
            }
        }
    }
}
