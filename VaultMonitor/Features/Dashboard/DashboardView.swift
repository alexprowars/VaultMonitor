import SwiftUI

struct DashboardView: View {
    @Environment(Workspace.self) private var model
    let connection: SSHSession
    @Bindable var vm: DashboardViewModel
    @State private var details = false

    var body: some View {
        if vm.monitoring {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.row) {
                    HStack(spacing: Spacing.control) {
                        Button { vm.monitoring = false } label: {
                            Label(tr("Overview"), systemImage: "chevron.left")
                        }.buttonStyle(ActionStyle())
                        Text(connection.server.name).font(.dialogTitle).lineLimit(1)
                        Spacer()
                        if let latest = vm.history.latest {
                            Text(latest.os + " · " + Format.elapsed(latest.uptime))
                                .font(.panelText).foregroundStyle(Palette.muted).lineLimit(1)
                        }
                    }
                    if let error = vm.history.error { Notice(text: error) }
                    MonitoringView(connection: connection, series: "host", live: (vm.history.value ?? []).map(MonitorSample.init))
                }
            }
        } else {
            overview
                .task(id: vm.history.latest?.hasAgentHistory) { await vm.fillRecent(on: connection) }
        }
    }

    private var overview: some View {
        let history = vm.history
        return GeometryReader { frame in
            let narrow = frame.size.width < 880
            let height = frame.size.height
            let short = height < 625
            let gap: CGFloat = min(14, max(8, (height - 390) / 24))
            let cardHeight = min(146, max(110, height * 0.19))
            let chartHeight = min(215, max(118, height * 0.27 - 27))
            let tables = height - (short ? 49 : 61) - cardHeight - chartHeight - 56 - (4 * gap)
            let rowHeight = min(42, max(23, floor((tables - 80) / 4)))
            let samples = history.value ?? []
            ScrollView {
                VStack(spacing: gap) {
                    if let error = history.error { Notice(text: error) }
                    if let latest = samples.last {
                        heading(latest, compact: short)
                        let small = frame.size.width < 715
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Spacing.control), count: small ? 2 : 4), spacing: Spacing.control) {
                            ForEach(Metric.allCases, id: \.self) { metric in
                                MetricCard(metric: metric, latest: latest, history: samples, narrow: narrow, short: short)
                                    .frame(height: cardHeight)
                            }
                        }
                        ProcessorStrip(sample: latest)
                        ForEach(latest.graphics) { gpu in GPUCard(gpu: gpu, samples: samples) }
                        let layout = small ? AnyLayout(VStackLayout(spacing: gap)) : AnyLayout(HStackLayout(spacing: gap))
                        layout {
                            ActivityChart(history: samples, recent: vm.recent, minutes: $vm.minutes, network: false).frame(height: chartHeight)
                            ActivityChart(history: samples, recent: vm.recent, minutes: $vm.minutes, network: true).frame(height: chartHeight)
                        }
                        layout {
                            ServicesView(connection: connection, uptime: latest.uptime, vm: model.sections.serviceSummary).frame(height: 80 + 4 * rowHeight)
                            ContainerSummary(connection: connection).frame(height: 80 + 4 * rowHeight)
                        }.environment(\.summaryRowHeight, rowHeight)
                    } else if history.error == nil {
                        ProgressView(tr("Loading metrics…")).frame(maxWidth: .infinity, minHeight: 240)
                    }
                }
            }
        }
    }

    private func heading(_ latest: Reading, compact: Bool) -> some View {
        let server = connection.server
        let os = latest.os.replacingOccurrences(of: " GNU/Linux", with: "").components(separatedBy: " (").first ?? latest.os
        return HStack(spacing: Spacing.row) {
            ServerBadge(connected: true, size: compact ? 44 : 57)
            VStack(alignment: .leading, spacing: 5) {
                Text(server.name).font(.system(size: compact ? 21 : 26, weight: .bold)).tracking(-0.65)
                Text("\(os) · \(server.host)").font(.system(size: 14)).foregroundStyle(Palette.muted)
            }.lineLimit(1).textSelection(.enabled)
            Spacer()
            Button { vm.monitoring = true } label: {
                ViewThatFits(in: .horizontal) {
                    Label(tr("Monitoring"), systemImage: "chart.xyaxis.line").fixedSize()
                    Image(systemName: "chart.xyaxis.line")
                }
            }.buttonStyle(ActionStyle()).help(tr("Monitoring")).accessibilityLabel(tr("Monitoring"))
            Button { details = true } label: {
                HStack(spacing: 7) {
                    Text(tr("Uptime · \(Format.uptime(latest.uptime))"))
                        .font(.system(size: 13)).monospacedDigit()
                    Image(systemName: "info.circle")
                }.foregroundStyle(Palette.symbol)
            }
            .buttonStyle(.plain).help(tr("System information"))
            .popover(isPresented: $details) {
                VStack(alignment: .leading, spacing: 13) {
                    Text(tr("System")).font(.headline)
                    detail(tr("Hostname"), latest.host)
                    detail(tr("OS"), latest.os)
                    detail(tr("Kernel"), latest.kernel)
                    detail("CPU", Format.cores(latest.cores))
                    detail("GPU", latest.graphics.isEmpty ? tr("No GPU metrics") : latest.graphics.map(\.name).joined(separator: ", "))
                    detail(tr("Load average"), Format.loadAverage(latest.load))
                    detail(tr("Swap"), Format.capacity(latest.swapUsed, latest.swapTotal))
                    detail(tr("Updated"), latest.date.formatted(.dateTime.hour().minute().second().locale(Localization.shared.selection.locale)))
                }.padding(18).frame(width: 350).modifier(AppTheme())
            }
        }.padding(.horizontal, Spacing.tight).padding(.bottom, 3)
    }

    private func detail(_ name: String, _ value: String) -> some View {
        LabeledContent(name) { Text(value).textSelection(.enabled) }
    }
}
