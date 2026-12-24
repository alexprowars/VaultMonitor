import SwiftUI

extension DashboardKind {
    var tint: Color {
        switch self {
        case .cpu, .cpuChart, .processor, .cores, .cpuHeatmap: Palette.Chart.cpu
        case .memory, .memoryChart, .swap: Palette.Chart.memory
        case .disk, .diskChart, .diskActivity, .iops, .temperature: Palette.Chart.disk
        case .network, .networkChart, .traffic: Palette.Chart.network
        case .gpu: Palette.Chart.gpu
        case .load, .services, .power: Palette.green
        case .docker, .machines, .serverInfo, .summary: Palette.blue
        }
    }
}

struct MetricCard: View {
    let widget: DashboardWidget
    let latest: Reading
    let history: [Reading]
    let narrow: Bool
    let short: Bool

    private var metric: DashboardKind { widget.kind }

    private var capacity: (used: Double, total: Double) {
        switch metric {
        case .memory: (latest.memoryUsed, latest.memoryTotal)
        case .swap: (latest.swapUsed, latest.swapTotal)
        default: (latest.diskUsed, latest.diskTotal)
        }
    }

    private var percent: Double? {
        capacity.total > 0 ? capacity.used / capacity.total * 100 : nil
    }

    private var asPercent: Bool { metric == .disk || widget.showPercent }

    private var value: String {
        switch metric {
        case .cpu: Format.percent(latest.cpu)
        case .memory, .swap, .disk:
            asPercent || percent == nil ? Format.percent(percent) : Format.capacity(capacity.used, capacity.total)
        case .network: Format.rate(latest.networkRate)
        case .temperature: MonitorField.temperature.formatted(latest.temperature)
        case .load: Format.loadAverage(latest.load, compact: widget.size == .small)
        default: "—"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DashboardTitle(kind: metric)
            Text(value).font(metric == .memory || metric == .swap || metric == .load ? .memoryValue : .metricValue)
                .monospacedDigit().tracking(-0.6).lineLimit(1).minimumScaleFactor(0.6)
                .frame(height: 30, alignment: .leading).padding(.top, Spacing.tight)
            secondary
                .font(.panelText).monospacedDigit().foregroundStyle(Palette.symbol)
                .lineLimit(1).minimumScaleFactor(0.75).frame(height: metric == .cpu ? 0 : 19)
            Spacer(minLength: 3)
            chart
        }.padding(.top, short ? 9 : 14).padding(.bottom, short ? 7 : 10).padding(.horizontal, narrow ? 13 : 18)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).panel()
    }

    @ViewBuilder private var secondary: some View {
        switch metric {
        case .memory where widget.showSwap:
            Text(tr("Swap") + "  " + (latest.swapTotal > 0 ? Format.capacity(latest.swapUsed, latest.swapTotal) : "—"))
        case .memory, .disk, .swap:
            if let percent {
                if asPercent { Text(Format.capacity(capacity.used, capacity.total)) }
                else { Text(tr("\(Format.percent(percent.rounded())) used")) }
            } else { Text(metric == .swap ? tr("Swap disabled") : tr("Unavailable")) }
        case .network:
            HStack(spacing: narrow ? Spacing.compact : Spacing.section) {
                speed("arrow.down", latest.download, color: Palette.Chart.received)
                speed("arrow.up", latest.upload, color: Palette.Chart.sent)
            }.font(narrow ? .detailText : .panelText)
        case .temperature:
            Text(latest.temperature == nil ? tr("Unavailable") : tr("Last 5 min"))
        case .load:
            Text("1 / 5 / 15 " + tr("min"))
        default: EmptyView()
        }
    }

    @ViewBuilder private var chart: some View {
        switch metric {
        case .cpu where widget.showCores:
            CoreBars(cores: latest.coreUsage).frame(height: short ? 26 : 40)
        case .cpu, .network, .temperature, .load:
            Sparkline(values: values, color: metric.tint, minimumPeak: metric == .cpu ? 30 : 1)
                .frame(maxWidth: .infinity).frame(height: short ? 17 : 30)
        default:
            if let percent {
                GeometryReader { frame in
                    RoundedRectangle(cornerRadius: 5).fill(Palette.track).overlay(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 5).fill(metric.tint)
                            .frame(width: frame.size.width * min(1, max(0, percent / 100)))
                    }
                }.frame(height: short ? 10 : 13).padding(.bottom, short ? 7 : 10)
            }
        }
    }

    private var values: [Double] {
        switch metric {
        case .cpu: history.compactMap(\.cpu)
        case .network: history.compactMap(\.networkRate)
        case .temperature: history.compactMap(\.temperature)
        case .load:
            history.compactMap { sample in
                guard let field = sample.load.split(separator: " ").first,
                      let value = Double(field), value.isFinite, value >= 0 else { return nil }
                return value
            }
        default: []
        }
    }

    private func speed(_ symbol: String, _ rate: Double?, color: Color) -> some View {
        HStack(spacing: Spacing.tight) {
            Image(systemName: symbol).foregroundStyle(color).fontWeight(.semibold)
            Text(Format.rate(rate)).monospacedDigit()
        }
    }
}
