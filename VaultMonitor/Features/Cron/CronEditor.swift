import SwiftUI

struct CronEditor: View {
    let item: CronJob
    let original: Crontab
    let connection: SSHSession
    let vm: CronViewModel
    @State private var pending: RemoteChange?
    @State private var schedule: String
    @State private var command: String
    @State private var enabled: Bool
    @State private var error: String?
    @State private var issue: CronJob.Issue?

    private var updated: CronJob {
        CronJob(id: item.id, schedule: schedule, command: command, enabled: enabled)
    }

    init(item: CronJob, original: Crontab, connection: SSHSession, vm: CronViewModel) {
        self.vm = vm
        self.item = item
        self.original = original
        self.connection = connection
        _schedule = State(initialValue: item.schedule)
        _command = State(initialValue: item.command)
        _enabled = State(initialValue: item.enabled)
    }

    var body: some View {
        let dirty = schedule != item.schedule || command != item.command || enabled != item.enabled
        EditorSheet(title: item.id == -1 ? tr("New Cron Job") : tr("Edit Cron Job"), symbol: "calendar",
                    context: connection.server.address, width: LayoutMetrics.formWidth, height: 410,
                    dirty: dirty, message: error) {
            Field(label: tr("Minute · Hour · Day of month · Month · Day of week"), required: true) {
                HStack(alignment: .top, spacing: Spacing.control) {
                    TextField("0 3 * * *", text: $schedule).formField().formTarget(.schedule, issue)
                    Menu(tr("Presets")) {
                        Button(tr("Every 15 minutes")) { schedule = "*/15 * * * *" }
                        Button(tr("Hourly")) { schedule = "@hourly" }
                        Button(tr("Daily at 03:00")) { schedule = "0 3 * * *" }
                        Button(tr("Weekdays at 09:00")) { schedule = "0 9 * * 1-5" }
                        Button(tr("At startup")) { schedule = "@reboot" }
                    }.fixedSize().fieldControl()
                }
            }
            Field(label: tr("Command on server"), required: true) {
                TextField("/usr/local/bin/backup", text: $command).formField().formTarget(.command, issue)
            }
            Toggle(tr("Job enabled"), isOn: $enabled)
        } actions: {
            Button(tr("Save")) {
                error = nil
                issue = nil
                do { pending = try vm.change(updated, in: original) }
                catch let invalid as CronJob.Issue { issue = invalid }
                catch { self.error = error.localizedDescription }
            }.buttonStyle(ActionStyle(primary: true)).keyboardShortcut(.defaultAction)
        }
        .onChange(of: [schedule, command]) {
            error = nil
            issue = issue?.rechecked { _ = try updated.line() }
        }
        .modifier(ConfirmSheetAction(action: $pending, connection: connection))
    }
}
