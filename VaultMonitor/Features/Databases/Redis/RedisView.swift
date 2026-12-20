import SwiftUI

struct RedisView: View {
    let connection: SSHSession
    @Environment(Workspace.self) private var model
    @Bindable var vm: RedisViewModel
    @State private var selected: RedisKey?
    @State private var adding = false
    @State private var dumps = false
    @State private var permissions = false
    @State private var name = ""
    @State private var value = ""

    var body: some View {
        VStack(spacing: Spacing.control) {
            HStack {
                Picker("DB", selection: $vm.db) {
                    ForEach(Set([0] + Array((vm.keyspace.value ?? [:]).keys)).union([vm.db]).sorted(), id: \.self) { i in
                        Text("db\(i) · \(vm.keyspace.value?[i] ?? 0)").tag(i)
                    }
                }.frame(width: 145)
                Stepper("DB", value: $vm.db, in: 0...65535).labelsHidden()
                TextField(tr("Key pattern, e.g. cache:*"), text: $vm.pattern).formField().onSubmit { vm.search() }
                Button(tr("Search")) { vm.search() }.buttonStyle(ActionStyle())
                Button(adding ? tr("Cancel") : tr("New key")) { name = ""; value = ""; adding.toggle() }.buttonStyle(ActionStyle(primary: !adding))
            }
            if adding {
                HStack {
                    TextField(tr("Key"), text: $name).formField()
                    SecureField(tr("String value"), text: $value).formField()
                    Button(tr("Create")) {
                        model.propose { try Redis.change(vm.db, key: name, value: value) }
                        if model.pendingChange != nil { adding = false; name = ""; value = "" }
                    }.buttonStyle(ActionStyle(primary: true)).disabled(name.isEmpty || model.changing)
                }
            }
            if let stats = vm.memory.value {
                HStack(spacing: Spacing.row) {
                    Text(tr("Memory") + "  " + stats.size("used_memory")).fontWeight(.medium)
                    Text("RSS  " + stats.size("used_memory_rss"))
                    Text(tr("Peak") + "  " + stats.size("used_memory_peak"))
                    Text(tr("Memory limit") + "  " + (stats.values["maxmemory"] == 0 ? "∞" : stats.size("maxmemory")))
                    Spacer()
                    if let ratio = stats.values["mem_fragmentation_ratio"] { Text(tr("Fragmentation") + "  " + String(format: "%.2f×", ratio)) }
                }.lineLimit(1).monospacedDigit().padding(11).panel()
            } else if let error = vm.memory.error { Notice(text: error) }
            if let error = vm.meta.error { Notice(text: error) }
            if let error = vm.keyspace.error { Notice(text: error) }
            RecordList(rows: vm.page.value?.keys ?? [], error: vm.page.error, loading: vm.page.loading) { key in
                HStack(spacing: Spacing.row) {
                    Button { selected = key } label: {
                        HStack {
                            Image(systemName: "key").foregroundStyle(Palette.accent)
                            Text(verbatim: key.name).monospaced().lineLimit(1).truncationMode(.middle)
                            Spacer()
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    if let entry = vm.meta.value?[key.name] {
                        Text(entry.kind).foregroundStyle(Palette.accent).frame(width: 62)
                        Text("TTL · " + entry.expiry).frame(width: 160, alignment: .trailing)
                        Text(entry.bytes.map { Format.bytes(Double($0)) } ?? "—").frame(width: 82, alignment: .trailing).monospacedDigit()
                    }
                    IconButton("info.circle", tr("Details")) { selected = key }
                    IconButton("trash", tr("Delete")) { model.propose { try Redis.change(vm.db, key: key.name) } }.disabled(model.changing)
                }.padding(9)
            }
            .task(id: "\(vm.db)·\(vm.cursor)·\(model.refreshID)·\(vm.query)") {
                await vm.loadPage(on: connection, revision: model.refreshID)
            }
            HStack {
                IconButton("externaldrive", tr("Database dumps")) { dumps = true }.disabled(model.changing)
                IconButton("person.badge.key.fill", tr("Privileges")) { permissions = true }.disabled(model.changing)
                Text("SCAN · \(vm.page.value?.keys.count ?? 0)").foregroundStyle(Palette.muted)
                Spacer()
                Button(tr("Back")) { if vm.positions.count > 1 { vm.positions.removeLast() } }
                    .buttonStyle(ActionStyle()).disabled(vm.positions.count == 1 || vm.page.loading)
                Button(tr("Next")) { if let next = vm.page.value?.next, next != 0 { vm.positions.append(next) } }
                    .buttonStyle(ActionStyle()).disabled((vm.page.value?.next ?? 0) == 0 || vm.page.loading)
            }
        }
        .task(id: model.refreshID) {
            await vm.loadMemory(on: connection, revision: model.refreshID)
        }
        .onChange(of: vm.db) { adding = false; value = "" }
        .onChange(of: model.refreshID) { vm.positions = [0] }
        .task(id: model.refreshID) { await vm.loadDatabases(on: connection, revision: model.refreshID) }
        .sheet(isPresented: $dumps) { DatabaseDumps(target: DumpTarget(engine: .redis, target: String(vm.db)), connection: connection) }
        .sheet(isPresented: $permissions) { RedisAccessSheet(connection: connection) }
        .sheet(item: $selected) { key in RedisDetails(connection: connection, db: vm.db, key: key) }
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
