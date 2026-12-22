import SwiftUI

@MainActor struct PackageJob: Identifiable {
    let id = UUID()
    let title: String
    let command: String
    let shell = ShellController()
    var presenter: UUID?
}

/// Present APT on the sheet that initiated it, retaining the session's single PTY.
struct PackageExecutionSheet: ViewModifier {
    let connection: SSHSession
    var presenter: UUID? = nil
    @Environment(Workspace.self) private var model

    func body(content: Content) -> some View {
        content.sheet(item: Binding(get: {
            model.packageJob?.presenter == presenter ? model.packageJob : nil
        }, set: { newJob in
            guard newJob == nil, !model.access.locked, model.session === connection,
                  let job = model.packageJob, job.presenter == presenter else { return }
            job.shell.stop()
            model.packageJob = nil
            model.refreshID = UUID()
        })) { job in
            PackageExecution(job: job, connection: connection)
        }
        .onDisappear {
            // Locking can detach the wizard. Reattach the same terminal on unlock.
            if let presenter, presenter == model.packageJob?.presenter {
                model.packageJob?.presenter = nil
            }
        }
    }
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
