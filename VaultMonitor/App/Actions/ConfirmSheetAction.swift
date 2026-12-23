import SwiftUI

/// The confirmation is transient. Its dismissal never owns the lifetime of the draft.
@MainActor @Observable
final class FormSubmission {
    private(set) var busy = false
    var error: String?

    func submit(_ change: RemoteChange, on connection: SSHSession, in model: Workspace,
                success: @escaping @MainActor (String) -> Void) {
        guard !busy, model.session === connection, !model.access.locked else { return }
        guard !model.changing else { error = tr("Wait for the previous operation to finish."); return }
        busy = true
        error = nil
        model.apply(change, on: connection, onSuccess: success, onFailure: { self.error = $0 },
                    completion: { self.busy = false })
    }
}

struct ConfirmSheetAction: ViewModifier {
    @Binding var action: RemoteChange?
    let connection: SSHSession
    var dismissOnSuccess = true
    var onSuccess: (@MainActor (String) -> Void)? = nil
    @Environment(Workspace.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var submission = FormSubmission()

    func body(content: Content) -> some View {
        content.disabled(submission.busy)
            .interactiveDismissDisabled(submission.busy)
            .onChange(of: action?.isAvailable(), initial: true) {
                if action?.isAvailable() == false {
                    action = nil
                    submission.error = tr("Unavailable")
                }
            }
            .overlay {
                if submission.busy {
                    ProgressView().controlSize(.small).padding(Spacing.section)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: LayoutMetrics.panelRadius))
                }
            }
            .alert(action?.title ?? "", isPresented: Binding(get: { action != nil }, set: { if !$0 { action = nil } }),
                   presenting: action) { change in
                Button(tr("Cancel"), role: .cancel) {}
                Button(tr("Confirm"), role: change.destructive ? .destructive : nil) {
                    submission.submit(change, on: connection, in: model) { output in
                        onSuccess?(output)
                        if dismissOnSuccess { dismiss() }
                    }
                }.disabled(submission.busy || model.changing || model.access.locked ||
                            model.session !== connection || !change.isAvailable())
            } message: { change in
                Text(connection.server.name + " · " + connection.server.address + "\n" + change.detail)
            }
            .alert(tr("Error"), isPresented: Binding(get: { submission.error != nil }, set: { if !$0 { submission.error = nil } })) {
                Button(tr("Close"), role: .cancel) {}
            } message: { Text(submission.error ?? "") }
    }
}
