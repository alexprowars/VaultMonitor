import SwiftUI

struct SambaView: View {
    let connection: SSHSession
    @Environment(Workspace.self) private var model
    @Bindable var vm: SambaViewModel
    @State private var draft: SambaDraft?
    @State private var check: SambaShare?
    @State private var acl: SambaShare?
    @State private var initialUser = ""
    @State private var settings = false

    private var tabs: [String] {
        [tr("Shares"), tr("Users"), tr("Access matrix"), "Time Machine", tr("Recycle bin"), tr("Connections")]
    }

    var body: some View {
        VStack(spacing: Spacing.row) {
            HStack {
                ViewThatFits(in: .horizontal) {
                    PanelTabs(section: $vm.section, titles: tabs)
                    Picker(tr("Category"), selection: $vm.section) {
                        ForEach(tabs.indices, id: \.self) { Text(tabs[$0]).tag($0) }
                    }.labelsHidden().frame(maxWidth: 235)
                }
                Spacer()
                if model.changing || vm.inventory.loading { ProgressView().controlSize(.small) }
                if let info = vm.inventory.value {
                    StateLabel(text: "smbd", color: info.running ? Palette.green : Palette.amber)
                        .help(info.running ? tr("Running") : tr("Check the smbd service."))
                    IconButton("slider.horizontal.3", tr("Samba server settings")) { settings = true }.barControl()
                        .sheet(isPresented: $settings) {
                            SambaSettingsView(connection: connection, vm: SambaSettingsViewModel(info: info))
                        }
                }
            }
            if let plan = model.sections.inventory?.plan(for: .sambaTools) {
                HStack {
                    Text(plan.packages.joined(separator: ", ")).font(.codeText).foregroundStyle(Palette.muted)
                    Spacer()
                    InstallSoftwareButton(plan: plan, label: plan.title)
                }.padding(Spacing.control).panel()
            }
            if let error = vm.inventory.error {
                EmptyMessage(icon: "folder.badge.questionmark", title: tr("Cannot load Samba configuration"), detail: error)
            } else if let info = vm.inventory.value {
                content(info)
                    .sheet(item: $draft) { item in SambaEditor(connection: connection, info: info, draft: item) }
                    .sheet(item: $check) { item in
                        SambaAccessCheck(connection: connection, info: info, share: item, user: initialUser)
                    }
                    .sheet(item: $acl) { item in SambaACLView(connection: connection, info: info, share: item) }
            } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .task(id: model.refreshID) {
            await vm.load(on: connection, revision: model.refreshID)
            guard !Task.isCancelled, vm.inventory.error == nil, let info = vm.inventory.value,
                  let path = model.files.sambaPath else { return }
            model.files.sambaPath = nil
            draft = SambaDraft(path: path, serverUsers: info.setting("valid users"))
        }
        .onChange(of: vm.section) {
            if case .details = model.inspection { model.inspection = nil }
        }
        .onDisappear { model.files.sambaPath = nil }
    }

    @ViewBuilder private func content(_ info: SambaInventory) -> some View {
        switch vm.section {
        case 1: SambaUsersView(connection: connection, info: info, vm: vm)
        case 2: SambaMatrix(info: info) { share, user in initialUser = user; check = share }
        case 5: SambaConnectionsView(connection: connection, info: info, vm: vm.connections)
        case 4: SambaBinView(connection: connection, info: info, vm: vm.bin) { draft = SambaDraft(share: $0) }
        default:
            SambaSharesView(connection: connection, info: info, machine: vm.section == 3,
                            vm: vm.section == 3 ? vm.backups : vm.resources, draft: $draft, acl: $acl) {
                initialUser = info.active.first ?? ""
                check = $0
            }.id(vm.section)
        }
    }
}
