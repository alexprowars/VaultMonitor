import SwiftUI

struct SMARTView: View {
    let disk: DiskRecord
    let connection: SSHSession
    @Environment(\.dismiss) private var dismiss
    @State private var report = Feed<SMARTReport>()

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Label("SMART · \(disk.name)", systemImage: "internaldrive").font(.dialogTitle)
                Spacer()
                if let result = report.value?.passed {
                    StateLabel(text: result ? tr("Passed") : tr("Failure detected"),
                               color: result ? Palette.green : Palette.red)
                }
            }
            if let error = report.error { Notice(text: error) }
            else if let value = report.value {
                if value.passed == nil { Text(tr("SMART health status unavailable.")).foregroundStyle(Palette.amber) }
                if !value.messages.isEmpty { Notice(text: value.messages) }
                ScrollView {
                    VStack(spacing: Spacing.compact) {
                        ForEach(value.fields.indices, id: \.self) { i in
                            HStack {
                                Text(value.fields[i].0).foregroundStyle(Palette.muted)
                                Spacer()
                                Text(value.fields[i].1).monospacedDigit().textSelection(.enabled)
                            }
                            Divider()
                        }
                    }
                }.frame(maxHeight: 340)
            } else { ProgressView().controlSize(.small) }
            HStack {
                Spacer()
                Button(tr("Close")) { dismiss() }.buttonStyle(ActionStyle(primary: true)).keyboardShortcut(.defaultAction)
            }
        }.sheetBody(width: 490)
        .task {
            await report.loadSMART(on: connection, disk: disk)
        }
    }
}
