import SwiftUI

struct TimerEditor: View {
    let timer: TimerRecord
    let submit: (RemoteChange) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var calendar: String
    @State private var error: String?

    init(timer: TimerRecord, submit: @escaping (RemoteChange) -> Void) {
        self.timer = timer
        self.submit = submit
        _calendar = State(initialValue: timer.calendar.count == 1 ? timer.calendar[0] : "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Label(timer.id, systemImage: "timer").font(.dialogTitle)
            if !timer.calendar.isEmpty {
                Text(timer.calendar.joined(separator: "\n")).textSelection(.enabled).foregroundStyle(Palette.muted)
            }
            Field(label: tr("OnCalendar · Server time")) {
                TextField("Mon..Fri *-*-* 09:00:00", text: $calendar).formField()
            }
            Text(tr("For example, daily or *-*-* 03:00:00. VaultMonitor will save one schedule in 90-vaultmonitor.conf. It will replace all previous intervals. This requires administrator access and systemctl edit with --stdin support."))
                .fixedSize(horizontal: false, vertical: true).foregroundStyle(Palette.muted)
            if let error { Notice(text: error) }
            HStack {
                if timer.managed {
                    Button(tr("Restore Original")) { stage(nil) }.buttonStyle(ActionStyle())
                }
                Spacer()
                Button(tr("Cancel")) { dismiss() }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
                Button(tr("Continue")) { stage(calendar) }.buttonStyle(ActionStyle(primary: true))
                    .disabled(calendar.isEmpty).keyboardShortcut(.defaultAction)
            }
        }.sheetBody(width: 520)
    }

    private func stage(_ expression: String?) {
        do { submit(try timer.schedule(expression)) } catch { self.error = error.localizedDescription }
    }
}
