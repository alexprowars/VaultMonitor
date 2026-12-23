import SwiftUI

struct FPMEditor: View {
    let connection: SSHSession
    @Bindable var vm: FPMEditorViewModel
    @Environment(Workspace.self) private var model
    @State private var pending: RemoteChange?
    @State private var problem: FormIssue<String>?
    @State private var original: [String: String]?

    private var dirty: Bool {
        if vm.source != nil { return !vm.changes.isEmpty }
        return !vm.name.isEmpty || original.map { $0 != vm.changes } == true
    }

    private func tab(_ key: String) -> Int {
        if key.hasPrefix("pm") || key == "catch_workers_output" { return 1 }
        if key.hasPrefix("php_admin_value") || key == "request_terminate_timeout" || key == "chdir" { return 2 }
        return 0
    }

    var body: some View {
        let invalid = vm.validation
        let titles = [tr("Connection"), tr("Processes"), tr("PHP limits")]
        let target = invalid.map { tab($0.target) }
        EditorSheet(title: vm.source == nil ? tr("New pool") : tr("Pool settings"), symbol: "square.stack.3d.up",
                    context: connection.server.name + " · PHP " + vm.inventory.version + " · " + vm.inventory.folder + vm.file,
                    dirty: dirty, message: vm.issue ?? invalid?.message, reveal: invalid == nil ? nil : {
                        vm.issue = nil
                        if let target { vm.section = target }
                        problem = invalid
                    }) {
            PanelTabs(selection: $vm.section, values: Array(titles.indices)) { (target == $0 ? "⚠ " : "") + titles[$0] }
            switch vm.section {
            case 1: processes
            case 2: limits
            default: endpoint
            }
        } actions: {
            Text("php-fpm\(vm.inventory.version) -t").font(.codeDetail).foregroundStyle(Palette.muted)
            Button(tr("Review changes")) {
                do { pending = try vm.change() } catch { vm.issue = error.localizedDescription }
            }.buttonStyle(ActionStyle(primary: true)).disabled(invalid != nil || !dirty || model.changing)
        }
        .onAppear { if original == nil { original = vm.changes } }
        .onChange(of: vm.changes) { problem = nil; vm.issue = nil }
        .onChange(of: vm.name) { problem = nil; vm.issue = nil }
        .modifier(ConfirmSheetAction(action: $pending, connection: connection))
    }

    private func binding(_ key: String) -> Binding<String> {
        Binding(get: { vm.values[key] ?? "" }, set: { vm.values[key] = $0; vm.issue = nil })
    }

    private func input(_ key: String, _ hint: String, label: String? = nil) -> some View {
        Field(label: label ?? key) {
            TextField(hint, text: binding(key)).formField().help(key).formTarget(key, problem)
        }
    }

    private func account(_ key: String, _ label: String, users: Bool) -> some View {
        Field(label: label) {
            HStack(spacing: Spacing.tight) {
                TextField("www-data", text: binding(key)).formField().help(key).formTarget(key, problem)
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
                TextField("example", text: $vm.name).formField().formTarget("name", problem).disabled(vm.source != nil)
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
                TextField(vm.tcp ? "127.0.0.1:9000" : vm.defaultSocket, text: $vm.address).formField().formTarget("listen", problem)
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
