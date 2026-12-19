import SwiftUI

struct PowerView: View {
    let connection: SSHSession
    let action: ServerUtility
    @Environment(Workspace.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var vm = PowerViewModel()
    @State private var confirm = false

    var body: some View {
        @Bindable var vm = vm
        VStack(alignment: .leading, spacing: Spacing.section) {
            Label(action.title, systemImage: action.icon).font(.dialogTitle)
            Text(connection.server.name + " · " + connection.server.address).fontWeight(.semibold)
            if let remaining = vm.remaining {
                ProgressView(value: Double(remaining), total: Double(vm.seconds))
                Text(vm.sending ? tr("Sending request…") : tr("\(String(remaining)) sec")).font(.title2.monospacedDigit())
            } else {
                Picker(tr("Countdown"), selection: $vm.seconds) {
                    ForEach([10, 30, 60, 120], id: \.self) { Text(tr("\(String($0)) sec")).tag($0) }
                }.pickerStyle(.segmented)
            }
            Text(action == .reboot ? tr("After SSH disconnects, VaultMonitor will wait for a new Linux boot ID.")
                                   : tr("SSH will disconnect. Automatic reconnect will be skipped."))
                .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            if let issue = vm.issue { Notice(text: issue) }
            HStack {
                Spacer()
                Button(tr("Cancel")) { dismiss() }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction).disabled(vm.sending)
                if vm.remaining == nil {
                    Button(action.title) { confirm = true }.buttonStyle(ActionStyle(destructive: true)).disabled(model.changing)
                }
            }
        }.sheetBody().interactiveDismissDisabled(vm.sending)
            .alert(action.title + "?", isPresented: $confirm) {
                Button(tr("Cancel"), role: .cancel) {}
                Button(tr("Start countdown"), role: .destructive) { vm.start() }
            } message: {
                Text(connection.server.address + "\n" + tr("All SSH sessions, transfers and running services will be interrupted."))
            }
            .task(id: vm.remaining != nil) {
                if await vm.countdown(action, on: connection, workspace: model) { dismiss() }
            }
    }
}
