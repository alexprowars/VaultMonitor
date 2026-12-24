import SwiftUI

struct SensorTrace: Decodable, Sendable, Identifiable {
    let name: String
    let values: [Double?]
    var id: String { name }
    var field: MonitorField { name.hasPrefix("W ") ? .watts : .temperature }
    var title: String { field.title + " · " + label }
    var label: String {
        if field == .watts { return String(name.dropFirst(2)) }
        if name.hasPrefix("Disk ") { return tr("Disk") + " " + name.dropFirst(5) }
        return name
    }

    func samples(_ points: [MonitorSample]) -> [MonitorSample] {
        zip(points, values).map { point, reading in
            var values = Array<Double?>(repeating: nil, count: field.rawValue + 1)
            values[field.rawValue] = reading
            return MonitorSample(date: point.date, segment: point.segment, values: values)
        }
    }
}

struct NetworkVolume: Decodable, Sendable {
    let rx, tx, observed: Int64
}

struct TrafficPanel: View {
    let data: MonitorHistory
    let period: MonitorPeriod

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.compact) {
            if let volume = data.traffic, volume.observed > 0 {
                HStack {
                    Label(tr("Traffic") + " · " + period.title, systemImage: "network").font(.groupHeading)
                    Spacer()
                    let coverage = min(1, Double(volume.observed) / 1000 / period.duration)
                    Text(tr("Coverage") + " " + Format.percent(100 * coverage))
                        .foregroundStyle(coverage < 0.99 ? Palette.amber : Palette.muted)
                }
                HStack(spacing: Spacing.section) {
                    Label(Format.bytes(Double(volume.rx)), systemImage: "arrow.down.circle.fill")
                        .foregroundStyle(Palette.Chart.received).help(tr("Download"))
                    Label(Format.bytes(Double(volume.tx)), systemImage: "arrow.up.circle.fill")
                        .foregroundStyle(Palette.Chart.sent).help(tr("Upload"))
                    Spacer()
                    Text(tr("Total") + " " + Format.bytes(Double(volume.rx) + Double(volume.tx)))
                }.font(.groupHeading).monospacedDigit()
                Text(tr("All interfaces except loopback. Bridges may count traffic more than once."))
                    .font(.detailText).foregroundStyle(Palette.muted)
            } else {
                Text(data.traffic == nil ? tr("Traffic and sensor history require Agent 1.2 or later.") :
                        tr("Waiting for consecutive network samples.")).foregroundStyle(Palette.muted)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(Spacing.panel).panel()
    }
}

struct SensorCharts: View {
    let data: MonitorHistory
    let period: MonitorPeriod
    @Binding var highlighted: Int64?
    @State private var choice = ""

    var body: some View {
        if let traces = data.sensors, let first = traces.first {
            let item = traces.first { $0.id == choice } ?? first
            VStack(alignment: .leading, spacing: Spacing.compact) {
                MonitorChart(symbol: item.field == .watts ? "bolt.fill" : "thermometer.medium",
                             fields: [item.field], samples: item.samples(data.points), step: data.step,
                             period: period, end: data.end, highlighted: $highlighted, iops: .constant(false)) {
                    if traces.count > 1 {
                        Picker(tr("Sensor"), selection: Binding(get: { item.id }, set: { choice = $0 })) {
                            ForEach(traces) { trace in Text(trace.title).tag(trace.id) }
                        }.labelsHidden().fittedPicker(maxWidth: 280).help(item.title)
                    } else {
                        Text(item.title).help(item.title)
                    }
                }
                if data.truncated == true {
                    Text(tr("Showing the first 48 sensor channels.")).font(.detailText).foregroundStyle(Palette.muted)
                }
            }
        }
    }
}

struct TrafficHistory: View {
    let connection: SSHSession
    @Environment(Workspace.self) private var model
    @State private var period = MonitorPeriod.day
    @State private var response = Feed<MonitorResponse>()
    @State private var highlighted: Int64?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.row) {
            PanelTabs(selection: $period, values: MonitorPeriod.allCases.filter { $0 != .live },
                      label: tr("Chart time range")) { $0.title }
            if let reply = response.value, reply.hours == period.rawValue, let data = reply.history {
                if let message = reply.message { Text(message).foregroundStyle(Palette.muted) }
                if reply.retention * 24 < period.rawValue {
                    Text(tr("Keep history") + " · " + tr("\(reply.retention) days")).foregroundStyle(Palette.muted)
                }
                TrafficPanel(data: data, period: period)
                MonitorChart(symbol: "network", fields: [.received, .sent],
                             samples: data.points, step: data.step, period: period, end: data.end,
                             highlighted: $highlighted, iops: .constant(false)) { Text(tr("Network")) }
            } else if let message = response.value?.message {
                Text(message)
                Button(tr("Agent settings")) {
                    model.settings.query = ""
                    model.settings.section = .monitoring
                    model.showSettings = true
                }.buttonStyle(ActionStyle())
            } else if response.error == nil { ProgressView() }
            if let error = response.error { Notice(text: error) }
        }.frame(maxWidth: .infinity, alignment: .leading)
        .task(id: "\(connection.id)-\(period.rawValue)-\(model.refreshID)") {
            let selected = period
            highlighted = nil
            response.reset()
            await response.poll(every: selected.refresh) {
                guard !model.access.locked, model.session === connection else { throw CancellationError() }
                return try await MonitorRequest(series: "host", period: selected).send(connection)
            }
        }
    }
}
