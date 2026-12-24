import SwiftUI

struct MySQLSettingsSheet: View {
    let connection: SSHSession
    @Environment(Workspace.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var draft: MySQLSettingsDraft?
    @State private var pending: RemoteChange?
    @State private var error: String?
    @State private var saved = false
    @State private var retry = 0

    var body: some View {
        let server = draft?.source
        let readOnly = connection.profile.readOnly
        let changes = Result { try draft?.changes() ?? [:] }
        let issue: String? = if case .failure(let failure) = changes { failure.localizedDescription } else { nil }
        let dirty = (try? changes.get().isEmpty) != true
        EditorSheet(title: server.map { tr("\($0.kind.title) settings") } ?? tr("Server settings"),
                    symbol: "cylinder", context: [connection.server.name, server?.version].compactMap { $0 }.joined(separator: " · "),
                    width: LayoutMetrics.formWidth, height: saved ? 292 : LayoutMetrics.editorHeight,
                    dirty: !saved && dirty, readOnly: saved || readOnly, message: error ?? issue) {
            if let draft {
                if saved {
                    Label(tr("Configuration saved"), systemImage: "checkmark.circle").font(.groupHeading)
                    Text(draft.source.path).font(.codeDetail).textSelection(.enabled)
                    Text(tr("Restart the database service separately to apply the saved configuration."))
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    MySQLSettingsFields(draft: draft).font(.fieldText).disabled(readOnly)
                    if readOnly { Text(tr("This connection is read only.")).foregroundStyle(Palette.muted) }
                }
            } else if error == nil {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity)
            }
        } actions: {
            if let draft, !readOnly {
                Button(saved ? tr("Restart") : tr("Save")) {
                    do { pending = try saved ? draft.source.restart() : draft.save() }
                    catch { self.error = error.localizedDescription }
                }.buttonStyle(ActionStyle(primary: !saved))
                    .disabled(model.changing || (!saved && (!dirty || issue != nil)))
            } else if error != nil {
                Button(tr("Retry")) { retry += 1 }.buttonStyle(ActionStyle())
            }
        }
        .modifier(ConfirmSheetAction(action: $pending, connection: connection, dismissOnSuccess: false) { _ in
            if saved { dismiss() } else { saved = true }
        })
        .task(id: retry) {
            error = nil
            do {
                let info = try await ConfigRequest(action: "mysqlSettings").read(MySQLSettings.self, on: connection)
                try Task.checkCancellation()
                draft = try MySQLSettingsDraft(info)
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }
}

struct MySQLSettingsFields: View {
    @Bindable var draft: MySQLSettingsDraft

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Spacing.row) {
                Field(label: tr("Character set")) {
                    FieldMenu(label: tr("Character set"), selection: $draft.charset,
                              values: draft.source.collations.keys.sorted()) { $0 }
                }.frame(width: 174)
                Field(label: tr("Collation")) {
                    FieldMenu(label: tr("Collation"), selection: $draft.collation,
                              values: draft.source.collations[draft.charset] ?? []) { $0 }
                }
            }.padding(.vertical, Spacing.compact)
            Hairline()
            SettingsRow {
                SettingsLabel(title: tr("SQL mode"), detail: "sql_mode")
            } control: {
                FieldMenu(label: tr("SQL mode"), selection: $draft.mode, values: MySQLMode.allCases) { $0.title }
                    .frame(width: 210)
            }
            if draft.mode == .custom {
                LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)],
                          spacing: Spacing.small) {
                    ForEach(draft.availableModes, id: \.self) { mode in
                        Toggle(mode, isOn: Binding(get: { draft.modes.contains(mode) }, set: { enabled in
                            if enabled { draft.modes.insert(mode) } else { draft.modes.remove(mode) }
                        })).toggleStyle(.checkbox).font(.codeDetail)
                    }
                }.padding(.bottom, Spacing.compact)
            }
            Hairline()
            SettingsToggle(title: tr("Separate file for each table"), detail: "innodb_file_per_table", isOn: $draft.perTable)
        }.padding(.horizontal, Spacing.row).panel()
        VStack(spacing: 0) {
            number(tr("InnoDB buffer pool"), "innodb_buffer_pool_size", $draft.bufferGiB, unit: tr("GiB"))
            Hairline()
            number(tr("Temporary table limit"), "tmp_table_size", $draft.tempMiB, unit: tr("MiB"))
            Hairline()
            number(tr("Maximum connections"), "max_connections", $draft.connections)
            Hairline()
            SettingsToggle(title: tr("Slow query log"), detail: "slow_query_log", isOn: $draft.slowLog)
            if draft.slowLog {
                Hairline()
                number(tr("Log threshold"), "long_query_time", $draft.seconds, unit: tr("sec"))
            }
        }.padding(.horizontal, Spacing.row).panel()
    }

    private func number(_ title: String, _ key: String, _ text: Binding<String>, unit: String? = nil) -> some View {
        SettingsRow {
            SettingsLabel(title: title, detail: key)
        } control: {
            HStack(spacing: Spacing.small) {
                TextField(title, text: text).multilineTextAlignment(.trailing)
                    .monospacedDigit().accessibilityLabel(title)
                if let unit { Text(unit).font(.detailText).foregroundStyle(Palette.muted) }
            }.formField().frame(width: 124)
        }
    }
}
