import Charts
import SwiftUI

struct ActivityChart: View {
    let history: [Reading]
    let recent: [MonitorSample]
    @Binding var period: ActivityRange
    let network: Bool

    private var timeMarks: AxisMarkValues {
        switch period {
        case .minute: .stride(by: .second, count: 15)
        case .fiveMinutes: .stride(by: .minute)
        case .fifteenMinutes: .stride(by: .minute, count: 3)
        }
    }

    private func ceiling(for samples: [ActivitySeries.Sample]) -> Double {
        guard network else { return 100 }
        let peak = samples.map { max($0.primary, $0.secondary ?? 0) }.max() ?? 0
        var limit = 1024.0
        while limit < peak * 1.07 { limit *= 2 }
        return limit
    }

    var body: some View {
        let series = ActivitySeries(history: history, recent: recent, period: period, network: network)
        let upper = ceiling(for: series.samples)
        let primaryColor = network ? Palette.Chart.received : Palette.Chart.cpu
        VStack(spacing: Spacing.compact) {
            HStack(spacing: Spacing.small) {
                Text(network ? tr("Network Throughput") : tr("CPU Usage"))
                    .font(.groupHeading)
                Spacer(minLength: 0)
                if network {
                    legend(tr("Download"), color: primaryColor)
                    legend(tr("Upload"), color: Palette.Chart.sent).padding(.leading, Spacing.compact)
                } else {
                    Menu {
                        Picker(tr("Chart time range"), selection: $period) {
                            ForEach(ActivityRange.allCases, id: \.self) { range in
                                Text(range.title).tag(range)
                            }
                        }
                    } label: {
                        HStack(spacing: 9) {
                            Text(period.title)
                            Image(systemName: "chevron.down").font(.system(size: 10, weight: .medium))
                        }.font(.panelText).padding(.horizontal, Spacing.control).frame(height: 24).panel(Palette.chrome, radius: 7)
                    }.barMenu().fixedSize().help(tr("Change the time range for both charts"))
                }
            }.lineLimit(1).minimumScaleFactor(0.78).frame(height: 24)

            Chart(series.samples) { point in
                AreaMark(x: .value(tr("Time"), point.date), y: .value(tr("Value"), point.primary))
                    .foregroundStyle(LinearGradient(colors: [primaryColor.opacity(0.24), primaryColor.opacity(0.025)],
                                                    startPoint: .top, endPoint: .bottom))
                    .interpolationMethod(.monotone)
                LineMark(x: .value(tr("Time"), point.date), y: .value(tr("Value"), point.primary),
                         series: .value(tr("Metric"), network ? tr("Download") : "CPU"))
                    .foregroundStyle(primaryColor).interpolationMethod(.monotone)
                    .lineStyle(StrokeStyle(lineWidth: 1.6, lineCap: .round))
                if let value = point.secondary {
                    LineMark(x: .value(tr("Time"), point.date), y: .value(tr("Value"), value),
                             series: .value(tr("Metric"), tr("Upload")))
                        .foregroundStyle(Palette.Chart.sent).interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: 1.45, lineCap: .round))
                }
            }
            .chartLegend(.hidden).chartXScale(domain: series.range).chartYScale(domain: 0...upper)
            .chartXAxis {
                AxisMarks(values: timeMarks) { _ in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.75)).foregroundStyle(Palette.grid)
                    AxisValueLabel(format: period == .minute ? .dateTime.minute().second() : .dateTime.hour().minute())
                        .font(.detailText).foregroundStyle(Palette.symbol)
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: [0, upper / 4, upper / 2, upper * 0.75, upper]) { axis in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.75)).foregroundStyle(Palette.grid)
                    if let value = axis.as(Double.self) {
                        AxisValueLabel {
                            Text(network ? Format.rate(value) : Format.percent(value))
                                .font(.detailText).foregroundStyle(Palette.symbol)
                        }
                    }
                }
            }
            .chartPlotStyle { plot in
                plot.overlay(alignment: .bottom) { Palette.muted.opacity(0.3).frame(height: 1) }
                    .overlay(alignment: .leading) { Palette.muted.opacity(0.3).frame(width: 1) }
            }
        }.padding(.horizontal, 15).padding(.top, 9).padding(.bottom, 9)
            .frame(maxWidth: .infinity, maxHeight: .infinity).panel()
    }

    private func legend(_ title: String, color: Color) -> some View {
        HStack(spacing: Spacing.small) { StatusDot(color: color); Text(title).font(.panelText) }
    }
}
