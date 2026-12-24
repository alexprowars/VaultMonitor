import SwiftUI

struct DashboardView: View {
    @Environment(Workspace.self) private var model
    let connection: SSHSession
    @Bindable var vm: DashboardViewModel
    @State private var details = false
    @State private var library = false
    @State private var added: UUID?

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
            let plan = vm.agentPlan(revision: model.refreshID)
            let machines = vm.layouts.current.contains(.machines) && model.sections.inventory?.hasVMRuntime == true
            overview
                .task(id: plan) {
                    if let plan { await vm.pollAgent(plan, on: connection, revision: model.refreshID) }
                }
                .task(id: machines ? model.refreshID : nil) {
                    if machines { await vm.pollMachines(on: connection, revision: model.refreshID) }
                }
                .task(id: needsServices ? model.refreshID : nil) {
                    if needsServices {
                        await model.sections.serviceSummary.load(on: connection, revision: model.refreshID)
                    }
                }
                .task(id: needsDocker ? model.refreshID : nil) {
                    if needsDocker {
                        await model.sections.docker.pollContainers(on: connection, revision: model.refreshID)
                    }
                }
        }
    }

    // One task per data source, independent of the number, order and filters of its widgets.
    private var needsServices: Bool {
        if model.inspectorVisible, case .service = model.inspection { return true }
        return vm.layouts.current.contains(.services)
    }

    private var needsDocker: Bool {
        guard !model.sections.checkingSoftware, model.sections.inventory?.missing(.docker) != true else { return false }
        if model.inspectorVisible, case .container = model.inspection { return true }
        return vm.layouts.current.contains(.docker)
    }

    private var overview: some View {
        let history = vm.history
        let latest = history.value?.last
        let editing = vm.layouts.editing
        let widgets = vm.layouts.preview.widgets.filter { widget in
            editing || widget.kind != .gpu || !widget.graphics(in: latest).isEmpty
        }
        return VStack(spacing: Spacing.row) {
            if editing {
                DashboardEditorBar(layouts: $vm.layouts, server: connection.server.name) { library = true }
            } else {
                heading(latest)
            }
            if let error = history.error { Notice(text: error) }
            GeometryReader { area in
                let gap: CGFloat = area.size.height < 550 ? Spacing.compact : Spacing.row
                let live = history.live
                ScrollViewReader { reader in
                    ScrollView {
                        if widgets.isEmpty {
                            EmptyMessage(icon: "square.grid.2x2", title: tr("No visible widgets"),
                                         detail: tr("Customize the dashboard to add widgets."))
                                .frame(minHeight: 180)
                        } else {
                            DashboardLayout(widgets: widgets, viewport: area.size.height, gap: gap,
                                            latest: latest, editing: editing) {
                                ForEach(widgets) { widget in
                                    let body = content(widget, latest: latest, live: live, area: area.size)
                                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    Group {
                                        if editing {
                                            EditableWidget(item: widget, layouts: $vm.layouts, graphics: latest?.graphics ?? []) {
                                                body
                                            }
                                        } else {
                                            body
                                        }
                                    }.id(widget.id)
                                }
                            }
                        }
                    }
                    .sheet(isPresented: $library, onDismiss: {
                        if let added { reader.scrollTo(added, anchor: .bottom) }
                        added = nil
                    }) {
                        WidgetLibrary(widgets: vm.layouts.preview.widgets) { kind in
                            let widget = DashboardWidget(kind)
                            vm.layouts.update { $0.widgets.append(widget) }
                            added = widget.id
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func content(_ item: DashboardWidget, latest: Reading?, live: [Reading], area: CGSize) -> some View {
        if item.kind.isTable || item.kind == .power {
            if vm.layouts.editing && !vm.layouts.current.contains(item.kind) {
                VStack(spacing: Spacing.row) {
                    Label(item.filter.title(item.kind.title), systemImage: item.kind.symbol).font(.groupHeading)
                    Text(tr("Data loads after saving the layout.")).foregroundStyle(Palette.muted)
                }.frame(maxWidth: .infinity, maxHeight: .infinity).panel()
            } else if item.kind == .services {
                ServicesView(connection: connection, uptime: latest?.uptime, vm: model.sections.serviceSummary, filter: item.filter)
            } else if item.kind == .machines {
                MachineSummary(filter: item.filter, feed: vm.machines)
            } else if item.kind == .power {
                PowerCard(sensorID: item.powerSensor, available: latest?.hasAgentHistory, feed: vm.agent)
            } else {
                ContainerSummary(filter: item.filter)
            }
        } else if let latest {
            if let metric = item.kind.chart {
                let title = item.kind.title + (item.period.map { " · " + $0.title } ?? "")
                ActivityChart(history: vm.history.value ?? [], recent: vm.recent, title: title, metric: metric,
                              period: item.period ?? vm.period)
            } else {
                switch item.kind {
                case .serverInfo:
                    ServerInfoCard(sample: latest)
                case .traffic:
                    TrafficCard(history: vm.history.value ?? [], period: item.period ?? vm.period)
                case .summary:
                    ResourceSummary(sample: latest, history: live)
                case .diskActivity:
                    DiskActivityCard(sample: latest, previous: vm.history.value?.dropLast().last)
                case .cpuHeatmap:
                    CoreHeatmap(cores: latest.coreUsage)
                case .processor:
                    ProcessorStrip(sample: latest, compact: area.width < 715)
                case .gpu:
                    let graphics = item.graphics(in: latest)
                    if graphics.isEmpty {
                        PanelMessage(message: tr("No GPU metrics")).panel()
                    } else {
                        VStack(spacing: Spacing.compact) {
                            ForEach(graphics) { gpu in GPUCard(gpu: gpu, samples: live, compact: area.width < 715) }
                        }
                    }
                case .cores:
                    VStack(alignment: .leading, spacing: Spacing.row) {
                        Label(item.kind.title, systemImage: item.kind.symbol).font(.groupHeading)
                        CoreRows(cores: latest.coreUsage)
                    }.padding(Spacing.panel).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).panel()
                default:
                    MetricCard(widget: item, latest: latest, history: live, narrow: area.width < 880, short: area.height < 625)
                }
            }
        } else {
            PanelMessage(message: vm.history.error == nil ? tr("Loading metrics…") : tr("Unavailable")).panel()
        }
    }

    private func heading(_ latest: Reading?) -> some View {
        let server = connection.server
        let os = latest?.os.replacingOccurrences(of: " GNU/Linux", with: "").components(separatedBy: " (").first
        return HStack(spacing: Spacing.control) {
            ServerBadge(connected: true, size: 44)
            VStack(alignment: .leading, spacing: Spacing.tight) {
                Text(server.name).font(.serverTitle).tracking(-0.65)
                Text([os, server.host].compactMap { $0 }.joined(separator: " · ")).font(.fieldText).foregroundStyle(Palette.muted)
            }.lineLimit(1).textSelection(.enabled).frame(minWidth: 75, alignment: .leading)
                .help(server.name + " · " + server.host)
            Spacer(minLength: 0)
            if vm.layouts.current.widgets.contains(where: { $0.kind.usesPeriod && $0.period == nil }) {
                Menu {
                    Picker(tr("Chart time range"), selection: $vm.period) {
                        ForEach(ActivityRange.allCases, id: \.self) { range in Text(range.title).tag(range) }
                    }
                } label: {
                    HStack(spacing: Spacing.small) {
                        Text(vm.period.title)
                        Image(systemName: "chevron.down").font(.system(size: 10, weight: .medium))
                    }.font(.controlLabel).padding(.horizontal, Spacing.control).frame(height: LayoutMetrics.buttonHeight).barControl()
                }.barMenu().fixedSize().help(tr("Chart time range"))
            }
            Button { vm.monitoring = true } label: {
                ViewThatFits(in: .horizontal) {
                    Label(tr("Monitoring"), systemImage: "chart.xyaxis.line").fixedSize()
                    Image(systemName: "chart.xyaxis.line")
                }
            }.buttonStyle(ActionStyle()).help(tr("Monitoring")).accessibilityLabel(tr("Monitoring"))
            Menu {
                Button { vm.layouts.begin(.server) } label: {
                    if vm.layouts.usesShared { Text(tr("This server only")) }
                    else { Label(tr("This server only"), systemImage: "checkmark") }
                }
                Button { vm.layouts.begin(.shared) } label: {
                    if vm.layouts.usesShared { Label(tr("Shared layout"), systemImage: "checkmark") }
                    else { Text(tr("Shared layout")) }
                }
            } label: {
                ViewThatFits(in: .horizontal) {
                    Label(tr("Customize"), systemImage: "slider.horizontal.3").fixedSize()
                    Image(systemName: "slider.horizontal.3")
                }.font(.controlLabel).padding(.horizontal, Spacing.control).frame(height: LayoutMetrics.buttonHeight).barControl()
            }.barMenu().help(tr("Customize")).accessibilityLabel(tr("Customize"))
            if let latest {
                Button { details = true } label: {
                    ViewThatFits(in: .horizontal) {
                        Label(tr("Uptime · \(Format.uptime(latest.uptime))"), systemImage: "info.circle").fixedSize()
                        Label(Format.elapsed(latest.uptime), systemImage: "info.circle").fixedSize()
                        Image(systemName: "info.circle")
                    }.font(.fieldText).monospacedDigit().foregroundStyle(Palette.symbol)
                }
                .buttonStyle(.plain).help(tr("System information")).accessibilityLabel(tr("System information"))
                .popover(isPresented: $details) {
                    VStack(alignment: .leading, spacing: 13) {
                        Text(tr("System")).font(.groupHeading)
                        detail(tr("Hostname"), latest.host)
                        detail(tr("OS"), latest.os)
                        detail(tr("Kernel"), latest.kernel)
                        detail(tr("Uptime"), Format.uptime(latest.uptime))
                        detail("CPU", Format.cores(latest.cores))
                        detail("GPU", latest.graphics.isEmpty ? tr("No GPU metrics") : latest.graphics.map(\.name).joined(separator: ", "))
                        detail(tr("Load average"), Format.loadAverage(latest.load))
                        detail(tr("Swap"), Format.capacity(latest.swapUsed, latest.swapTotal))
                        detail(tr("Updated"), latest.date.formatted(.dateTime.hour().minute().second().locale(Localization.shared.selection.locale)))
                    }.padding(18).frame(width: 350).modifier(AppTheme())
                }
            }
        }.padding(.horizontal, Spacing.tight)
    }

    private func detail(_ name: String, _ value: String) -> some View {
        LabeledContent(name) { Text(value).textSelection(.enabled) }
    }
}
