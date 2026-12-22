import SwiftUI

struct ConfirmSheetAction: ViewModifier {
    @Binding var action: RemoteChange?
    let connection: SSHSession
    var onSuccess: (@MainActor (String) -> Void)? = nil
    @Environment(Workspace.self) private var model
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content.alert(action?.title ?? "", isPresented: Binding(get: { action != nil }, set: { if !$0 { action = nil } }),
                      presenting: action) { change in
            Button(tr("Cancel"), role: .cancel) {}
            Button(tr("Confirm"), role: change.destructive ? .destructive : nil) {
                guard !model.changing, !model.access.locked, model.session === connection else { return }
                model.apply(change, on: connection, onSuccess: onSuccess)
                dismiss()
            }.disabled(model.changing)
        } message: { change in Text(connection.server.name + " · " + connection.server.address + "\n" + change.detail) }
    }
}
