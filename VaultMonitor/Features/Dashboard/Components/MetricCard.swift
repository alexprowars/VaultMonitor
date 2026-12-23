import SwiftUI

enum Metric: String, CaseIterable {
    case cpu = "CPU", memory = "Memory", disk = "Disk", network = "Network"

    var title: String {
        switch self {
        case .cpu: "CPU"
        case .memory: tr("Memory")
        case .disk: tr("Disk")
        case .network: tr("Network")
        }
    }

    var tint: Color {
        switch self {
        case .cpu: Palette.Chart.cpu
        case .memory: Palette.Chart.memory
        case .disk: Palette.Chart.disk
        case .network: Palette.Chart.network
        }
    }

    var icon: String {
        switch self {
        case .cpu: "cpu"
        case .memory: "memorychip"
        case .disk: "internaldrive"
        case .network: "arrow.up.arrow.down"
        }
    }
}

struct MetricCard: View {
    let metric: Metric
    let latest: Reading
    let history: [Reading]
    let narrow: Bool
    let short: Bool

    private func total(_ sample: Reading) -> Double? {
        guard let down = sample.download, let up = sample.upload else { return nil }
        return down + up
    }

    private var value: String {
        switch metric {
        case .cpu: Format.percent(latest.cpu)
        case .memory: Format.capacity(latest.memoryUsed, latest.memoryTotal)
        case .disk: Format.percent(latest.diskPercent)
        case .network: Format.rate(total(latest))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Spacing.compact) {
                Image(systemName: metric.icon).font(.panelSymbol).foregroundStyle(metric.tint)
                Text(metric.title).font(.groupHeading)
            }.frame(height: 21)
            Text(value).font(metric == .memory ? .memoryValue : .metricValue)
                .monospacedDigit().tracking(-0.6).lineLimit(1).minimumScaleFactor(0.65)
                .frame(height: 30, alignment: .leading).padding(.top, Spacing.tight)
            Group {
                switch metric {
                case .cpu: EmptyView()
                case .memory: Text(tr("\(Format.percent(latest.memoryPercent.rounded())) used"))
                case .disk: Text(Format.capacity(latest.diskUsed, latest.diskTotal))
                case .network:
                    HStack(spacing: narrow ? Spacing.compact : Spacing.section) {
                        speed("arrow.down", latest.download, color: Palette.Chart.received)
                        speed("arrow.up", latest.upload, color: Palette.Chart.sent)
                    }.font(narrow ? .detailText : .panelText)
                }
            }
            .font(.panelText).monospacedDigit().foregroundStyle(Palette.symbol)
            .lineLimit(1).minimumScaleFactor(0.75).frame(height: metric == .cpu ? 0 : 19)
            Spacer(minLength: 3)
            if metric == .cpu || metric == .network {
                Sparkline(values: metric == .cpu ? history.compactMap(\.cpu) : history.compactMap(total),
                          color: metric.tint, minimumPeak: metric == .cpu ? 30 : 1)
                    .frame(maxWidth: .infinity).frame(height: short ? 17 : 30)
            } else {
                let fraction = (metric == .memory ? latest.memoryPercent : latest.diskPercent) / 100
                GeometryReader { frame in
                    RoundedRectangle(cornerRadius: 5).fill(Palette.track).overlay(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 5).fill(metric.tint)
                            .frame(width: frame.size.width * min(1, max(0, fraction)))
                    }
                }.frame(height: short ? 10 : 13).padding(.bottom, short ? 7 : 10)
            }
        }.padding(.top, short ? 9 : 14).padding(.bottom, short ? 7 : 10).padding(.horizontal, narrow ? 13 : 18)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).panel()
    }

    private func speed(_ symbol: String, _ rate: Double?, color: Color) -> some View {
        HStack(spacing: Spacing.tight) {
            Image(systemName: symbol).foregroundStyle(color).fontWeight(.semibold)
            Text(Format.rate(rate)).monospacedDigit()
        }
    }
}
