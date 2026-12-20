import SwiftUI

struct CronView: View {
    let connection: SSHSession
    @Environment(Workspace.self) private var model
    @Bindable var vm: CronViewModel
    @State private var editor: Edit?
    @State private var staged: RemoteChange?
    @State private var timerEditor: TimerRecord?

    private struct Edit: Identifiable {
        let id = UUID()
        let job: CronJob
        let original: Crontab
    }

    var body: some View {
        VStack(spacing: Spacing.row) {
            HStack(spacing: Spacing.row) {
                Picker(tr("Scheduler"), selection: $vm.timers) {
                    Text("Crontab").tag(false)
                    Text(tr("systemd timers")).tag(true)
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
                SearchBox(query: $vm.query, hint: tr("Search jobs"))
                if !vm.timers && model.sections.inventory?.missing(.cron) != true {
                    Button(tr("Add Job")) {
                        if let tab = vm.schedule.value {
                            editor = Edit(job: CronJob(id: -1, schedule: "@daily", command: "", enabled: true), original: tab)
                        }
                    }.buttonStyle(ActionStyle(primary: true)).disabled(vm.schedule.value == nil || vm.schedule.error != nil || model.changing)
                }
            }
            if vm.timers {
                let rows = vm.visibleTimers
                RecordList(rows: rows, error: vm.units.error, loading: vm.units.loading) { row in timer(row) }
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
                RecordList(rows: rows, error: vm.schedule.error, loading: vm.schedule.loading) { item in
                    if let tab = vm.schedule.value { job(item, tab) }
                }.task(id: model.refreshID) {
                    await vm.loadSchedule(on: connection, revision: model.refreshID)
                }
                Label(tr("Personal crontab · \(connection.server.user)"), systemImage: "person")
                    .foregroundStyle(Palette.muted)
            }
        }
        .onChange(of: vm.timers) { vm.query = ""; model.inspection = nil }
        .sheet(item: $timerEditor, onDismiss: confirmStagedEdit) { timer in
            TimerEditor(timer: timer) { staged = $0; timerEditor = nil }
        }
        .sheet(item: $editor, onDismiss: confirmStagedEdit) { edit in
            CronEditor(item: edit.job, original: edit.original) { staged = $0; editor = nil }
        }
    }

    private func confirmStagedEdit() {
        if let staged { model.propose { staged }; self.staged = nil }
    }

    private func job(_ item: CronJob, _ tab: Crontab) -> some View {
        HStack(spacing: Spacing.control) {
            StatusDot(color: item.enabled ? Palette.green : Palette.muted)
            Button { editor = Edit(job: item, original: tab) } label: {
                HStack(spacing: Spacing.row) {
                    Text(item.schedule).foregroundStyle(Palette.accent).frame(width: 156, alignment: .leading)
                    Text(item.command).foregroundStyle(item.enabled ? Palette.text : Palette.muted)
                        .lineLimit(2).truncationMode(.middle).help(item.command)
                    Spacer(minLength: 0)
                }.font(.codeText).contentShape(Rectangle())
            }.buttonStyle(.plain)
            IconButton(item.enabled ? "pause.fill" : "play.fill", item.enabled ? tr("Pause Job") : tr("Enable")) {
                let changed = CronJob(id: item.id, schedule: item.schedule, command: item.command, enabled: !item.enabled)
                model.propose { try tab.change(changed) }
            }
            IconButton("pencil", tr("Edit")) { editor = Edit(job: item, original: tab) }
            IconButton("trash", tr("Delete Job")) { model.propose { try tab.change(item, deleting: true) } }
        }.padding(.horizontal, Spacing.row).padding(.vertical, Spacing.compact).disabled(model.changing)
    }

    private func timer(_ row: TimerRecord) -> some View {
        let active = row.state == "active"
        let enabled = row.enabled == "enabled"
        return HStack(spacing: Spacing.row) {
            Button {
                model.inspect(.details(row.id, "timer", { [(tr("Status"), Format.unitState(row.state)), (tr("Start at boot"), Format.unitState(row.enabled)),
                    (tr("Service"), row.service), (tr("Calendar"), row.calendar.joined(separator: "\n")), (tr("Last run"), row.last), (tr("Next run"), row.next)] }))
            } label: {
                HStack(spacing: Spacing.row) {
                    Glyph(name: "timer", size: 33)
                    VStack(alignment: .leading, spacing: Spacing.tight) {
                        Text(row.id).fontWeight(.semibold)
                        Text(row.service).foregroundStyle(Palette.muted)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .leading, spacing: Spacing.tight) {
                        StateLabel(text: "\(Format.unitState(row.state)) · \(Format.unitState(row.enabled))", color: active ? Palette.green : Palette.muted)
                        Text(tr("Next · \(row.next)")).foregroundStyle(Palette.muted)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.lineLimit(1).contentShape(Rectangle())
            }.buttonStyle(.plain)
            IconButton("pencil", tr("Calendar schedule")) { timerEditor = row }.disabled(model.changing)
            IconButton("doc.text", tr("Service logs")) { model.openLogs(.journal(row.service)) }
            MoreMenu(subject: row.id) {
                Button(active ? tr("Stop") : tr("Start")) { model.propose { try row.change(active ? .stop : .start) } }
                Button(enabled ? tr("Disable at Boot") : tr("Enable at Boot")) {
                    model.propose { try row.change(enabled ? .disable : .enable) }
                }.disabled(!["enabled", "disabled"].contains(row.enabled))
                Button(tr("Timer logs")) { model.openLogs(.journal(row.id)) }
            }.disabled(model.changing)
        }.padding(.horizontal, Spacing.row).padding(.vertical, Spacing.control)
    }
}
