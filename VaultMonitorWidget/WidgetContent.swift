import Charts
import SwiftUI
import WidgetKit

struct WidgetBackdrop: View {
    @Environment(\.colorScheme) private var scheme
    let network: Bool

    var body: some View {
        let dark = scheme == .dark
        let tint = network ? Color.orange : Color.indigo
        ZStack {
            Color(white: dark ? 0.095 : 0.99)
            LinearGradient(colors: [tint.opacity(dark ? 0.13 : 0.08), tint.opacity(0.01)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }
}

struct WidgetContent: View {
    let sample: ServerSnapshot?
    let network: Bool
    let family: WidgetFamily
    @Environment(\.colorScheme) private var scheme
    @Environment(\.locale) private var locale

    private var compact: Bool { family == .systemSmall }
    private var large: Bool { family == .systemLarge }
    private var muted: Color { .primary.opacity(0.72) }
    private var tint: Color {
        if network {
            return scheme == .dark ? Color(red: 1, green: 0.64, blue: 0.30) : Color(red: 0.82, green: 0.34, blue: 0.06)
        }
        return scheme == .dark ? Color(red: 0.46, green: 0.64, blue: 1) : Color(red: 0.20, green: 0.36, blue: 0.86)
    }
    private var accent: LinearGradient {
        LinearGradient(colors: [tint, network ? Color(red: 1, green: 0.45, blue: 0.26) : Color.indigo],
                       startPoint: .leading, endPoint: .trailing)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if let sample {
                Spacer(minLength: 5).frame(maxHeight: large ? 10 : nil)
                headline(sample).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 7).frame(maxHeight: large ? 18 : nil)
                Rectangle().fill(.primary.opacity(0.12)).frame(height: 1)
                details(sample).fixedSize(horizontal: false, vertical: true).padding(.top, compact ? 6 : 7)
                if large {
                    history(sample).padding(.top, 14)
                }
            } else {
                Spacer(minLength: 6)
                Text("No readings").font(.system(size: 14, weight: .bold))
                Text("Open VaultMonitor, enable desktop widgets and connect to a server.")
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(muted)
                    .padding(.top, 3)
                Spacer(minLength: 0)
            }
        }
        .font(.system(size: compact ? 10.5 : 11, weight: .medium))
        .monospacedDigit().minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var header: some View {
        let side: CGFloat = compact ? 20 : 23
        let tile = RoundedRectangle(cornerRadius: side * 0.28, style: .continuous)
        return HStack(spacing: 7) {
            Image(systemName: network ? "network" : "server.rack")
                .font(.system(size: compact ? 10 : 12, weight: .semibold)).foregroundStyle(tint)
                .frame(width: side, height: side)
                .background(tint.opacity(0.15), in: tile)
                .overlay(tile.strokeBorder(tint.opacity(0.22), lineWidth: 0.5))
                .widgetAccentable().accessibilityHidden(true)
            Text(verbatim: sample?.name ?? "VaultMonitor")
                .font(.system(size: compact ? 12 : 12.5, weight: .bold))
                .lineLimit(1).truncationMode(.middle)
        }
    }

    private func headline(_ sample: ServerSnapshot) -> some View {
        let peak = sample.history?.network.compactMap { $0 }.max() ?? sample.speed
        let progress = network ? (sample.speed ?? 0) / max(peak ?? 0, 1) : (sample.cpu ?? 0) / 100
        return VStack(alignment: .leading, spacing: 3) {
            Group {
                if network {
                    if compact { Text("Total \(rate(sample.speed))") }
                    else { Text("Network speed \(rate(sample.speed))") }
                } else {
                    if compact { Text("CPU \(percent(sample.cpu))") }
                    else { Text("CPU usage \(percent(sample.cpu))") }
                }
            }.font(.system(size: large ? 15 : 13, weight: .bold)).lineLimit(1)
            Group {
                if network {
                    if large, sample.speed != nil, let peak, peak > 0 {
                        Text("\(percent(progress * 100)) of the 15 min peak")
                    } else {
                        Text("15 min peak \(rate(peak))")
                    }
                } else {
                    Text("15 min average \(percent(sample.history?.averageCPU))")
                }
            }.foregroundStyle(muted).lineLimit(1)
            Capsule().fill(.primary.opacity(0.12))
                .overlay(alignment: .leading) {
                    GeometryReader { geo in
                        if progress > 0 {
                            Capsule().fill(accent)
                                .frame(width: min(geo.size.width, max(2, progress * geo.size.width)))
                                .widgetAccentable()
                        }
                    }
                }
                .frame(height: compact ? 7 : 9).padding(.top, compact ? 2 : 5)
                .accessibilityHidden(true)
        }
    }

    private func details(_ sample: ServerSnapshot) -> some View {
        VStack(spacing: 4) {
            if network {
                row("Download", value: rate(sample.download))
                row("Upload", value: rate(sample.upload))
            } else {
                row(compact ? "RAM" : "Memory", value: percent(sample.memory),
                    capacity: usage(sample.memory, sample.memoryCapacity))
                row(compact ? "Disk" : "Root disk", value: percent(sample.disk),
                    capacity: usage(sample.disk, sample.diskCapacity))
            }
        }
        .lineLimit(1)
    }

    private func row(_ title: LocalizedStringKey, value: String, capacity: String? = nil) -> some View {
        HStack(spacing: 5) {
            Text(title).foregroundStyle(muted)
            Spacer(minLength: 0)
            if !compact, let capacity {
                Text(verbatim: capacity).foregroundStyle(muted)
            }
            Text(verbatim: value).fontWeight(.bold)
                .frame(minWidth: !compact && !network ? 36 : 0, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func history(_ sample: ServerSnapshot) -> some View {
        let values = network ? sample.history?.network : sample.history?.cpu
        if let values, let peak = values.compactMap({ $0 }).max() {
            VStack(spacing: 5) {
                HStack {
                    Text("Last 15 min")
                    Spacer()
                    if network {
                        Text("Peak \(rate(peak))")
                    } else {
                        Text("Peak \(percent(peak))")
                    }
                }.lineLimit(1).foregroundStyle(muted)
                WidgetTrend(values: values, peak: peak, tint: tint)
                    .accessibilityHidden(true)
                HStack {
                    Text(sample.date.addingTimeInterval(-ServerSnapshot.History.duration), format: .dateTime.hour().minute())
                    Spacer()
                    Text(sample.date, format: .dateTime.hour().minute())
                }.foregroundStyle(muted).font(.system(size: 10, weight: .medium))
            }
        } else {
            Text("Waiting for readings").foregroundStyle(muted)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func percent(_ value: Double?) -> String {
        guard let value else { return "—" }
        return String(Int(min(100, max(0, value)).rounded())) + "%"
    }

    private func rate(_ value: Double?) -> String {
        guard let value else { return "—" }
        return scaled(value, speed: true)
    }

    private func usage(_ percent: Double, _ capacity: Double?) -> String? {
        guard let capacity, capacity > 0 else { return nil }
        return scaled(capacity * percent / 100) + " / " + scaled(capacity)
    }

    private func scaled(_ amount: Double, speed: Bool = false) -> String {
        let units: [String.LocalizationValue] = speed ? ["B/s", "KB/s", "MB/s", "GB/s", "TB/s"] : ["B", "KB", "MB", "GB", "TB"]
        var value = max(0, amount)
        var index = 0
        while value >= 1024 && index < units.count - 1 { value /= 1024; index += 1 }
        let number = value.formatted(.number.precision(.fractionLength(0...1)).locale(locale))
        return number + " " + String(localized: units[index], locale: locale)
    }
}

private struct WidgetTrend: View {
    let values: [Double?]
    let peak: Double
    let tint: Color

    private struct Point: Identifiable {
        let id: Int
        let amount: Double
        let segment: Int
        let isolated: Bool
    }

    private var points: [Point] {
        var segment = 0
        return values.indices.compactMap { index in
            guard let amount = values[index] else {
                segment += 1
                return nil
            }
            let start = index == 0 || values[index - 1] == nil
            let end = index == values.count - 1 || values[index + 1] == nil
            return Point(id: index, amount: amount, segment: segment, isolated: start && end)
        }
    }

    var body: some View {
        let series = points
        let upper = max(peak, 1)
        Chart {
            ForEach([0.25, 0.5, 0.75], id: \.self) { fraction in
                RuleMark(y: .value("Level", upper * fraction))
                    .foregroundStyle(.primary.opacity(0.10))
                    .lineStyle(StrokeStyle(lineWidth: 0.7, dash: [3, 4]))
            }
            ForEach(series) { point in
                let x = PlottableValue.value("Interval", point.id)
                let y = PlottableValue.value("Value", point.amount)
                let group = PlottableValue.value("Segment", point.segment)
                AreaMark(x: x, y: y, series: group)
                    .interpolationMethod(.monotone)
                    .foregroundStyle(LinearGradient(colors: [tint.opacity(0.32), tint.opacity(0.02)],
                                                    startPoint: .top, endPoint: .bottom))
                LineMark(x: x, y: y, series: group)
                    .interpolationMethod(.monotone)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .foregroundStyle(tint)
                if point.id == series.last?.id {
                    PointMark(x: x, y: y).symbolSize(125).foregroundStyle(tint.opacity(0.2))
                    PointMark(x: x, y: y).symbolSize(34).foregroundStyle(tint)
                } else if point.isolated {
                    PointMark(x: x, y: y).symbolSize(18).foregroundStyle(tint)
                }
            }
        }
        .chartXScale(domain: 0...max(1, values.count - 1), range: .plotDimension(padding: 5))
        .chartYScale(domain: 0...upper, range: .plotDimension(padding: 6))
        .chartXAxis(.hidden).chartYAxis(.hidden).chartLegend(.hidden)
        .overlay(alignment: .bottom) { Rectangle().fill(.primary.opacity(0.12)).frame(height: 1) }
        .widgetAccentable()
    }
}

extension ServerSnapshot {
    // Widget gallery only. Live widgets never substitute sample data for missing readings.
    static func preview(at date: Date) -> Self {
        let cpu: [Double?] = [9, 10, 4, 9, 20, 33, 18, 12, 14, 16, 17, 25, 16, 5, 6, 8,
                              10, 7, 22, 38, 45, 28, 12, 28, 35, 18, 43, 62, 48, 41, 26]
        let speeds: [Double] = [1, 0.4, 2, 1.8, 2.4, 4.1, 3, 0.7, 1, 0, 0.3, 0.8, 1.7, 2.5, 0.9, 1,
                                 1.4, 2.6, 0.7, 3, 6, 4.3, 2.2, 1.2, 1.9, 2.4, 4.7, 5.2, 1.8, 2.1, 3.75]
        return ServerSnapshot(name: "VaultMonitor", date: date, cpu: 26, memory: 58, disk: 42,
                              download: 3_747_160, upload: 185_000, memoryCapacity: 17_179_869_184,
                              diskCapacity: 549_755_813_888, history: History(cpu: cpu,
                              network: speeds.map { $0 * 1_048_576 }, averageCPU: 21))
    }
}
