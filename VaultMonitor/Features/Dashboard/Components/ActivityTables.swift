import SwiftUI

private struct ActivityRows<Row: Identifiable, Content: View>: View {
    let grid: RecordGrid
    let rows: [Row]
    @ViewBuilder let content: (Row) -> Content

    var body: some View {
        grid.header.font(.detailLabel).foregroundStyle(Palette.muted)
            .padding(.horizontal, Spacing.compact)
            .listRowSurface(header: true, height: LayoutMetrics.tableHeaderHeight)
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(rows) { row in
                    content(row)
                        .padding(.horizontal, Spacing.compact)
                        .listRowSurface(header: false, height: LayoutMetrics.rowHeight, last: row.id == rows.last?.id)
                }
            }
        }
    }
}

struct DiskActivityCard: View {
    let sample: Reading
    let previous: Reading?
    @Environment(Workspace.self) private var model

    var body: some View {
        let rows = DeviceActivity.rows(sample, after: previous)
        let grid = RecordGrid(columns: [
            .init(tr("Disk"), weight: 28, minimum: 70),
            .init(tr("Read"), weight: 26, minimum: 80, numeric: true),
            .init(tr("Write"), weight: 26, minimum: 80, numeric: true),
            .init("IOPS", weight: 20, minimum: 52, numeric: true)
        ])
        VStack(spacing: 0) {
            PanelHeading(title: DashboardKind.diskActivity.title) { model.page = .storage }
            if rows.isEmpty {
                PanelMessage(message: tr("No disk counters available."))
            } else {
                ActivityRows(grid: grid, rows: rows) { row in
                    grid.row {
                        Text(row.id).font(.rowTitle).truncationMode(.middle).help(row.id)
                        Text(Format.rate(row.read)).foregroundStyle(MonitorField.read.tint)
                        Text(Format.rate(row.write)).foregroundStyle(MonitorField.write.tint)
                        Text(row.iops.map { Format.number($0) } ?? "—")
                            .help(tr("Read") + " " + MonitorField.readOps.formatted(row.readOps) + " · " +
                                  tr("Write") + " " + MonitorField.writeOps.formatted(row.writeOps))
                    }.minimumScaleFactor(0.75)
                }
            }
        }.padding(Spacing.compact).panel()
    }
}

struct MachineSummary: View {
    let filter: DashboardFilter
    let feed: Feed<DashboardMachines>
    @Environment(Workspace.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            PanelHeading(title: filter.title(DashboardKind.machines.title)) {
                model.page = .vm
                model.sections.vm.navigate(to: .machines)
            }
            if model.sections.checkingSoftware {
                PanelMessage(message: tr("Loading…"))
            } else if let error = model.sections.software.error {
                PanelMessage(message: error, failed: true)
            } else if model.sections.inventory?.hasVMRuntime != true {
                PanelMessage(message: tr("VM metrics require libvirt and python3-libvirt."))
            } else if let error = feed.error {
                PanelMessage(message: error, failed: true)
            } else if let machines = feed.value {
                let rows = machines.guests.filter(filter.matches)
                if rows.isEmpty {
                    PanelMessage(message: machines.guests.isEmpty ? tr("No virtual machines") : tr("No matches"))
                } else {
                    table(rows, usage: machines.usage)
                }
            } else {
                PanelMessage(message: tr("Loading…"))
            }
        }.padding(Spacing.compact).panel()
    }

    private func table(_ rows: [VMGuest], usage: [String: VMPoint]) -> some View {
        let grid = RecordGrid(columns: [
            .init(tr("Name"), weight: 44, minimum: 100),
            .init("CPU", weight: 14, minimum: 45, numeric: true),
            .init("RAM", weight: 20, minimum: 65, numeric: true),
            .init(tr("Network"), weight: 22, minimum: 78, numeric: true)
        ])
        return ActivityRows(grid: grid, rows: rows) { guest in
            let point = usage[guest.id]
            grid.row(open: {
                model.page = .vm
                model.sections.vm.navigate(to: .monitoring, guestID: guest.id)
            }) {
                HStack(spacing: Spacing.small) {
                    StatusDot(color: guest.displayStatus.kind.color)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(guest.name).font(.rowTitle).truncationMode(.middle)
                        Text(guest.status).font(.detailText).foregroundStyle(Palette.muted)
                    }
                }.help(guest.name + " · " + guest.status)
                Text(Format.percent(point?.cpu))
                Text(MonitorField.ram.formatted(point?.memory)).help("RSS · " + guest.allocation)
                Text(Format.rate(point?.net))
            }.minimumScaleFactor(0.75)
        }
    }
}
