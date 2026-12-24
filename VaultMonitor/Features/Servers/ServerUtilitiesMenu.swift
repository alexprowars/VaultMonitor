import SwiftUI

struct ServerUtilitiesMenu: View {
    @Environment(Workspace.self) private var model
    var body: some View {
        ForEach(ServerUtility.allCases) { item in
            Button(item.title, systemImage: item.icon) {
                if item == .hardware { model.page = .hardware } else { model.utility = item }
            }.disabled(item != .hardware && (model.changing || model.session?.profile.readOnly == true))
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
            Text(status.reboot ? tr("Waiting for the server to reboot…") : tr("Reconnecting over SSH…")).font(.dialogTitle)
            Text(server.name + " · " + server.address).foregroundStyle(Palette.muted)
            Text(tr("Attempt") + " \(status.attempt) / \(RecoveryStatus.attempts)").monospacedDigit()
            Button(tr("Cancel")) { model.shutdown() }.buttonStyle(ActionStyle())
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
