import SwiftUI

struct MonitoringView: View {
    let connection: SSHSession
    let series: String
    let live: [MonitorSample]
    @Environment(Workspace.self) private var model
    @State private var period = MonitorPeriod.hour
    @State private var response = Feed<MonitorResponse>()
    @State private var refresh = UUID()
    @State private var highlighted: Int64?
    @State private var iops = false
    @State private var wide = true
    @AppStorage(Preferences.refreshKey) private var refreshSeconds = Preferences.defaultInterval
    private var current: MonitorResponse? {
        guard let value = response.value, value.series == series, value.hours == period.rawValue else { return nil }
        return value
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.control) {
            HStack(spacing: Spacing.control) {
                if series != "host" {
                    Text(tr("Monitoring")).font(.groupHeading)
                    Spacer(minLength: 0)
                }
                PanelTabs(selection: Binding(get: {
                    if period != .live, current?.history == nil && (current != nil || response.error != nil) { return MonitorPeriod.live }
                    return period
                }, set: { period = $0 }), values: MonitorPeriod.allCases, label: tr("Chart time range")) { $0.title }
                if series == "host" { Spacer(minLength: 0) }
                if period != .live {
                    if response.loading {
                        ProgressView().controlSize(.small).frame(width: LayoutMetrics.iconButtonSize, height: LayoutMetrics.iconButtonSize)
                    } else {
                        IconButton("arrow.clockwise", tr("Refresh")) { refresh = UUID() }
                    }
                }
            }.frame(height: LayoutMetrics.buttonHeight)
            if period != .live, let message = response.error ?? current?.message {
                HStack(spacing: Spacing.control) {
                    Image(systemName: "info.circle").foregroundStyle(Palette.accent)
                    Text(message).font(.panelText).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button(tr("Agent settings")) {
                        model.settings.query = ""
                        model.settings.section = .monitoring
                        model.showSettings = true
                    }.buttonStyle(ActionStyle()).fixedSize()
                }.padding(Spacing.control).panel()
            }
            if period != .live, let data = current?.history {
                if series == "host" { TrafficPanel(data: data, period: period) }
                charts(data.points, step: data.step, end: data.end, range: period)
                if series == "host" {
                    SensorCharts(data: data, period: period, highlighted: $highlighted)
                }
            } else if period == .live || current != nil || response.error != nil {
                let cadence = series == "host" ? Preferences.interval(refreshSeconds) : 4
                charts(live, step: Int64(cadence + 2) * 1000, end: live.last?.date ?? .now, range: .live)
            } else {
                ProgressView(tr("Loading metrics…")).frame(maxWidth: .infinity, minHeight: 180)
            }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width >= 630 } action: { wide = $0 }
        .task(id: "\(connection.id)-\(series)-\(period.rawValue)-\(refresh)-\(model.refreshID)") {
            highlighted = nil
            response.reset()
            let chosen = period
            guard chosen != .live, !model.access.locked else { return }
            let request = MonitorRequest(series: series, period: chosen)
            await response.poll(every: chosen.refresh) {
                guard !model.access.locked, model.session === connection else { throw CancellationError() }
                return try await request.send(connection)
            }
        }
    }

    @ViewBuilder private func charts(_ points: [MonitorSample], step: Int64, end: Date, range: MonitorPeriod) -> some View {
        let start = end.addingTimeInterval(-range.duration)
        let samples = points.filter { $0.date >= start && $0.date <= end }
        let selected = highlighted.flatMap { key in samples.first { $0.time == key } } ?? samples.last
        HStack {
            if range == .live {
                Text(tr("Live · SSH · up to 5 min"))
            } else {
                Text(tr("Interval average") + " " + Format.elapsed(Double(step) / 1000))
                if let days = current?.retention, days * 24 < range.rawValue {
                    Text("· " + tr("Keep history") + " " + tr("\(days) days"))
                }
            }
            Spacer(minLength: 0)
            if let selected {
                Text(selected.date.formatted(.dateTime.day().month(.abbreviated).hour().minute().second()
                    .locale(Localization.shared.selection.locale))).monospacedDigit()
            }
        }.font(.detailText).foregroundStyle(Palette.muted).lineLimit(1)
        if samples.isEmpty {
            EmptyMessage(icon: "chart.xyaxis.line", title: tr("No samples in this interval"),
                         detail: range == .live ? tr("Live monitoring needs a running machine.") :
                            tr("Try a longer interval or check the agent on this server."))
                .frame(minHeight: 185).panel()
        } else {
            let columns = Array(repeating: GridItem(.flexible(), spacing: Spacing.control), count: wide ? 2 : 1)
            LazyVGrid(columns: columns, spacing: Spacing.control) {
                card("CPU", "cpu", [.cpu], samples, step, range, end)
                card(series == "host" ? "RAM" : tr("Memory (RSS)"), "memorychip", [.ram], samples, step, range, end)
                card(tr("Disk"), "internaldrive", iops ? [.readOps, .writeOps] : [.read, .write], samples, step, range, end)
                card(tr("Network"), "network", [.received, .sent], samples, step, range, end)
            }
            if series != "host" {
                Text(tr("CPU is relative to allocated vCPUs. RSS is the memory resident on the host."))
                    .font(.detailText).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func card(_ title: String, _ symbol: String, _ fields: [MonitorField], _ samples: [MonitorSample],
                      _ step: Int64, _ range: MonitorPeriod, _ end: Date) -> some View {
        MonitorChart(symbol: symbol, fields: fields, samples: samples, step: step, period: range,
                     end: end, highlighted: $highlighted, iops: $iops) { Text(title) }
    }
}
