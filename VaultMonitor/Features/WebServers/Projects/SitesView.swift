import SwiftUI

struct SitesView: View {
    let connection: SSHSession
    let web: WebServersViewModel
    @Bindable var vm: SitesViewModel
    let statistics: Bool
    @Environment(Workspace.self) private var model
    @State private var wizard = false

    var body: some View {
        let rows = vm.visible(statistics: statistics)
        VStack(spacing: Spacing.control) {
            HStack(spacing: Spacing.control) {
                SearchBox(query: $vm.query, hint: tr("Domain, path or pool")).frame(maxWidth: 290)
                Spacer(minLength: 0)
                if vm.dashboard.loading { ProgressView().controlSize(.small) }
                SiteProbeToggle(vm: vm)
                Button(tr("New site")) { wizard = true }
                    .buttonStyle(ActionStyle(primary: true)).disabled(model.changing || vm.dashboard.value == nil)
            }
            if let dashboard = vm.dashboard.value {
                filters(dashboard.rows)
            }
            VStack(spacing: 0) {
                if let error = vm.dashboard.error {
                    PanelMessage(message: error, failed: true)
                } else if rows.isEmpty {
                    if vm.dashboard.value == nil {
                        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if vm.dashboard.value?.rows.isEmpty == true {
                        EmptyMessage(icon: "globe", title: tr("No sites found"),
                                     detail: tr("Create a site or add a configuration under /etc/nginx/sites-available."))
                    } else {
                        PanelMessage(message: tr("No matches"))
                    }
                } else {
                    header
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(rows) { row in
                                SiteListItem(row: row, statistics: statistics) { web.open(row.site) }
                                Divider()
                            }
                        }
                    }.id(vm.filter)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                .panel().clipShape(RoundedRectangle(cornerRadius: LayoutMetrics.panelRadius))
            HStack {
                Text(statistics ? tr("Up to 2,000 entries or 512 KB per current log. ≥ indicates a partial minute.")
                     : tr("Enabled means a link exists. HTTP checks use the first domain on the server."))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                if let date = vm.dashboard.updated {
                    Label { Text(date, format: .dateTime.hour().minute().second()).monospacedDigit() }
                          icon: { Image(systemName: "arrow.triangle.2.circlepath") }
                        .help(tr("Updated every 30 seconds"))
                }
            }.font(.caption).foregroundStyle(Palette.muted)
        }
        .task(id: "\(model.refreshID)-\(vm.checks)") { await vm.load(on: connection, revision: model.refreshID) }
        .sheet(isPresented: $wizard) {
            SiteWizard(connection: connection, folders: vm.dashboard.value?.inventory.folders ?? [])
        }
    }

    private func filters(_ rows: [SiteRow]) -> some View {
        HStack(spacing: Spacing.compact) {
            filter(.all, tr("All"), rows.count, Palette.accent)
            filter(.enabled, tr("Enabled sites"), rows.filter { $0.site.enabled }.count, Palette.accent)
            filter(.attention, tr("Needs attention"), rows.filter(\.attention).count, Palette.amber)
            filter(.disabled, tr("Disabled sites"), rows.filter { !$0.site.enabled && $0.site.issue == nil }.count, Palette.muted)
            Spacer(minLength: 0)
        }
    }

    private func filter(_ filter: SitesViewModel.Filter, _ title: String, _ count: Int, _ color: Color) -> some View {
        let active = vm.filter == filter
        return Button {
            vm.filter = filter
        } label: {
            HStack(spacing: Spacing.small) {
                Text(title)
                Text(String(count)).fontWeight(.semibold).foregroundStyle(count > 0 ? color : Palette.muted)
            }.font(.controlLabel).monospacedDigit().lineLimit(1)
                .padding(.horizontal, Spacing.compact).frame(height: 27)
                .background(active ? Palette.accent.opacity(0.13) : Color.clear, in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
    }

    private var header: some View {
        HStack(spacing: Spacing.compact) {
            Text(tr("Domain")).frame(maxWidth: .infinity, alignment: .leading)
            if statistics {
                Text(tr("Requests")).frame(width: 82, alignment: .trailing)
                Text(tr("Traffic")).frame(width: 96, alignment: .trailing)
                Text("4xx").frame(width: 52, alignment: .trailing)
                Text("5xx").frame(width: 52, alignment: .trailing)
            } else {
                Text(tr("Status")).frame(width: 107, alignment: .leading)
                Text(tr("Runtime")).frame(width: 82, alignment: .leading)
                Text("SSL").frame(width: 80, alignment: .leading)
                Text(tr("Response")).frame(width: 68, alignment: .trailing)
            }
            Text(tr("Req/min")).frame(width: 72, alignment: .trailing)
            Color.clear.frame(width: 12, height: 1)
        }.padding(.horizontal, Spacing.row).frame(height: 32).background(Palette.chrome)
            .foregroundStyle(Palette.muted).font(.detailLabel).lineLimit(1)
    }
}

struct SiteProbeToggle: View {
    @Bindable var vm: SitesViewModel
    var body: some View {
        Toggle(tr("HTTP checks"), isOn: $vm.checks).toggleStyle(.checkbox).fixedSize()
            .help(tr("Send HEAD / every 30 seconds to local Nginx on port 80 or 443 with the first domain. Checks can appear in access logs."))
    }
}

struct SiteStatus: View {
    let row: SiteRow
    var color: Color {
        if row.failed { return Palette.red }
        if row.site.issue != nil || row.info == nil || (row.info?.status ?? 0) >= 400 { return Palette.amber }
        if let status = row.info?.status { return status < 300 ? Palette.green : Palette.blue }
        return Palette.muted
    }
    var body: some View {
        StateLabel(text: row.status, color: color).lineLimit(1).help(row.site.issue ?? row.status)
    }
}

private struct SiteListItem: View {
    let row: SiteRow
    let statistics: Bool
    let open: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: open) {
            HStack(spacing: Spacing.compact) {
                VStack(alignment: .leading, spacing: Spacing.tight) {
                    Text(row.name).font(.rowTitle).help(row.name)
                    Text(row.subtitle).font(.caption).foregroundStyle(Palette.muted).help(row.site.path)
                }.frame(maxWidth: .infinity, alignment: .leading).truncationMode(.middle)
                if statistics {
                    Text(row.stats?.counts == nil ? "—" : String(row.stats?.count ?? 0))
                        .frame(width: 82, alignment: .trailing)
                    Text(row.stats?.bytes.map { Format.bytes(Double($0)) } ?? "—")
                        .frame(width: 96, alignment: .trailing)
                    errors(3, color: Palette.amber)
                    errors(4, color: Palette.red)
                } else {
                    SiteStatus(row: row).frame(width: 107, alignment: .leading)
                    Text(row.info?.runtimeName ?? "—").frame(width: 82, alignment: .leading)
                        .foregroundStyle(row.info?.pool?.live == false ? Palette.amber : Palette.text)
                        .help(row.info?.pool?.title ?? row.info?.runtimeName ?? "")
                    Text(row.info?.certificateStatus ?? "—").frame(width: 80, alignment: .leading)
                        .foregroundStyle(sslColor).help(row.info?.certificate ?? row.info?.certificateStatus ?? "")
                    Text(row.info?.response ?? "—").frame(width: 68, alignment: .trailing)
                }
                Text(row.stats?.rate ?? "—").frame(width: 72, alignment: .trailing)
                    .help(row.stats?.explanation ?? tr("Requests in the last 60 seconds. ≥ indicates a partial minute."))
                Image(systemName: "chevron.right").font(.caption.weight(.medium)).frame(width: 12).foregroundStyle(Palette.muted)
            }.font(.panelText).monospacedDigit().lineLimit(1)
                .padding(.horizontal, Spacing.row).frame(height: 56)
                .background(hover ? Palette.chrome : Color.clear).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hover = $0 }
    }

    private var sslColor: Color {
        guard let days = row.info?.days else { return Palette.muted }
        return days < 0 ? Palette.red : days <= 30 ? Palette.amber : Palette.green
    }

    private func errors(_ index: Int, color: Color) -> some View {
        let counts = row.stats?.counts ?? []
        let count = counts.indices.contains(index) ? counts[index] : nil
        return Text(count.map(String.init) ?? "—").foregroundStyle((count ?? 0) > 0 ? color : Palette.muted)
            .frame(width: 52, alignment: .trailing)
    }
}
