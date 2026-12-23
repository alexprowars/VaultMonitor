import SwiftUI

@MainActor @Observable
final class VMProcessorDraft {
    let report: VMResourceInfo
    private let guest: VMGuest
    private let initial: VMRequest
    var draft: VMRequest
    var dirty: Bool { draft != initial }

    init(guest: VMGuest, report: VMResourceInfo) {
        self.guest = guest
        self.report = report
        var request = VMRequest(.edit, guest)
        request.setResources(report)
        initial = request
        draft = request
    }

    func matches(_ current: VMGuest?) -> Bool {
        guard let current else { return false }
        return current.id == guest.id && current.stamp == guest.stamp && current.state == guest.state &&
            current.boot == guest.boot && current.persistent == guest.persistent
    }

    func validated() throws -> VMRequest {
        var request = draft
        try request.verifyResources(report)
        return request
    }

    func change(in vm: VMViewModel) throws -> RemoteChange {
        guard matches(vm.current), guest.off, guest.persistent else {
            throw Failure(tr("The VM changed. Refresh and retry."))
        }
        let request = try validated()
        return try vm.rowChange(request).requiring { [weak vm, weak self] in
            guard let vm, let self else { return false }
            return vm.section == .processor && vm.processor === self && self.matches(vm.current)
        }
    }
}

struct VMProcessorSettings: View {
    let connection: SSHSession
    @Bindable var vm: VMViewModel
    let guest: VMGuest
    let blocked: Bool
    @Environment(Workspace.self) private var model
    @State private var failure: String?
    @State private var issue: VMFieldIssue?
    @State private var action: RemoteChange?

    private var loadID: String {
        guest.stamp + guest.state + String(guest.boot) + String(guest.persistent) + model.refreshID.uuidString
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.row) {
            Text(tr("CPU and memory")).font(.dialogTitle)
            if let edit = vm.processor {
                editor(edit)
            } else if let failure {
                Notice(text: failure)
                Button(tr("Refresh")) { model.refreshID = UUID() }.buttonStyle(ActionStyle())
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: loadID) { await load() }
    }

    private func load() async {
        // Polling the machines list must not overwrite an in-progress edit.
        guard model.session === connection, !model.access.locked, vm.processor?.dirty != true else { return }
        vm.processor = nil
        failure = nil
        issue = nil
        do {
            var request = VMRequest(.inventory, guest)
            request.section = "resources"
            let data = try await request.send(connection, as: VMInventory.self)
            try Task.checkCancellation()
            guard model.session === connection, !model.access.locked, vm.section == .processor,
                  vm.selected == guest.id, vm.processor?.dirty != true else { return }
            guard let report = data.resourceInfo else { throw Failure(tr("The VM changed. Refresh and retry.")) }
            vm.processor = VMProcessorDraft(guest: guest, report: report)
        } catch {
            if !Task.isCancelled { failure = error.localizedDescription }
        }
    }

    private func editor(_ edit: VMProcessorDraft) -> some View {
        @Bindable var edit = edit
        let stale = !edit.matches(guest)
        let editable = guest.off && guest.persistent && edit.report.editable
        return VStack(alignment: .leading, spacing: Spacing.row) {
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: Spacing.row) {
                        if stale { Notice(text: tr("The VM changed. Refresh and retry.")) }
                        else if !editable && guest.off { Notice(text: tr("Shut down the VM completely and check for a managed save image.")) }
                        VMTuningEditor(draft: $edit.draft, tab: .constant(.hardware), report: edit.report,
                                       targets: edit.report.disks, inlineProcessor: true)
                            .disabled(stale || blocked || (!guest.off && edit.report.editable))
                            .environment(\.vmIssue, issue)
                            .environment(\.editorReader, reader)
                    }
                }
            }
            if let failure { Notice(text: failure) }
            if editable || edit.dirty {
                HStack {
                    Spacer()
                    Button(tr("Cancel")) {
                        vm.navigation.request(dirty: edit.dirty) {
                            vm.processor = nil
                            model.refreshID = UUID()
                        }
                    }.buttonStyle(ActionStyle()).disabled(!edit.dirty)
                    Button(tr("Save")) {
                        do { action = try edit.change(in: vm) }
                        catch let problem as VMFieldIssue { issue = problem }
                        catch { failure = error.localizedDescription }
                    }.buttonStyle(ActionStyle(primary: true)).disabled(!editable || stale || blocked || !edit.dirty)
                }
            }
        }
        .onChange(of: edit.draft) {
            failure = nil
            issue = issue?.rechecked { _ = try edit.validated() }
        }
        .modifier(ConfirmSheetAction(action: $action, connection: connection, dismissOnSuccess: false) { _ in
            if vm.processor === edit { vm.processor = nil }
        })
    }
}
