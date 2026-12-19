import SwiftUI

struct CronEditor: View {
    let item: CronJob
    let original: Crontab
    let submit: (RemoteChange) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var schedule: String
    @State private var command: String
    @State private var enabled: Bool
    @State private var error: String?

    init(item: CronJob, original: Crontab, submit: @escaping (RemoteChange) -> Void) {
        self.item = item
        self.original = original
        self.submit = submit
        _schedule = State(initialValue: item.schedule)
        _command = State(initialValue: item.command)
        _enabled = State(initialValue: item.enabled)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.section) {
            Text(item.id == -1 ? tr("New Cron Job") : tr("Edit Cron Job")).font(.dialogTitle)
            Field(label: tr("Minute · Hour · Day of month · Month · Day of week")) {
                HStack {
                    TextField("0 3 * * *", text: $schedule).formField()
                    Menu(tr("Presets")) {
                        Button(tr("Every 15 minutes")) { schedule = "*/15 * * * *" }
                        Button(tr("Hourly")) { schedule = "@hourly" }
                        Button(tr("Daily at 03:00")) { schedule = "0 3 * * *" }
                        Button(tr("Weekdays at 09:00")) { schedule = "0 9 * * 1-5" }
                        Button(tr("At startup")) { schedule = "@reboot" }
                    }.fixedSize()
                }
            }
            Field(label: tr("Command on server")) {
                TextField("/usr/local/bin/backup", text: $command).formField()
            }
            Toggle(tr("Job enabled"), isOn: $enabled)
            if let error { Notice(text: error) }
            HStack {
                Spacer()
                Button(tr("Cancel")) { dismiss() }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
                Button(tr("Continue")) {
                    let updated = CronJob(id: item.id, schedule: schedule, command: command, enabled: enabled)
                    do { submit(try original.change(updated)) } catch { self.error = error.localizedDescription }
                }.buttonStyle(ActionStyle(primary: true)).keyboardShortcut(.defaultAction)
            }
        }.sheetBody(width: 510)
    }
}
