import SwiftUI

struct CronView: View {
    let connection: SSHSession
    @Environment(Workspace.self) private var model
    @Bindable var vm: CronViewModel
    @State private var editor: Edit?
    @State private var timerEditor: TimerRecord?

    private struct Edit: Identifiable {
        let id = UUID()
        let job: CronJob
        let original: Crontab
    }

    var body: some View {
        VStack(spacing: Spacing.row) {
            PanelToolbar {
                PanelTabs(.primary, selection: $vm.timers, titles: ("Crontab", tr("systemd timers")), label: tr("Scheduler"))
            } trailing: {
                SearchBox(query: $vm.query, hint: tr("Search jobs")).frame(minWidth: 180)
                if !vm.timers && model.sections.inventory?.missing(.cron) != true {
                    CreateButton(tr("Add Job")) {
                        if let tab = vm.schedule.value {
                            editor = Edit(job: CronJob(id: -1, schedule: "@daily", command: "", enabled: true), original: tab)
                        }
                    }.disabled(vm.schedule.value == nil || vm.schedule.error != nil || model.changing)
                }
            }
            if vm.timers {
                let rows = vm.visibleTimers
                let grid = RecordGrid.nameAndStatus(tr("Service"), actionsWidth: 92)
                RecordList(rows: rows, error: vm.units.error, loading: vm.units.loading,
                           filtered: !vm.query.isEmpty, selected: model.inspectorVisible ? model.inspection?.id : nil,
                           header: { grid.header }) { row in timer(row, grid) }
                    .task(id: model.refreshID) {
                        await vm.loadTimers(on: connection, revision: model.refreshID)
                    }
                Text(tr("Times use the server’s time zone. Select a timer to see its settings."))
                    .foregroundStyle(Palette.muted)
            } else if model.sections.checkingSoftware {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let plan = model.sections.inventory?.plan(for: .cron) {
                SoftwareOffer(plan: plan)
            } else {
                let rows = vm.visibleJobs
                let grid = RecordGrid(columns: [
                    .init(tr("Time"), weight: 20, minimum: 158),
                    .init(tr("Command"), weight: 80, minimum: 190)
                ], actionsWidth: 92)
                RecordList(rows: rows, error: vm.schedule.error, loading: vm.schedule.loading,
                           filtered: !vm.query.isEmpty, header: { grid.header }) { item in
                    if let tab = vm.schedule.value { job(item, tab, grid) }
                }.task(id: model.refreshID) {
                    await vm.loadSchedule(on: connection, revision: model.refreshID)
                }
                Label(tr("Personal crontab · \(connection.server.user)"), systemImage: "person")
                    .foregroundStyle(Palette.muted)
            }
        }
        .onChange(of: vm.timers) { vm.query = ""; model.inspection = nil }
        .sheet(item: $timerEditor) { timer in
            TimerEditor(timer: timer, connection: connection, vm: vm)
        }
        .sheet(item: $editor) { edit in
            CronEditor(item: edit.job, original: edit.original, connection: connection, vm: vm)
        }
    }

    private func job(_ item: CronJob, _ tab: Crontab, _ grid: RecordGrid) -> some View {
        grid.row(open: { editor = Edit(job: item, original: tab) }) {
            HStack(spacing: Spacing.small) {
                StatusDot(color: item.enabled ? Palette.green : Palette.muted)
                Text(item.schedule).foregroundStyle(Palette.accent).help(item.schedule)
            }.font(.codeText)
            Text(item.command).foregroundStyle(item.enabled ? Palette.text : Palette.muted)
                .font(.codeText).lineLimit(2).truncationMode(.middle).help(item.command)
        } commands: {
            HStack(spacing: Spacing.tight) {
                IconButton(item.enabled ? "pause.fill" : "play.fill", item.enabled ? tr("Pause Job") : tr("Enable"), subject: item.command) {
                    let changed = CronJob(id: item.id, schedule: item.schedule, command: item.command, enabled: !item.enabled)
                    model.propose { try vm.change(changed, in: tab) }
                }
                IconButton("pencil", tr("Edit"), subject: item.command) { editor = Edit(job: item, original: tab) }
                IconButton("trash", tr("Delete Job"), subject: item.command) { model.propose { try vm.change(item, in: tab, deleting: true) } }
            }
        }.recordInsets().disabled(model.changing)
    }

    private func timer(_ row: TimerRecord, _ grid: RecordGrid) -> some View {
        let active = row.state == "active"
        let enabled = row.enabled == "enabled"
        return grid.row(open: {
            model.inspect(.record(row, title: row.id, symbol: "timer", in: vm.units) { timer in
                [(tr("Status"), timer.displayStatus.text), (tr("Start at boot"), Format.unitState(timer.enabled)),
                 (tr("Service"), timer.service), (tr("Calendar"), timer.calendar.joined(separator: "\n")),
                 (tr("Last run"), timer.last), (tr("Next run"), timer.next)]
            })
        }) {
            HStack(spacing: Spacing.small) {
                Glyph(name: "timer")
                VStack(alignment: .leading, spacing: Spacing.tight) {
                    Text(row.id).font(.rowTitle).help(row.id)
                    Text(row.service).font(.detailText).foregroundStyle(Palette.muted).help(row.service)
                }
            }
            VStack(alignment: .leading, spacing: Spacing.tight) {
                HStack(spacing: Spacing.tight) {
                    StateLabel(row.displayStatus)
                    Text("· " + Format.unitState(row.enabled)).foregroundStyle(Palette.muted)
                }.help(row.displayStatus.text + " · " + Format.unitState(row.enabled))
                Text(tr("Next · \(row.next)")).font(.detailText).foregroundStyle(Palette.muted).help(row.next)
            }
        } commands: {
            HStack(spacing: Spacing.tight) {
                IconButton("pencil", tr("Calendar schedule"), subject: row.id) { timerEditor = row }.disabled(model.changing)
                IconButton("doc.text", tr("Service logs"), subject: row.service) { model.openLogs(.journal(row.service)) }
                MoreMenu(subject: row.id) {
                    Button(active ? tr("Stop") : tr("Start")) { model.propose { try vm.change(active ? .stop : .start, for: row) } }
                    Button(enabled ? tr("Disable at Boot") : tr("Enable at Boot")) {
                        model.propose { try vm.change(enabled ? .disable : .enable, for: row) }
                    }.disabled(!["enabled", "disabled"].contains(row.enabled))
                    Button(tr("Timer logs")) { model.openLogs(.journal(row.id)) }
                }.disabled(model.changing)
            }
        }.recordInsets(.detail)
    }
}
