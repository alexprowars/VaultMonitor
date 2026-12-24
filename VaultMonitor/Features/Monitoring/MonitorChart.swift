import Charts
import SwiftUI

struct MonitorTrace: Identifiable {
    let field: MonitorField
    let points: [Point]
    var id: MonitorField { field }

    struct Point: Identifiable {
        let date: Date
        let value: Double
        let line: Int
        var single: Bool = true
        var id: Date { date }
    }

    init(_ field: MonitorField, samples: [MonitorSample], step: Int64) {
        self.field = field
        var line = 0
        var result: [Point] = []
        var previous: MonitorSample?
        for sample in samples {
            guard let value = sample[field] else { previous = nil; continue }
            if previous?.segment != sample.segment || sample.time - (previous?.time ?? 0) > step * 2 {
                line += 1
            }
            let first = result.last?.line != line
            if !first { result[result.count - 1].single = false }
            result.append(Point(date: sample.date, value: value, line: line, single: first))
            previous = sample
        }
        points = result
    }
}

extension MonitorField {
    var tint: Color {
        switch self {
        case .cpu: Palette.Chart.cpu
        case .ram, .capacity: Palette.Chart.memory
        case .read, .readOps: Palette.Chart.disk
        case .write, .writeOps: Palette.Chart.diskWrite
        case .received: Palette.Chart.received
        case .sent: Palette.Chart.sent
        case .temperature: Palette.amber
        case .watts: Palette.green
        }
    }
}

struct MonitorChart<Heading: View>: View {
    let symbol: String
    let fields: [MonitorField]
    let samples: [MonitorSample]
    let step: Int64
    let period: MonitorPeriod
    let end: Date
    @Binding var highlighted: Int64?
    @Binding var iops: Bool
    var height: CGFloat? = 198
    @ViewBuilder let heading: () -> Heading

    private var start: Date { end.addingTimeInterval(-period.duration) }
    private var inspected: MonitorSample? {
        guard let highlighted else { return samples.last }
        return samples.first(where: { $0.time == highlighted })
    }

    private func ceiling(_ traces: [MonitorTrace]) -> Double {
        if fields.first == .cpu { return 100 }
        let peak = traces.compactMap { $0.points.map(\.value).max() }.max() ?? 0
        if fields.first == .temperature { return max(40, ceil(peak / 10) * 10) }
        if fields.first == .watts { return max(1, ceil(peak * 1.1)) }
        if fields.first == .ram {
            return max(1, peak, samples.compactMap { $0[.capacity] }.max() ?? 0)
        }
        var maximum: Double = fields.first == .readOps ? 1 : 1024
        while maximum < peak * 1.04 { maximum *= 2 }
        return maximum
    }

    var body: some View {
        let traces = fields.map { MonitorTrace($0, samples: samples, step: step) }
        let maximum = ceiling(traces)
        VStack(alignment: .leading, spacing: Spacing.compact) {
            HStack(spacing: Spacing.small) {
                Image(systemName: symbol).foregroundStyle(fields[0].tint)
                heading().font(.groupHeading).lineLimit(1)
                Spacer(minLength: 0)
                if fields.first == .read || fields.first == .readOps {
                    Picker(tr("Disk units"), selection: $iops) {
                        Text(tr("B/s")).tag(false)
                        Text("IOPS").tag(true)
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 116).controlSize(.small)
                }
            }.frame(height: 23)
            HStack(spacing: Spacing.row) {
                ForEach(fields, id: \.self) { field in
                    HStack(spacing: Spacing.small) {
                        if fields.count > 1 {
                            StatusDot(color: field.tint)
                            Text(field.title).foregroundStyle(Palette.muted)
                        }
                        Text(field.formatted(inspected?[field])).fontWeight(.semibold).monospacedDigit()
                        if field == .ram, let limit = inspected?[.capacity] {
                            Text("/ " + Format.bytes(limit)).foregroundStyle(Palette.muted)
                        }
                    }
                }
            }.lineLimit(1).font(.panelText).minimumScaleFactor(0.75)
            if traces.allSatisfy({ $0.points.isEmpty }) {
                Text(tr("No samples in this interval")).foregroundStyle(Palette.muted).font(.panelText)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                chart(traces, maximum: maximum)
            }
        }.padding(Spacing.panel).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .frame(height: height).panel()
    }

    private func chart(_ traces: [MonitorTrace], maximum: Double) -> some View {
        let selection = inspected?.date
        return Chart {
            ForEach(traces) { trace in
                ForEach(trace.points) { point in
                    LineMark(x: .value(tr("Time"), point.date), y: .value(tr("Value"), point.value),
                             series: .value(tr("Metric"), "\(trace.field.rawValue)-\(point.line)"))
                    .foregroundStyle(trace.field.tint)
                    .lineStyle(StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round))
                    if point.date == selection || point.single {
                        PointMark(x: .value(tr("Time"), point.date), y: .value(tr("Value"), point.value))
                            .foregroundStyle(trace.field.tint).symbolSize(22)
                    }
                }
            }
            if highlighted != nil, let sample = inspected {
                RuleMark(x: .value(tr("Time"), sample.date))
                    .foregroundStyle(Palette.muted).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
        }
        .chartLegend(.hidden)
        .chartXScale(domain: start...end)
        .chartYScale(domain: min(0, traces.flatMap(\.points).map(\.value).min() ?? 0)...maximum)
        .chartYAxis {
            AxisMarks(position: .leading, values: [0, maximum / 2, maximum]) { tick in
                AxisGridLine().foregroundStyle(Palette.grid)
                if let value = tick.as(Double.self) {
                    AxisValueLabel {
                        Text(fields.first == .readOps ? Format.number(value) : fields[0].formatted(value))
                            .font(.detailText).foregroundStyle(Palette.muted)
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: (0...3).map { start.addingTimeInterval(period.duration * Double($0) / 3) }) { tick in
                AxisGridLine().foregroundStyle(Palette.grid)
                if let date = tick.as(Date.self) {
                    AxisValueLabel(anchor: tick.index == 3 ? .topTrailing : .topLeading) {
                        Text(axisText(date)).font(.detailText).foregroundStyle(Palette.muted)
                    }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { frame in
                Color.clear.contentShape(Rectangle()).onContinuousHover { phase in
                    guard case .active(let location) = phase, let plot = proxy.plotFrame,
                          frame[plot].contains(location),
                          let date: Date = proxy.value(atX: location.x - frame[plot].minX) else {
                        highlighted = nil
                        return
                    }
                    let nearest = samples.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
                    highlighted = nearest.flatMap { abs($0.date.timeIntervalSince(date)) * 1000 <= Double(step) ? $0.time : nil }
                }
            }
        }
    }

    private func axisText(_ date: Date) -> String {
        let style: Date.FormatStyle = period == .week || period == .month ? .dateTime.day().month(.abbreviated) : .dateTime.hour().minute()
        return date.formatted(style.locale(Localization.shared.selection.locale))
    }
}
