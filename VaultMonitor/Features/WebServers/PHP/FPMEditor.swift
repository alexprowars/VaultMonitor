import SwiftUI

struct FPMEditor: View {
    let connection: SSHSession
    @Bindable var vm: FPMEditorViewModel
    @Environment(Workspace.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var pending: RemoteChange?
    @State private var discard = false

    private var dirty: Bool { vm.source == nil ? !vm.name.isEmpty : !vm.changes.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.panel) {
            HStack {
                Label(vm.source == nil ? tr("New pool") : tr("Pool settings"), systemImage: "square.stack.3d.up")
                    .font(.dialogTitle)
                Spacer()
                Text(connection.server.name + " · PHP " + vm.inventory.version).foregroundStyle(Palette.muted)
            }
            Text(vm.inventory.folder + vm.file).font(.caption.monospaced()).foregroundStyle(Palette.muted)
                .textSelection(.enabled).lineLimit(1).truncationMode(.middle)
            PanelTabs(section: $vm.section, titles: [tr("Connection"), tr("Processes"), tr("PHP limits")])
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.panel) {
                    switch vm.section {
                    case 1: processes
                    case 2: limits
                    default: endpoint
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(2)
            }.frame(height: 307)
            if let message = vm.issue ?? vm.warning, !vm.name.isEmpty { Notice(text: message) }
            HStack {
                Text("php-fpm\(vm.inventory.version) -t").font(.caption.monospaced()).foregroundStyle(Palette.muted)
                Spacer()
                Button(tr("Cancel")) { if dirty { discard = true } else { dismiss() } }
                    .buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
                Button(tr("Review changes")) {
                    do { pending = try vm.change() } catch { vm.issue = error.localizedDescription }
                }.buttonStyle(ActionStyle(primary: true))
                    .disabled(vm.warning != nil || !dirty || model.changing)
            }
        }
        .sheetBody(width: 684)
        .interactiveDismissDisabled(dirty)
        .alert(tr("Discard changes?"), isPresented: $discard) {
            Button(tr("Cancel"), role: .cancel) {}
            Button(tr("Discard"), role: .destructive) { dismiss() }
        }
        .modifier(ConfirmSheetAction(action: $pending, connection: connection))
    }

    private func binding(_ key: String) -> Binding<String> {
        Binding(get: { vm.values[key] ?? "" }, set: { vm.values[key] = $0; vm.issue = nil })
    }

    private func input(_ key: String, _ hint: String, label: String? = nil) -> some View {
        Field(label: label ?? key) {
            TextField(hint, text: binding(key)).formField().help(key)
        }
    }

    private func account(_ key: String, _ label: String, users: Bool) -> some View {
        Field(label: label) {
            HStack(spacing: Spacing.tight) {
                TextField("www-data", text: binding(key)).formField().help(key)
                Menu {
                    ForEach(users ? vm.inventory.users : vm.inventory.groups, id: \.self) { value in
                        Button(value) { vm.values[key] = value }
                    }
                } label: { Image(systemName: users ? "person" : "person.2") }
                .fixedSize().help(label)
            }
        }
    }

    @ViewBuilder private var endpoint: some View {
        HStack(spacing: Spacing.panel) {
            Field(label: tr("Pool name")) {
                TextField("example", text: $vm.name).formField().disabled(vm.source != nil)
            }
            account("user", tr("User"), users: true)
            account("group", tr("Group"), users: false)
        }
        Divider()
        HStack(alignment: .bottom, spacing: Spacing.panel) {
            Picker("listen", selection: $vm.tcp) {
                Text(tr("Unix socket")).tag(false)
                Text("TCP").tag(true)
            }.labelsHidden().pickerStyle(.segmented).fixedSize().frame(height: LayoutMetrics.fieldHeight)
            Field(label: "listen") {
                TextField(vm.tcp ? "127.0.0.1:9000" : vm.defaultSocket, text: $vm.address).formField()
            }
        }
        if vm.tcp {
            input("listen.allowed_clients", "127.0.0.1,::1", label: tr("Allowed client IP addresses"))
            Text(tr("Use a loopback address for a web server on the same host. A blank client list permits any address."))
                .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        } else {
            HStack(spacing: Spacing.panel) {
                account("listen.owner", tr("Socket owner"), users: true)
                account("listen.group", tr("Socket group"), users: false)
                input("listen.mode", "0660", label: tr("Socket permissions"))
            }
            Text(tr("The web server must use the same socket path and have permission to connect."))
                .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var processes: some View {
        HStack(spacing: Spacing.panel) {
            Picker(tr("Process manager"), selection: $vm.mode) {
                if !["dynamic", "static", "ondemand"].contains(vm.mode) { Text(vm.mode).tag(vm.mode) }
                ForEach(["dynamic", "static", "ondemand"], id: \.self) { Text($0).tag($0) }
            }.fixedSize()
            Spacer()
        }
        HStack(spacing: Spacing.panel) {
            input("pm.max_children", "5")
            input("pm.max_requests", "0")
        }
        if vm.mode == "dynamic" {
            HStack(spacing: Spacing.panel) {
                input("pm.start_servers", "2")
                input("pm.min_spare_servers", "1")
                input("pm.max_spare_servers", "3")
            }
        } else if vm.mode == "ondemand" {
            input("pm.process_idle_timeout", "10s")
        }
        Text(tr("pm.max_children limits simultaneous requests. With static it sets the fixed worker count. Set pm.max_requests to 0 to disable recycling by request count."))
            .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        Picker(tr("Capture worker output"), selection: binding("catch_workers_output")) {
            Text(tr("Default")).tag("")
            Text(tr("Yes")).tag("yes")
            Text(tr("No")).tag("no")
            if let value = vm.values["catch_workers_output"], !["", "yes", "no"].contains(value) {
                Text(value).tag(value)
            }
        }.fixedSize().help("catch_workers_output")
    }

    @ViewBuilder private var limits: some View {
        HStack(spacing: Spacing.panel) {
            input("php_admin_value[memory_limit]", "128M", label: "memory_limit")
            input("php_admin_value[max_execution_time]", "30", label: "max_execution_time")
        }
        HStack(spacing: Spacing.panel) {
            input("php_admin_value[upload_max_filesize]", "2M", label: "upload_max_filesize")
            input("php_admin_value[post_max_size]", "8M", label: "post_max_size")
        }
        HStack(spacing: Spacing.panel) {
            input("request_terminate_timeout", "0")
            input("chdir", "/srv/www", label: tr("Working directory"))
        }
        Text(tr("PHP limits use php_admin_value for this pool. Clear a field to remove that override. Sizes accept K, M or G. Execution time is in seconds."))
            .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
    }
}
