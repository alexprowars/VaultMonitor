import SwiftUI

struct RedisView: View {
    let connection: SSHSession
    @Environment(Workspace.self) private var model
    @Bindable var vm: RedisViewModel
    @State private var selected: RedisKey?
    @State private var dumps = false
    @State private var permissions = false
    @State private var pending: RemoteChange?
    @State private var problem: Redis.Issue?
    @Binding var value: String
    @State private var navigation = DraftNavigation()
    private var dirty: Bool { vm.hasDraft || !value.isEmpty }

    var body: some View {
        let database = navigation.selection($vm.db, dirty: dirty)
        VStack(spacing: Spacing.control) {
            HStack {
                Picker("DB", selection: database) {
                    ForEach(Set([0] + Array((vm.keyspace.value ?? [:]).keys)).union([vm.db]).sorted(), id: \.self) { i in
                        Text(vm.keyspace.value == nil ? "db\(i)" : "db\(i) · \(vm.keyspace.value?[i] ?? 0)").tag(i)
                    }
                }.fittedPicker(maxWidth: 145).disabled(vm.waitingForService)
                Stepper("DB", value: database, in: 0...65535).labelsHidden().disabled(vm.waitingForService)
                TextField(tr("Key pattern, e.g. cache:*"), text: $vm.pattern).formField().onSubmit { vm.search() }
                    .disabled(vm.waitingForService)
                Button(tr("Search")) { vm.search() }.buttonStyle(ActionStyle()).disabled(vm.waitingForService)
                if vm.adding {
                    DraftCancel(dirty: dirty, onCancel: clearDraft)
                } else {
                    CreateButton(tr("New key")) { vm.adding = true }.disabled(vm.page.error != nil)
                }
            }.disabled(vm.adding && model.changing)
            if vm.adding { createForm }
            if let message = vm.page.error {
                DatabaseFailureView(monitor: vm, connection: connection, message: message)
            } else {
                browser
            }
        }
        .task(id: "\(vm.db)·\(vm.cursor)·\(model.refreshID)·\(vm.reconnect)·\(Localization.shared.selection.resolved.id)·\(vm.query)") {
            await vm.monitorListing(on: connection, revision: model.refreshID)
        }
        .onChange(of: vm.memory.error) { vm.checkConnectionAfterInfoError() }
        .confirmDiscard(navigation)
        .onChange(of: vm.db) { clearDraft() }
        .onDisappear {
            if !value.isEmpty { vm.reenterValue = true }
            value = ""
            pending = nil
        }
        .onChange(of: model.refreshID) { vm.positions = [0] }
        .sheet(isPresented: $dumps) { DatabaseDumps(target: DumpTarget(engine: .redis, target: String(vm.db)), connection: connection) }
        .sheet(isPresented: $permissions) { RedisAccessSheet(connection: connection) }
        .sheet(item: $selected) { key in RedisDetails(connection: connection, db: vm.db, key: key) }
    }

    private var browser: some View {
        VStack(spacing: Spacing.control) {
            if let stats = vm.memory.value, vm.memory.error == nil {
                HStack(spacing: Spacing.row) {
                    Text(tr("Memory") + "  " + stats.size("used_memory")).fontWeight(.medium)
                    Text("RSS  " + stats.size("used_memory_rss"))
                    Text(tr("Peak") + "  " + stats.size("used_memory_peak"))
                    Text(tr("Memory limit") + "  " + (stats.values["maxmemory"] == 0 ? "∞" : stats.size("maxmemory")))
                    Spacer()
                    if let ratio = stats.values["mem_fragmentation_ratio"] { Text(tr("Fragmentation") + "  " + String(format: "%.2f×", ratio)) }
                }.lineLimit(1).monospacedDigit().padding(11).panel()
            }
            if let error = vm.memory.error ?? vm.keyspace.error {
                Notice(text: error.contains("NOPERM") ? tr("Redis denied INFO access. Keys are still available.") : error)
            }
            if let error = vm.meta.error { Notice(text: error) }
            let grid = RecordGrid(columns: [
                .init(tr("Key"), weight: 58, minimum: 130),
                .init(tr("Type"), weight: 11, minimum: 74),
                .init("TTL", weight: 20, minimum: 116, numeric: true),
                .init(tr("Size"), weight: 11, minimum: 84, numeric: true)
            ], actionsWidth: 60)
            RecordList(rows: vm.page.value?.keys ?? [], error: vm.page.error, loading: vm.page.loading,
                       filtered: !vm.query.isEmpty, header: { grid.header }) { key in
                let entry = vm.meta.value?[key.name]
                grid.row(open: { selected = key }) {
                    HStack(spacing: Spacing.small) {
                        Glyph(name: "key")
                        Text(verbatim: key.name).font(.codeText).truncationMode(.middle).help(key.name)
                    }
                    Text(entry?.kind ?? "—").foregroundStyle(Palette.accent)
                    Text(entry?.expiry ?? "—")
                    Text(entry?.bytes.map { Format.bytes(Double($0)) } ?? "—")
                } commands: {
                    HStack(spacing: Spacing.tight) {
                        IconButton("info.circle", tr("Details"), subject: key.name) { selected = key }
                        IconButton("trash", tr("Delete"), subject: key.name) {
                            model.propose { try vm.remove(key) }
                        }.disabled(model.changing)
                    }
                }.recordInsets()
            }
            HStack {
                IconButton("externaldrive", tr("Database dumps")) { dumps = true }.disabled(model.changing)
                IconButton("person.badge.key.fill", tr("Privileges")) { permissions = true }.disabled(model.changing)
                if vm.page.value != nil { StateLabel(.init(tr("Connected"), .active)).font(.detailLabel) }
                Text("SCAN · \(vm.page.value?.keys.count ?? 0)").foregroundStyle(Palette.muted)
                Spacer()
                Button(tr("Back")) { if vm.positions.count > 1 { vm.positions.removeLast() } }
                    .buttonStyle(ActionStyle()).disabled(vm.positions.count == 1 || vm.page.loading)
                Button(tr("Next")) { if let next = vm.page.value?.next, next != 0 { vm.positions.append(next) } }
                    .buttonStyle(ActionStyle()).disabled((vm.page.value?.next ?? 0) == 0 || vm.page.loading)
            }
        }
        .task(id: vm.page.value == nil ? nil : model.refreshID) {
            if vm.page.value != nil { await vm.loadMemory(on: connection, revision: model.refreshID) }
        }
        .task(id: vm.page.value == nil ? nil : model.refreshID) {
            if vm.page.value != nil { await vm.loadDatabases(on: connection, revision: model.refreshID) }
        }
    }

    private func clearDraft() {
        vm.clearDraft()
        value = ""
        problem = nil
    }

    private var createForm: some View {
        InlineForm(title: tr("New key"), message: problem?.message) {
            HStack(alignment: .fieldCenter, spacing: Spacing.control) {
                Field(label: tr("Key"), required: true) {
                    TextField(tr("Key"), text: $vm.name).formField().formTarget(.key, problem)
                }
                Field(label: tr("String value")) { SecureField(tr("String value"), text: $value).formField() }
                CreateButton(tr("Create")) {
                    do {
                        pending = try Redis.change(vm.db, key: vm.name, value: value)
                        problem = nil
                        vm.reenterValue = !value.isEmpty
                        value = ""
                    } catch let invalid as Redis.Issue { problem = invalid }
                    catch { model.error = error.localizedDescription }
                }.fieldControl().disabled(vm.page.error != nil || model.changing || (vm.reenterValue && value.isEmpty))
            }
            if vm.reenterValue && value.isEmpty && pending == nil {
                HStack {
                    Text(tr("Re-enter the value to retry.")).font(.detailText).foregroundStyle(Palette.muted)
                    Button(tr("Use an empty value")) { vm.reenterValue = false }.buttonStyle(.link)
                }
            }
        }
        .onChange(of: vm.name) {
            problem = problem?.rechecked { try Redis.checkKey(vm.name) }
        }
        .modifier(ConfirmSheetAction(action: $pending, connection: connection, dismissOnSuccess: false) { _ in clearDraft() })
    }
}

private struct RedisDetails: View {
    let connection: SSHSession
    let db: Int
    let key: RedisKey
    @Environment(\.dismiss) private var dismiss
    @State private var vm = RedisDetailsViewModel()

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.row) {
            Text("Redis · db\(db)").font(.dialogTitle)
            Text(verbatim: key.name).monospaced().lineLimit(3).textSelection(.enabled)
            LabeledContent(tr("Type"), value: vm.type)
            LabeledContent("TTL", value: vm.ttl)
            if let bytes = vm.bytes { LabeledContent(tr("Memory"), value: Format.bytes(bytes)) }
            if let error = vm.error { Notice(text: error) }
            if vm.type == "string" {
                LabeledContent(tr("Size"), value: Format.bytes(Double(vm.length)))
                if vm.reveal, let value = vm.value {
                    ScrollView { Text(verbatim: value).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                        .frame(maxHeight: 180).padding(Spacing.control).panel()
                }
                Button(vm.reveal ? tr("Hide value") : tr("Show value")) { vm.reveal.toggle(); vm.value = nil }
                    .buttonStyle(ActionStyle()).disabled(vm.length > 65536)
            }
            HStack { Spacer(); Button(tr("Done")) { dismiss() }.buttonStyle(ActionStyle(primary: true)).keyboardShortcut(.cancelAction) }
        }.sheetBody(width: 485)
        .task { await vm.describe(key, db: db, on: connection) }
        .task(id: vm.reveal) { await vm.loadValue(key, db: db, on: connection) }
    }
}
