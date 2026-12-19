import SwiftUI

struct FirewallView: View {
    let connection: SSHSession
    @Environment(Workspace.self) private var model
    @Bindable var vm: FirewallViewModel

    var body: some View {
        VStack(spacing: Spacing.row) {
            HStack {
                if let info = vm.feed.value {
                    StateLabel(text: info.active ? tr("UFW active") : tr("UFW inactive"), color: info.active ? Palette.green : Palette.amber)
                    Text("SSH · \(String(info.port))").foregroundStyle(Palette.muted)
                }
                Spacer()
                SearchBox(query: $vm.query, hint: tr("Search")).frame(maxWidth: 225)
                Button(vm.adding ? tr("Cancel") : tr("Add rule")) { vm.adding.toggle() }
                    .buttonStyle(ActionStyle(primary: !vm.adding)).disabled(vm.feed.value == nil || vm.feed.error != nil)
            }
            if vm.adding, let data = vm.feed.value {
                VStack(alignment: .leading, spacing: 9) {
                    Text(tr("Incoming traffic")).fontWeight(.semibold)
                    HStack {
                        Picker(tr("Action"), selection: $vm.policy) {
                            Text(tr("Allow")).tag("allow")
                            Text(tr("Deny")).tag("deny")
                            Text(tr("Reject")).tag("reject")
                            Text(tr("Limit")).tag("limit")
                        }.labelsHidden().frame(width: 114)
                        Picker(tr("Protocol"), selection: $vm.proto) {
                            Text("TCP").tag("tcp")
                            Text("UDP").tag("udp")
                        }.labelsHidden().frame(width: 78)
                        TextField(tr("Port"), text: $vm.port).formField().frame(width: 82)
                        TextField(tr("Source IP or CIDR · empty for all"), text: $vm.source).formField()
                        Button(tr("Add")) {
                            model.propose { try vm.add(to: data) }
                            if model.pendingChange != nil { vm.adding = false }
                        }.buttonStyle(ActionStyle(primary: true)).disabled(vm.port.isEmpty || model.changing || vm.feed.error != nil)
                    }
                }.padding(Spacing.row).panel()
            }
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
                RecordList(rows: rows, error: vm.feed.error, loading: vm.feed.loading) { rule in
                    HStack(spacing: Spacing.row) {
                        Text("#\(String(rule.id))").foregroundStyle(Palette.muted).frame(width: 35)
                        StateLabel(text: rule.action, color: rule.allow ? Palette.green : Palette.red).frame(width: 111, alignment: .leading)
                        Text(rule.source).frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "arrow.right")
                        Text(rule.destination).frame(maxWidth: .infinity, alignment: .leading)
                        IconButton("trash", tr("Delete")) {
                            if let data = vm.feed.value { model.propose { try data.remove(rule) } }
                        }.disabled(model.changing)
                    }.padding(Spacing.control)
                }
            }
        }.task(id: model.refreshID) {
            await vm.load(on: connection, revision: model.refreshID)
        }
    }
}
