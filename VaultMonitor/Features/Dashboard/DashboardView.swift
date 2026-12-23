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
                    MonitoringView(connection: connection, series: "host", live: vm.history.live.map(MonitorSample.init))
                }
            }
        } else {
            overview
                .task(id: vm.backfillStart) { await vm.fillRecent(on: connection) }
        }
    }

    private var overview: some View {
        let history = vm.history
        return GeometryReader { frame in
            let narrow = frame.size.width < 880
            let samples = history.value ?? []
            let live = history.live
            let graphics = samples.last?.graphics ?? []
            let height = frame.size.height - CGFloat(graphics.count) * (GPUCard.height + Spacing.panel)
            let short = height < 625
            let gap: CGFloat = min(14, max(8, (height - 390) / 24))
            let cardHeight = min(146, max(110, height * 0.19))
            let chartHeight = min(215, max(118, height * 0.27 - 27))
            ScrollView {
                VStack(spacing: gap) {
                    if let error = history.error { Notice(text: error) }
                    if let latest = samples.last {
                        let small = frame.size.width < 715
                        let layout = small ? AnyLayout(VStackLayout(spacing: gap)) : AnyLayout(HStackLayout(spacing: gap))
                        DashboardLayout(viewport: frame.size.height, gap: gap, stacked: small) {
                            VStack(spacing: gap) {
                                heading(latest, compact: short)
                                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Spacing.row), count: small ? 2 : 4), spacing: Spacing.row) {
                                    ForEach(Metric.allCases, id: \.self) { metric in
                                        MetricCard(metric: metric, latest: latest, history: live, narrow: narrow, short: short)
                                            .frame(height: cardHeight)
                                    }
                                }
                                ProcessorStrip(sample: latest)
                                ForEach(graphics) { gpu in GPUCard(gpu: gpu, samples: live) }
                                layout {
                                    ActivityChart(history: samples, recent: vm.recent, period: $vm.period, network: false)
                                        .frame(minHeight: 118, idealHeight: chartHeight, maxHeight: chartHeight)
                                    ActivityChart(history: samples, recent: vm.recent, period: $vm.period, network: true)
                                        .frame(minHeight: 118, idealHeight: chartHeight, maxHeight: chartHeight)
                                }.layoutPriority(-1)
                            }
                            layout {
                                ServicesView(connection: connection, uptime: latest.uptime, vm: model.sections.serviceSummary)
                                ContainerSummary(connection: connection)
                            }
                        }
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
                Text(server.name).font(.serverTitle).tracking(-0.65)
                Text("\(os) · \(server.host)").font(.fieldText).foregroundStyle(Palette.muted)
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
                        .font(.fieldText).monospacedDigit()
                    Image(systemName: "info.circle")
                }.foregroundStyle(Palette.symbol)
            }
            .buttonStyle(.plain).help(tr("System information"))
            .popover(isPresented: $details) {
                VStack(alignment: .leading, spacing: 13) {
                    Text(tr("System")).font(.groupHeading)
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

/// Measure the actual heading, cards, processor strips and charts together.
/// The summaries share the remaining viewport. On short screens the existing
/// dashboard scroll view keeps both summaries reachable at their minimum size.
struct DashboardLayout: Layout {
    let viewport: CGFloat
    let gap: CGFloat
    let stacked: Bool

    private func heights(width: CGFloat, subviews: Subviews) -> (metrics: CGFloat, tables: CGFloat) {
        // Fit four whole rows in each summary before expanding the charts.
        // Below the charts' minimum height the outer scroll view takes over.
        let minimum = LayoutMetrics.summaryHeadingHeight + LayoutMetrics.tableHeaderHeight
            + 2 * Spacing.compact + 4 * LayoutMetrics.rowHeight
        let tables = stacked ? 2 * minimum + gap : minimum
        let proposed = max(0, viewport - gap - tables)
        let metrics = subviews[0].sizeThatFits(.init(width: width, height: proposed)).height
        return (metrics, max(tables, viewport - metrics - gap))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions().width
        let sizes = heights(width: width, subviews: subviews)
        return CGSize(width: width, height: sizes.metrics + gap + sizes.tables)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = heights(width: bounds.width, subviews: subviews)
        subviews[0].place(at: bounds.origin, anchor: .topLeading, proposal: .init(width: bounds.width, height: sizes.metrics))
        subviews[1].place(at: .init(x: bounds.minX, y: bounds.minY + sizes.metrics + gap), anchor: .topLeading,
                          proposal: .init(width: bounds.width, height: sizes.tables))
    }
}
