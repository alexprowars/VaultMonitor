import SwiftUI

@MainActor struct PackageJob: Identifiable {
    let id = UUID()
    let title: String
    let command: String
    let shell = ShellController()
}

struct PackageExecution: View {
    let job: PackageJob
    let connection: SSHSession
    private var shell: ShellController { job.shell }
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.section) {
            HStack {
                Text(job.title).font(.dialogTitle)
                Spacer()
                Button(tr("Done")) { dismiss() }.buttonStyle(ActionStyle(primary: true)).disabled(!shell.finished)
            }
            TerminalPane(shell: shell, connection: connection, command: job.command).frame(height: 450)
            Text(tr("Wait for APT to finish. To cancel, press Control-C in the terminal."))
                .foregroundStyle(Palette.muted)
        }.sheetBody(width: 830).interactiveDismissDisabled(!shell.finished)
    }
}
