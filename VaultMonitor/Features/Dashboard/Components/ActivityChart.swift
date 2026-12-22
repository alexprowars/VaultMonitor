import Charts
import SwiftUI

struct ActivityChart: View {
    let history: [Reading]
    let recent: [MonitorSample]
    @Binding var minutes: Int
    let network: Bool

    private struct Sample: Identifiable {
        var id: Date { date }
        let date: Date
        let primary: Double
        let secondary: Double?
    }

    private func ceiling(for samples: [Sample]) -> Double {
        guard network else { return 100 }
        let peak = samples.map { max($0.primary, $0.secondary ?? 0) }.max() ?? 0
        var limit = 1024.0
        while limit < peak * 1.07 { limit *= 2 }
        return limit
    }

    var body: some View {
        let end = history.last?.date ?? .now
        let start = end.addingTimeInterval(-Double(minutes * 60))
        let prior = recent.compactMap { point -> Sample? in
            guard point.date >= start, point.date < (history.first?.date ?? end),
                  let value = point[network ? .received : .cpu] else { return nil }
            return Sample(date: point.date, primary: value, secondary: network ? point[.sent] : nil)
        }
        let samples = prior + history.compactMap { reading -> Sample? in
            guard reading.date >= start, let value = network ? reading.download : reading.cpu else { return nil }
            return Sample(date: reading.date, primary: value, secondary: network ? reading.upload : nil)
        }
        let upper = ceiling(for: samples)
        VStack(spacing: 7) {
            HStack(spacing: Spacing.small) {
                Text(network ? tr("Network Throughput") : tr("CPU Usage"))
                    .font(.system(size: 15, weight: .bold)).tracking(-0.2)
                Spacer(minLength: 0)
                if network {
                    legend(tr("Download"), color: Palette.accent)
                    legend(tr("Upload"), color: Palette.cyan).padding(.leading, 7)
                } else {
                    Menu {
                        Picker(tr("Chart time range"), selection: $minutes) {
                            Text(tr("Last minute")).tag(1)
                            Text(tr("Last 5 min")).tag(5)
                        }
                    } label: {
                        HStack(spacing: 9) {
                            Text(minutes == 1 ? tr("Last minute") : tr("Last 5 min"))
                            Image(systemName: "chevron.down").font(.system(size: 10, weight: .medium))
                        }.font(.panelText).padding(.horizontal, Spacing.control).frame(height: 24).panel(Palette.chrome, radius: 7)
                    }.barMenu().fixedSize().help(tr("Change the time range for both charts"))
                }
            }.lineLimit(1).minimumScaleFactor(0.78).frame(height: 24)

            Chart(samples) { point in
                AreaMark(x: .value(tr("Time"), point.date), y: .value(tr("Value"), point.primary))
                    .foregroundStyle(LinearGradient(colors: [Palette.accent.opacity(0.24), Palette.accent.opacity(0.025)],
                                                    startPoint: .top, endPoint: .bottom))
                    .interpolationMethod(.monotone)
                LineMark(x: .value(tr("Time"), point.date), y: .value(tr("Value"), point.primary),
                         series: .value(tr("Metric"), network ? tr("Download") : "CPU"))
                    .foregroundStyle(Palette.accent).interpolationMethod(.monotone)
                    .lineStyle(StrokeStyle(lineWidth: 1.6, lineCap: .round))
                if let value = point.secondary {
                    LineMark(x: .value(tr("Time"), point.date), y: .value(tr("Value"), value),
                             series: .value(tr("Metric"), tr("Upload")))
                        .foregroundStyle(Palette.cyan).interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: 1.45, lineCap: .round))
                }
            }
            .chartLegend(.hidden).chartXScale(domain: start...end).chartYScale(domain: 0...upper)
            .chartXAxis {
                AxisMarks(values: .stride(by: .second, count: minutes == 1 ? 15 : 60)) { _ in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.75)).foregroundStyle(Palette.grid)
                    AxisValueLabel(format: minutes == 1 ? .dateTime.minute().second() : .dateTime.hour().minute())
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
        HStack(spacing: 5) { StatusDot(color: color); Text(title).font(.panelText) }
    }
}
