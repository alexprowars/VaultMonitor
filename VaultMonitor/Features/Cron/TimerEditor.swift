import SwiftUI

struct TimerEditor: View {
    let timer: TimerRecord
    let connection: SSHSession
    let vm: CronViewModel
    @State private var pending: RemoteChange?
    @State private var calendar: String
    @State private var error: String?
    @State private var issue: TimerRecord.Issue?

    init(timer: TimerRecord, connection: SSHSession, vm: CronViewModel) {
        self.vm = vm
        self.timer = timer
        self.connection = connection
        _calendar = State(initialValue: timer.calendar.count == 1 ? timer.calendar[0] : "")
    }

    var body: some View {
        let initial = timer.calendar.count == 1 ? timer.calendar[0] : ""
        EditorSheet(title: tr("Calendar schedule"), symbol: "timer", context: connection.server.name + " · " + timer.id,
                    width: LayoutMetrics.formWidth, height: 390, dirty: calendar != initial, message: error) {
            if !timer.calendar.isEmpty {
                Text(timer.calendar.joined(separator: "\n")).textSelection(.enabled).foregroundStyle(Palette.muted)
            }
            Field(label: tr("OnCalendar · Server time"), required: true) {
                TextField("Mon..Fri *-*-* 09:00:00", text: $calendar).formField().formTarget(.calendar, issue)
            }
            Text(tr("For example, daily or *-*-* 03:00:00. VaultMonitor will save one schedule in 90-vaultmonitor.conf. It will replace all previous intervals. This requires administrator access and systemctl edit with --stdin support."))
                .fixedSize(horizontal: false, vertical: true).foregroundStyle(Palette.muted)
        } actions: {
            if timer.managed {
                Button(tr("Restore Original")) { stage(nil) }.buttonStyle(ActionStyle())
            }
            Button(tr("Save")) { stage(calendar) }.buttonStyle(ActionStyle(primary: true))
                .keyboardShortcut(.defaultAction)
        }
        .onChange(of: calendar) {
            error = nil
            issue = issue?.rechecked { _ = try timer.schedule(calendar) }
        }
        .modifier(ConfirmSheetAction(action: $pending, connection: connection))
    }

    private func stage(_ expression: String?) {
        error = nil
        issue = nil
        do { pending = try vm.schedule(expression, for: timer) }
        catch let invalid as TimerRecord.Issue { issue = invalid }
        catch { self.error = error.localizedDescription }
    }
}
