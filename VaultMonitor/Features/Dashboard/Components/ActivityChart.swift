import Charts
import SwiftUI

struct ActivityChart: View {
    let history: [Reading]
    let recent: [MonitorSample]
    let title: String
    let metric: ActivityMetric
    let period: ActivityRange

    private var timeMarks: AxisMarkValues {
        switch period {
        case .minute: .stride(by: .second, count: 15)
        case .fiveMinutes: .stride(by: .minute)
        case .fifteenMinutes: .stride(by: .minute, count: 3)
        }
    }

    private func ceiling(for samples: [ActivitySeries.Sample]) -> Double {
        if metric == .cpu { return 100 }
        let peak = samples.reduce(0.0) { max($0, $1.primary, $1.secondary ?? 0) }
        if metric == .memory { return max(1, history.last?.memoryTotal ?? 0, peak) }
        var limit = metric == .iops ? 4.0 : 1024.0
        while limit < peak * 1.07 { limit *= 2 }
        return limit
    }

    var body: some View {
        let series = ActivitySeries(history: history, recent: recent, period: period, metric: metric)
        let upper = ceiling(for: series.samples)
        let primary = metric.primary
        VStack(spacing: Spacing.compact) {
            HStack(spacing: Spacing.small) {
                Text(title).font(.groupHeading)
                Spacer(minLength: 0)
                if let secondary = metric.secondary {
                    legend(primary)
                    legend(secondary).padding(.leading, Spacing.compact)
                } else {
                    Text(primary.formatted(series.samples.last?.primary))
                        .monospacedDigit().foregroundStyle(primary.tint)
                }
            }.lineLimit(1).minimumScaleFactor(0.78).frame(height: 24)

            Chart(series.samples) { point in
                let time = PlottableValue.value(tr("Time"), point.date)
                let value = PlottableValue.value(tr("Value"), point.primary)
                let trace = PlottableValue.value(tr("Metric"), point.segment * 2)
                if point.isolated {
                    PointMark(x: time, y: value).foregroundStyle(primary.tint).symbolSize(16)
                } else {
                    AreaMark(x: time, y: value, series: trace, stacking: .unstacked)
                        .foregroundStyle(LinearGradient(colors: [primary.tint.opacity(0.24), primary.tint.opacity(0.025)],
                                                        startPoint: .top, endPoint: .bottom))
                        .interpolationMethod(.monotone)
                    LineMark(x: time, y: value, series: trace)
                        .foregroundStyle(primary.tint).interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: 1.6, lineCap: .round))
                }
                if let value = point.secondary, let secondary = metric.secondary {
                    if point.isolated {
                        PointMark(x: time, y: .value(tr("Value"), value)).foregroundStyle(secondary.tint).symbolSize(16)
                    } else {
                        LineMark(x: time, y: .value(tr("Value"), value), series: .value(tr("Metric"), point.segment * 2 + 1))
                            .foregroundStyle(secondary.tint).interpolationMethod(.monotone)
                            .lineStyle(StrokeStyle(lineWidth: 1.45, lineCap: .round))
                    }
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
                            Text(primary.formatted(value)).font(.detailText).foregroundStyle(Palette.symbol)
                        }
                    }
                }
            }
            .chartPlotStyle { plot in
                plot.overlay(alignment: .bottom) { Palette.muted.opacity(0.3).frame(height: 1) }
                    .overlay(alignment: .leading) { Palette.muted.opacity(0.3).frame(width: 1) }
            }
            .overlay {
                if series.samples.isEmpty { Text(tr("No samples in this interval")).foregroundStyle(Palette.muted) }
            }
        }.padding(.horizontal, 15).padding(.vertical, 9)
            .frame(maxWidth: .infinity, maxHeight: .infinity).panel()
    }

    private func legend(_ field: MonitorField) -> some View {
        HStack(spacing: Spacing.small) { StatusDot(color: field.tint); Text(field.title).font(.panelText) }
    }
}
