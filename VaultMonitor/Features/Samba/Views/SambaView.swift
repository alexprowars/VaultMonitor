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
    @State private var creatingUser = false
    @FocusState private var hostFocused: Bool

    private var shares: SambaSharesViewModel? {
        switch vm.section {
        case 0: vm.resources
        case 3: vm.backups
        default: nil
        }
    }

    var body: some View {
        VStack(spacing: Spacing.row) {
            PanelToolbar {
                PanelTabs(.primary, section: $vm.section, titles: SambaViewModel.tabTitles)
            } trailing: {
                if model.changing || vm.inventory.loading { ProgressView().controlSize(.small) }
                if shares == nil, let info = vm.inventory.value {
                    serverStatus(info)
                    IconButton("slider.horizontal.3", tr("Samba server settings")) { settings = true }.barControl()
                }
                search
                if vm.section == 1, let info = vm.inventory.value, vm.inventory.error == nil {
                    CreateButton(tr("Add Samba user")) { creatingUser = true }
                        .disabled(info.users == nil || model.changing)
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
                if let shares { shareToolbar(shares, info: info) }
                content(info)
                    .sheet(item: $draft) { item in SambaEditor(connection: connection, info: info, draft: item) }
                    .sheet(item: $check) { item in
                        SambaAccessCheck(connection: connection, info: info, share: item, user: initialUser)
                    }
                    .sheet(item: $acl) { item in SambaACLView(connection: connection, info: info, share: item) }
            } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .sheet(isPresented: $settings) {
            if let info = vm.inventory.value {
                SambaSettingsView(connection: connection, vm: SambaSettingsViewModel(info: info))
            }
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

    @ViewBuilder private var search: some View {
        @Bindable var resources = vm.resources
        @Bindable var backups = vm.backups
        @Bindable var bin = vm.bin
        @Bindable var connections = vm.connections
        Group {
            switch vm.section {
            case 0: SearchBox(query: $resources.query, hint: tr("Name or directory"))
            case 1: SearchBox(query: $vm.userQuery, hint: tr("Name or group"))
            case 3: SearchBox(query: $backups.query, hint: tr("Name or directory"))
            case 4: SearchBox(query: $bin.query, hint: tr("File or user"))
            case 5: SearchBox(query: $connections.query, hint: tr("Client, user, share or file"))
            default: EmptyView()
            }
        }.frame(minWidth: 210, maxWidth: 250)
    }

    private func shareToolbar(_ shares: SambaSharesViewModel, info: SambaInventory) -> some View {
        @Bindable var shares = shares
        let machine = vm.section == 3
        return PanelToolbar {
            Text("smb://").foregroundStyle(Palette.muted).fixedSize()
            TextField(connection.server.host, text: $shares.server)
                .textFieldStyle(.plain).font(.panelText).focused($hostFocused)
                .padding(.horizontal, Spacing.row)
                .frame(minWidth: 160, maxWidth: 230).frame(height: LayoutMetrics.toolbarItemHeight)
                .panel(Palette.field, radius: LayoutMetrics.fieldRadius)
                .overlay {
                    if hostFocused {
                        RoundedRectangle(cornerRadius: LayoutMetrics.fieldRadius)
                            .strokeBorder(Palette.accent, lineWidth: 2).allowsHitTesting(false)
                    }
                }
                .contentShape(Rectangle()).onTapGesture { hostFocused = true }
                .accessibilityLabel(tr("Finder hostname or IP address for this profile"))
                .help(tr("Finder hostname or IP address for this profile"))
            CommandDivider()
            serverStatus(info)
        } trailing: {
            Button { settings = true } label: {
                Label(tr("Settings"), systemImage: "slider.horizontal.3")
            }.buttonStyle(ActionStyle()).fixedSize()
                .accessibilityLabel(tr("Samba server settings")).help(tr("Samba server settings"))
            CreateButton(machine ? tr("Set up Time Machine") : tr("New share")) {
                draft = SambaDraft(machine: machine, serverUsers: info.setting("valid users"))
            }.disabled(model.changing)
        }
    }

    private func serverStatus(_ info: SambaInventory) -> some View {
        let detail = info.running ? tr("Running") : tr("Check the smbd service.")
        return StateLabel(.init("smbd", info.running ? .active : .warning))
            .fixedSize().help(detail).accessibilityValue(detail)
    }

    @ViewBuilder private func content(_ info: SambaInventory) -> some View {
        switch vm.section {
        case 1: SambaUsersView(connection: connection, info: info, vm: vm, creating: $creatingUser)
        case 2: SambaMatrix(info: info) { share, user in initialUser = user; check = share }
        case 5: SambaConnectionsView(connection: connection, info: info, vm: vm.connections)
        case 4: SambaBinView(connection: connection, info: info, vm: vm.bin) { draft = SambaDraft(share: $0) }
        default:
            SambaSharesView(connection: connection, info: info, inventory: vm.inventory, machine: vm.section == 3,
                            vm: vm.section == 3 ? vm.backups : vm.resources, draft: $draft, acl: $acl) {
                initialUser = info.active.first ?? ""
                check = $0
            }.id(vm.section)
        }
    }
}
