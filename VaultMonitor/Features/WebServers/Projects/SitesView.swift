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
            PanelToolbar {
                SearchBox(query: $vm.query, hint: tr("Domain, path or pool")).frame(minWidth: 196, maxWidth: 290)
            } trailing: {
                if vm.dashboard.loading { ProgressView().controlSize(.small) }
                SiteProbeToggle(vm: vm)
                CreateButton(tr("New site")) { wizard = true }
                    .disabled(model.changing || vm.dashboard.value == nil)
            }
            if let dashboard = vm.dashboard.value {
                filters(dashboard.rows)
            }
            if vm.dashboard.value?.rows.isEmpty == true, vm.dashboard.error == nil, !vm.dashboard.loading {
                EmptyMessage(icon: "globe", title: tr("No sites found"),
                             detail: tr("Create a site or add a configuration under /etc/nginx/sites-available.")).panel()
            } else {
                let grid = Self.grid(statistics: statistics)
                RecordList(rows: rows, error: vm.dashboard.error, loading: vm.dashboard.loading || vm.dashboard.value == nil,
                           filtered: !vm.query.isEmpty || vm.filter != .all, header: { grid.header }) { row in
                    SiteListItem(row: row, grid: grid, statistics: statistics) {
                        guard vm.dashboard.error == nil,
                              let current = vm.dashboard.value?.rows.first(where: { $0.id == row.id && $0.site.path == row.site.path })
                        else { return }
                        web.open(current.site)
                    }
                }.id(vm.filter)
            }
            HStack {
                Text(statistics ? tr("Up to 2,000 entries or 512 KB per current log. ≥ indicates a partial minute.")
                     : tr("Enabled means a link exists. HTTP checks use the first domain on the server."))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                if let date = vm.dashboard.updated {
                    Label { Text(date, format: .dateTime.hour().minute().second()).monospacedDigit() }
                          icon: { Image(systemName: "arrow.clockwise") }
                        .help(tr("Updated every 30 seconds"))
                }
            }.font(.detailText).foregroundStyle(Palette.muted)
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

    static func grid(statistics: Bool) -> RecordGrid {
        var columns: [RecordGrid.Column] = [.init(tr("Domain"), weight: 65, minimum: 144)]
        if statistics {
            columns += [
                .init(tr("Requests"), weight: 10, minimum: 82, numeric: true),
                .init(tr("Traffic"), weight: 10, minimum: 88, numeric: true),
                .init("4xx", weight: 5, minimum: 52, numeric: true),
                .init("5xx", weight: 5, minimum: 52, numeric: true)
            ]
        } else {
            columns += [
                .init(tr("Status"), weight: 12, minimum: 112),
                .init(tr("Runtime"), weight: 8, minimum: 82),
                .init("SSL", weight: 6, minimum: 87),
                .init(tr("Response"), weight: 4, minimum: 68, numeric: true)
            ]
        }
        columns.append(.init(tr("Req/min"), weight: 5, minimum: 72, numeric: true))
        return RecordGrid(columns: columns, actionsWidth: 12)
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
    var body: some View {
        StateLabel(row.displayStatus).lineLimit(1).help(row.site.issue ?? row.status)
    }
}

private struct SiteListItem: View {
    let row: SiteRow
    let grid: RecordGrid
    let statistics: Bool
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            grid.row {
                VStack(alignment: .leading, spacing: Spacing.tight) {
                    Text(row.name).font(.rowTitle).help(row.name)
                    Text(row.subtitle).font(.detailText).foregroundStyle(Palette.muted).help(row.site.path)
                }.truncationMode(.middle)
                if statistics {
                    Text(row.stats?.counts == nil ? "—" : String(row.stats?.count ?? 0))
                    Text(row.stats?.bytes.map { Format.bytes(Double($0)) } ?? "—")
                    errors(3, color: Palette.amber)
                    errors(4, color: Palette.red)
                } else {
                    SiteStatus(row: row)
                    Text(row.info?.runtimeName ?? "—")
                        .foregroundStyle(row.info?.pool?.live == false ? Palette.amber : Palette.text)
                        .help(row.info?.pool?.title ?? row.info?.runtimeName ?? "")
                    if let status = row.info?.certificateStatus {
                        StateLabel(status).help(row.info?.certificate ?? status.text)
                    } else { Text("—").foregroundStyle(Palette.muted) }
                    Text(row.info?.response ?? "—")
                }
                Text(row.stats?.rate ?? "—")
                    .help(row.stats?.explanation ?? tr("Requests in the last 60 seconds. ≥ indicates a partial minute."))
            } commands: {
                Image(systemName: "chevron.right").font(.detailLabel).foregroundStyle(Palette.muted).accessibilityHidden(true)
            }.recordInsets(.detail).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func errors(_ index: Int, color: Color) -> some View {
        let counts = row.stats?.counts ?? []
        let count = counts.indices.contains(index) ? counts[index] : nil
        return Text(count.map(String.init) ?? "—").foregroundStyle((count ?? 0) > 0 ? color : Palette.muted)
    }
}
