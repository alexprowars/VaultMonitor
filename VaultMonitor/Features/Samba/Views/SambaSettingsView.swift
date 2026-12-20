import SwiftUI

struct SambaSettingsView: View {
    let connection: SSHSession
    @State var vm: SambaSettingsViewModel
    @Environment(Workspace.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var pending: RemoteChange?

    var body: some View {
        @Bindable var vm = vm
        VStack(alignment: .leading, spacing: Spacing.panel) {
            HStack {
                Label(tr("Samba server settings"), systemImage: "slider.horizontal.3").font(.dialogTitle)
                Spacer()
                Text(connection.server.name + " · [global]").foregroundStyle(Palette.muted)
            }
            PanelTabs(section: $vm.section, titles: ["SMB", "macOS", tr("File filters"), tr("Access")])
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.panel) {
                    switch vm.section {
                    case 1: mac
                    case 2: filters
                    case 3: access
                    default: protocols
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(2)
            }.frame(height: 336).disabled(!vm.editable)
            if let message = vm.issue ?? vm.warning { Notice(text: message) }
            HStack {
                Text(tr("Validate with testparm and reload smbd")).foregroundStyle(Palette.muted)
                Spacer()
                Button(tr("Cancel")) { dismiss() }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
                Button(tr("Review changes")) {
                    do { pending = try vm.change() } catch { vm.issue = error.localizedDescription }
                }.buttonStyle(ActionStyle(primary: true))
                    .disabled(vm.changes.isEmpty || vm.warning != nil || model.changing)
            }
        }
        .sheetBody(width: 650)
        .modifier(ConfirmSheetAction(action: $pending, connection: connection))
    }

    private var access: some View {
        @Bindable var vm = vm
        return VStack(alignment: .leading, spacing: Spacing.panel) {
            HStack {
                Text(tr("Users and groups")).font(.headline)
                Spacer()
                Toggle(tr("Allow all users"), isOn: $vm.unrestricted).toggleStyle(.checkbox)
            }
            HStack {
                Text("valid users =").font(.body.monospaced())
                TextField("@smbgroup", text: $vm.validUsers).formField().disabled(vm.unrestricted)
                SMBPrincipalMenu(info: vm.info) { name in vm.addPrincipal(name) }
            }
            Text(tr("Use spaces between names and @ before groups. A share with its own valid users list overrides this default."))
                .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            Divider()
            Text(tr("Editable shares inheriting this setting")).font(.headline)
            Text(vm.inheritedShares.isEmpty ? tr("None") : vm.inheritedShares.joined(separator: ", "))
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Text(tr("Other Samba rules and filesystem permissions still apply."))
                .foregroundStyle(Palette.muted)
        }
    }

    private var protocols: some View {
        @Bindable var vm = vm
        return VStack(alignment: .leading, spacing: Spacing.panel) {
            Text(tr("SMB versions and encryption")).font(.headline)
            Text(tr("Server-wide setting for all shares. Clients outside this range may be unable to reconnect."))
                .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 28) {
                dialect(tr("Minimum"), $vm.minimum)
                dialect(tr("Maximum"), $vm.maximum)
            }
            Divider()
            Picker(tr("SMB encryption"), selection: $vm.encryption) {
                Text(tr("Samba default")).tag("default")
                Text(tr("Off")).tag("off")
                Text(tr("When required")).tag("if_required")
                Text(tr("Prefer encryption")).tag("desired")
                Text(tr("Require encryption")).tag("required")
                if !SambaSettingsViewModel.encryptionModes.contains(vm.encryption) {
                    Text(vm.encryption).tag(vm.encryption)
                }
            }.frame(maxWidth: 430)
            Text("server smb encrypt = " + vm.encryption).font(.caption.monospaced()).foregroundStyle(Palette.muted)
            switch vm.encryption {
            case "required": Notice(text: tr("Clients without SMB 3 encryption will lose access."))
            case "off": Notice(text: tr("Encryption will be unavailable, including for shares that require it."))
            case "desired": Text(tr("Use encryption when the client supports it."))
            default: Text(tr("Encryption can be negotiated but is not required for every connection."))
            }
        }
    }

    private func dialect(_ label: String, _ value: Binding<String>) -> some View {
        Picker(label, selection: value) {
            if !SMBDialect.values.contains(value.wrappedValue) { Text(value.wrappedValue).tag(value.wrappedValue) }
            ForEach(SMBDialect.values, id: \.self) { Text($0).tag($0) }
        }
    }

    private var mac: some View {
        @Bindable var vm = vm
        return VStack(alignment: .leading, spacing: 14) {
            option(tr("Extended attributes"), "ea support", $vm.attributes)
            option(tr("Apple SMB extensions"), "fruit:aapl", $vm.apple)
            option(tr("Block AppleDouble files"), "fruit:veto_appledouble", $vm.appleDouble)
            Text(tr("These are server defaults. Shares can override extended attributes and AppleDouble blocking. The latter requires fruit:resource = file."))
                .font(.caption).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            if !vm.attributes { Notice(text: tr("Finder tags and alternate data streams may be unavailable.")) }
            if vm.apple && vm.missingFruit > 0 {
                Notice(text: tr("Shares without vfs_fruit can prevent Apple extensions on the first connection.") + " · " + String(vm.missingFruit))
            }
            if vm.appleDoubleConflict { Notice(text: tr("The ._* pattern still blocks AppleDouble files.")) }
        }
    }

    private func option(_ title: String, _ key: String, _ value: Binding<Bool>) -> some View {
        HStack {
            Toggle(title, isOn: value).toggleStyle(.checkbox)
            Spacer()
            Text(key).font(.caption.monospaced()).foregroundStyle(Palette.muted)
        }
    }

    private var filters: some View {
        @Bindable var vm = vm
        return VStack(alignment: .leading, spacing: Spacing.row) {
            Text(tr("Veto patterns block access to matching names over SMB. Use * and ? as wildcards."))
                .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            HStack {
                TextField("/.DS_Store/*.tmp/", text: $vm.input).formField()
                    .onSubmit { vm.addPatterns() }.onChange(of: vm.input) { vm.issue = nil }
                Button(tr("Add")) { vm.addPatterns() }.buttonStyle(ActionStyle()).disabled(vm.input.isEmpty)
                Menu(tr("Presets")) {
                    ForEach(vm.remainingPresets, id: \.self) { item in
                        Button(item) { vm.patterns.append(item) }
                    }
                }.fixedSize().disabled(vm.remainingPresets.isEmpty)
            }
            if vm.patterns.isEmpty {
                Text(tr("No veto patterns")).foregroundStyle(Palette.muted).padding(.vertical, 8)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 165), spacing: 8)], spacing: 7) {
                    ForEach(Array(vm.patterns.enumerated()), id: \.offset) { i, item in
                        HStack(spacing: 5) {
                            Text(verbatim: item).lineLimit(1).help(item)
                            Spacer()
                            IconButton("xmark", tr("Remove")) { vm.patterns.remove(at: i) }
                        }.padding(.vertical, 5).padding(.horizontal, 9).panel(Palette.field, radius: 7)
                    }
                }
            }
            Divider()
            option(tr("Delete vetoed files with their parent folder"), "delete veto files", $vm.deleteVeto)
            if vm.deleteVeto {
                Text(tr("Deleting a parent folder can also remove files inside vetoed directories."))
                    .font(.caption).foregroundStyle(Palette.amber).fixedSize(horizontal: false, vertical: true)
            }
            if vm.appleDoubleConflict { Notice(text: tr("The ._* pattern still blocks AppleDouble files.")) }
        }
    }
}
