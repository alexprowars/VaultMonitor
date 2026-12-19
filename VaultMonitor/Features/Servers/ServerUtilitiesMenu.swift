import SwiftUI

struct ServerUtilitiesMenu: View {
    @Environment(Workspace.self) private var model
    var body: some View {
        ForEach(ServerUtility.allCases) { item in
            Button(item.title, systemImage: item.icon) { model.utility = item }
                .disabled(model.changing && item != .hardware)
        }
    }
}

struct RecoveryView: View {
    let status: RecoveryStatus
    let server: Server
    @Environment(Workspace.self) private var model
    var body: some View {
        VStack(spacing: Spacing.section) {
            ProgressView()
            Text(status.reboot ? tr("Waiting for the server to reboot…") : tr("Reconnecting over SSH…")).font(.title2.bold())
            Text(server.name + " · " + server.address).foregroundStyle(Palette.muted)
            Text(tr("Attempt") + " \(status.attempt) / \(RecoveryStatus.attempts)").monospacedDigit()
            Button(tr("Cancel")) { model.shutdown() }.buttonStyle(ActionStyle())
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
