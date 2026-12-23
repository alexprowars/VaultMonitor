import SwiftUI

private extension SiteDetailsModel.Tab {
    var label: (String, String) {
        switch self {
        case .overview: (tr("Overview"), "chart.xyaxis.line")
        case .settings: (tr("Settings"), "slider.horizontal.3")
        case .php: ("PHP", "gearshape.2")
        case .ssl: ("SSL", "lock.shield")
        case .databases: (tr("Databases"), "cylinder")
        case .files: (tr("Files"), "folder")
        case .logs: (tr("Logs"), "doc.text")
        case .backups: (tr("Backups"), "externaldrive")
        case .deploy: (tr("Deployment"), "arrow.up.circle")
        }
    }
}

struct SiteDetails: View {
    let connection: SSHSession
    @Bindable var vm: SiteDetailsModel
    @Environment(Workspace.self) private var model
    private var web: WebServersViewModel { model.sections.web }

    var body: some View {
        let events = vm.tab == .logs
        let releases = vm.tab == .deploy
        VStack(alignment: .leading, spacing: Spacing.row) {
            HStack(spacing: Spacing.control) {
                IconButton("chevron.left", web.sites.back.title) { web.closeProject() }.barControl()
                VStack(alignment: .leading, spacing: Spacing.tight) {
                    Text(vm.report.value?.domains.first ?? vm.site.id).font(.dialogTitle)
                    Text(vm.site.path).font(.codeDetail).foregroundStyle(Palette.muted).textSelection(.enabled)
                }.lineLimit(1).truncationMode(.middle)
                Spacer()
                if vm.report.loading { ProgressView().controlSize(.small) }
                if let data = vm.report.value, let info = data.summary, vm.report.error == nil {
                    SiteStatus(row: SiteRow(site: vm.site, snapshot: SiteSnapshot(summary: info, statistics: data.statistics)))
                    if let url = info.url {
                        Link(destination: url) { Image(systemName: "arrow.up.right.square") }
                            .help(url.absoluteString).accessibilityLabel(url.absoluteString)
                    }
                }
                SiteProbeToggle(vm: web.sites)
                IconButton("trash", tr("Delete site…"), subject: vm.site.id) { web.deletingSite = vm.site }
                    .disabled(vm.site.issue != nil || model.changing || web.nginx.busy)
            }
            HStack(alignment: .top, spacing: Spacing.row) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(SiteDetailsModel.Tab.allCases, id: \.self) { tab in
                            let (name, symbol) = tab.label
                            Button {
                                vm.tab = tab
                            } label: {
                                HStack(spacing: 7) {
                                    Image(systemName: symbol).frame(width: 19)
                                    Text(name).lineLimit(1)
                                }.font(.controlLabel).padding(.horizontal, Spacing.compact)
                                    .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                                    .foregroundStyle(vm.tab == tab ? Palette.accent : Palette.text)
                                    .background(vm.tab == tab ? Palette.accent.opacity(0.13) : Color.clear,
                                                in: RoundedRectangle(cornerRadius: 7))
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityAddTraits(vm.tab == tab ? .isSelected : [])
                        }
                    }.padding(Spacing.small)
                }.frame(width: 145).panel()
                ScrollView {
                    VStack(alignment: .leading, spacing: Spacing.control) {
                        if let issue = vm.site.issue { Notice(text: issue) }
                        if let error = vm.report.error { Notice(text: error) }
                        else if let data = vm.report.value {
                            switch vm.tab {
                            case .overview:
                                overview(data)
                                statistics(data)
                            case .php:
                                php(data)
                                phpActions(data)
                            case .logs:
                                if data.statistics.explanation != nil { statistics(data) }
                                SiteLogView(stats: data.statistics)
                            default:
                                SiteActions(connection: connection, vm: vm, data: data)
                            }
                        } else { ProgressView().frame(maxWidth: .infinity, minHeight: 190) }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(1)
                }.id(vm.tab)
            }
            Text(tr("Updated every 30 seconds")).font(.detailText).foregroundStyle(Palette.muted)
        }
        .task(id: "\(model.refreshID)-\(web.sites.checks)-\(events)-\(releases)") {
            await vm.load(on: connection, checks: web.sites.checks, events: events, releases: releases)
        }
    }

    private func overview(_ data: SiteReport) -> some View {
        let info = data.summary
        return VStack(alignment: .leading, spacing: Spacing.control) {
            if !data.domains.isEmpty {
                Label(data.domains.joined(separator: " · "), systemImage: "globe")
                    .font(.itemLabel).textSelection(.enabled)
            }
            if let root = data.root {
                Label(root, systemImage: "folder").font(.codeText).textSelection(.enabled)
            }
            if let container = info?.container {
                Button("Docker · " + container) {
                    model.sections.docker.section = .containers
                    model.sections.docker.query = container
                    model.page = .docker
                }.buttonStyle(ActionStyle())
            }
            HStack {
                metric(tr("Runtime"), info?.runtimeName ?? "—")
                if let status = info?.certificateStatus {
                    VStack(alignment: .leading, spacing: Spacing.tight) {
                        Text("SSL").font(.controlLabel).foregroundStyle(Palette.muted)
                        StateLabel(status).font(.dialogTitle).monospacedDigit()
                    }.frame(maxWidth: .infinity, alignment: .leading)
                } else { metric("SSL", "—") }
                metric(tr("Response"), info?.response ?? "—")
                metric(tr("Req/min"), data.statistics.rate)
            }
            if let pool = info?.pool, pool.live == false {
                Notice(text: pool.title + " · " + tr("Stopped"))
            }
            if let values = data.statistics.minutes, !values.isEmpty {
                Divider()
                HStack {
                    Text(tr("Requests per minute · last 15 minutes"))
                    Spacer()
                    Text(tr("Peak") + " · " + String(values.max() ?? 0)).monospacedDigit()
                }.font(.detailText).foregroundStyle(Palette.muted)
                Sparkline(values: values.map(Double.init), color: Palette.Chart.requests).frame(height: 52)
                    .accessibilityElement(children: .ignore).accessibilityLabel(values.map(String.init).joined(separator: ", "))
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(Spacing.row).panel()
    }

    private func phpActions(_ data: SiteReport) -> some View {
        HStack {
            Button(tr("Pools")) { showPHP(data.summary?.pool, section: 0) }
            Button(tr("FPM extensions")) { showPHP(data.summary?.pool, section: 1) }
            Button("OPcache") { showPHP(data.summary?.pool, section: 2) }
        }.buttonStyle(ActionStyle())
    }

    private func showPHP(_ pool: PHPDestination?, section: Int) {
        if let pool {
            web.php.selected = pool.version
            if section == 2 { web.php.opcache.select(pool) }
        }
        web.php.poolQuery = pool?.name ?? ""
        web.php.query = ""
        web.php.section = section
        web.section = .php
    }

    private func php(_ data: SiteReport) -> some View {
        VStack(alignment: .leading, spacing: Spacing.control) {
            HStack {
                Text("PHP-FPM").font(.groupHeading)
                if let current = data.summary?.pool {
                    Text(current.title).fontWeight(.medium).foregroundStyle(Palette.accent)
                }
                Spacer()
                if let endpoint = data.endpoint { Text(endpoint).font(.codeText).lineLimit(1).truncationMode(.middle) }
            }
            if let endpoint = data.endpoint {
                HStack {
                    Picker(tr("PHP version and pool"), selection: $vm.selected) {
                        Text(tr("Select a pool")).tag("")
                        ForEach(data.targets) { pool in
                            Text(pool.title + (pool.live == false ? " · " + tr("Stopped") : ""))
                                .tag(pool.id).disabled(pool.live == false || pool.endpoint == endpoint)
                        }
                    }.labelsHidden()
                    Button(tr("Switch PHP")) { model.propose { try vm.change(data, changePHP: true) } }
                        .buttonStyle(ActionStyle()).disabled(vm.site.issue != nil || model.changing || !data.targets.contains {
                            $0.id == vm.selected && $0.endpoint != endpoint && $0.live != false
                        })
                }
            } else {
                Text(tr("Automatic switching needs one domain and one direct fastcgi_pass. Use the editor for static or complex sites."))
                    .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
        }.padding(Spacing.row).panel()
    }

    private func statistics(_ data: SiteReport) -> some View {
        let stats = data.statistics
        return VStack(alignment: .leading, spacing: Spacing.row) {
            HStack {
                Text(tr("HTTP statistics")).font(.groupHeading)
                Spacer()
                if let path = stats.path { Text(path).font(.codeText).foregroundStyle(Palette.muted).lineLimit(1).truncationMode(.middle) }
            }
            if let explanation = stats.explanation {
                Text(explanation).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                if data.canLog, vm.site.issue == nil {
                    Button(tr("Enable site statistics")) { model.propose { try vm.change(data, changePHP: false) } }
                        .buttonStyle(ActionStyle()).disabled(model.changing)
                }
            } else if let counts = stats.counts, counts.count == 5 {
                HStack {
                    metric(tr("Requests"), String(stats.count))
                    metric(tr("Traffic"), Format.bytes(Double(stats.bytes ?? 0)))
                    metric("4xx", String(counts[3]))
                    metric("5xx", String(counts[4]))
                }
                let colors = [Palette.muted, Palette.green, Palette.blue, Palette.amber, Palette.red]
                GeometryReader { frame in
                    HStack(spacing: 0) {
                        ForEach(0..<5, id: \.self) { i in
                            colors[i].frame(width: frame.size.width * CGFloat(counts[i]) / CGFloat(max(stats.count, 1)))
                        }
                    }
                }.frame(height: 7).background(Palette.field).clipShape(Capsule())
                HStack {
                    ForEach(0..<5, id: \.self) { i in
                        StatusDot(color: colors[i])
                        Text("\(i+1)xx · \(counts[i])").monospacedDigit()
                        Spacer(minLength: 0)
                    }
                }.font(.detailText)
                Text(tr("Response body bytes · Up to 10,000 recent entries or 8 MB from the current log.") +
                     (stats.hasExclusions == true ? " " + tr("Requests excluded by access_log off are not counted.") : "") +
                     ((stats.skipped ?? 0) > 0 ? " " + tr("Unrecognized lines were skipped.") : ""))
                    .font(.detailText).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
        }.padding(Spacing.row).panel()
    }

    private func metric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: Spacing.tight) {
            Text(label).font(.controlLabel).foregroundStyle(Palette.muted)
            Text(value).font(.dialogTitle).monospacedDigit()
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
