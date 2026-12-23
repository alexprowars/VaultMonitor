import SwiftUI

struct FirewallView: View {
    let connection: SSHSession
    @Environment(Workspace.self) private var model
    @State private var pending: RemoteChange?
    @State private var problem: UFW.Issue?
    @Bindable var vm: FirewallViewModel

    var body: some View {
        VStack(spacing: Spacing.row) {
            PanelToolbar {
                if let info = vm.feed.value {
                    StateLabel(info.active ? .init(tr("UFW active"), .active) : .init(tr("UFW inactive"), .warning))
                    Text("SSH · \(String(info.port))").foregroundStyle(Palette.muted)
                }
            } trailing: {
                if vm.adding {
                    DraftCancel(dirty: vm.hasDraft, onCancel: clearDraft).disabled(model.changing)
                } else {
                    CreateButton(tr("Add rule")) { vm.adding = true }
                        .disabled(model.changing || vm.feed.value == nil || vm.feed.error != nil)
                }
            }
            if vm.adding, let data = vm.feed.value { form(data) }
            if let data = vm.feed.value, !data.active, vm.feed.error == nil {
                VStack(alignment: .leading, spacing: Spacing.control) {
                    Notice(text: tr("These rules are inactive. You can enable UFW in Terminal after checking SSH access."))
                    ScrollView {
                        Text(data.pending.components(separatedBy: "\n").filter { vm.query.isEmpty || $0.localizedCaseInsensitiveContains(vm.query) }
                            .joined(separator: "\n")).monospaced().textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }.padding(Spacing.panel).panel()
            } else {
                let rows = vm.filtered
                let grid = RecordGrid(columns: [
                    .init("#", weight: 0, minimum: 36, numeric: true),
                    .init(tr("Action"), weight: 10, minimum: 108),
                    .init(tr("Source"), weight: 45, minimum: 116),
                    .init(tr("Address"), weight: 45, minimum: 116)
                ], actionsWidth: LayoutMetrics.rowActionSize)
                RecordList(rows: rows, error: vm.feed.error, loading: vm.feed.loading,
                           filtered: !vm.query.isEmpty, header: { grid.header }) { rule in
                    grid.row {
                        Text(String(rule.id)).foregroundStyle(Palette.muted)
                        StateLabel(.init(rule.action, rule.allow ? .active : .denied))
                        Text(rule.source).truncationMode(.middle).help(rule.source)
                        HStack(spacing: Spacing.small) {
                            Image(systemName: "arrow.right").foregroundStyle(Palette.muted)
                            Text(rule.destination).truncationMode(.middle).help(rule.destination)
                        }
                    } commands: {
                        IconButton("trash", tr("Delete"), subject: "#\(rule.id) · \(rule.source) → \(rule.destination)") {
                            if let data = vm.feed.value { model.propose { try vm.remove(rule, in: data) } }
                        }.disabled(model.changing)
                    }.recordInsets()
                }
            }
        }.task(id: model.refreshID) {
            await vm.load(on: connection, revision: model.refreshID)
        }
    }

    private func clearDraft() {
        vm.clearDraft()
        problem = nil
    }

    private func form(_ data: UFW) -> some View {
        InlineForm(title: tr("Incoming traffic"), message: problem?.message) {
            HStack(alignment: .fieldCenter, spacing: Spacing.control) {
                Field(label: tr("Action")) {
                    FieldMenu(label: tr("Action"), selection: $vm.policy, values: ["allow", "deny", "reject", "limit"]) {
                        switch $0 {
                        case "deny": tr("Deny")
                        case "reject": tr("Reject")
                        case "limit": tr("Limit")
                        default: tr("Allow")
                        }
                    }
                }.frame(width: 144)
                Field(label: tr("Protocol")) {
                    FieldMenu(label: tr("Protocol"), selection: $vm.proto, values: ["tcp", "udp"]) { $0.uppercased() }
                }.frame(width: 90)
                Field(label: tr("Port"), required: true) {
                    TextField(tr("Port"), text: $vm.port).formField().formTarget(.port, problem)
                }.frame(width: 82)
                Field(label: tr("Source")) {
                    TextField(tr("Source IP or CIDR · empty for all"), text: $vm.source)
                        .formField().formTarget(.source, problem)
                        .help(tr("Source IP or CIDR · empty for all"))
                }
                CreateButton(tr("Add")) {
                    do {
                        pending = try vm.add(to: data)
                        problem = nil
                    } catch let invalid as UFW.Issue { problem = invalid }
                    catch { model.error = error.localizedDescription }
                }.fieldControl().disabled(model.changing || vm.feed.error != nil)
            }
        }
        .onChange(of: [vm.port, vm.source, vm.policy, vm.proto, String(data.port)]) {
            problem = problem?.rechecked { _ = try vm.add(to: data) }
        }
        .modifier(ConfirmSheetAction(action: $pending, connection: connection, dismissOnSuccess: false) { _ in
            clearDraft()
        })
    }
}
