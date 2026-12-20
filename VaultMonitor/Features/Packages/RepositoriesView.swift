import SwiftUI

struct RepositoriesView: View {
    let connection: SSHSession
    @Environment(\.dismiss) private var dismiss
    @State private var items = Feed<[RepositoryEntry]>()
    @State private var selected: RepositoryEntry?
    @State private var creating = false
    @State private var query = ""
    @State private var name = ""
    @State private var source = ""
    @State private var issue: String?
    @State private var pending: RemoteChange?
    private var editing: Bool { creating || selected != nil }

    var body: some View {
        VStack(alignment:.leading,spacing:13) {
            HStack {
                Label(tr("APT repositories"),systemImage:"shippingbox").font(.dialogTitle)
                Spacer()
                if !editing {
                    SearchBox(query:$query,hint:tr("Search")).frame(maxWidth:195)
                    Button(tr("Add repository")) {
                        creating = true
                        name = ""
                        source = "Types: deb\nURIs: https://\nSuites: \nComponents: main\nSigned-By: /etc/apt/keyrings/\nEnabled: no"
                    }.buttonStyle(ActionStyle(primary:true))
                }
            }.frame(minHeight: LayoutMetrics.buttonHeight)
            if editing {
                if creating {
                    TextField("example.sources", text:$name).formField()
                } else if let selected { Text(selected.path).foregroundStyle(Palette.muted) }
                TextEditor(text:$source).font(.codeText)
                    .scrollContentBackground(.hidden).padding(Spacing.control).panel(Palette.field)
                Text(tr("One deb822 stanza or one deb line. Use a keyring already installed on the server."))
                    .foregroundStyle(Palette.muted)
            } else {
                let rows = (items.value ?? []).filter { query.isEmpty || ($0.path + $0.summary).localizedCaseInsensitiveContains(query) }
                RecordList(rows:rows,error:items.error,loading:items.loading) { entry in
                    HStack(spacing: Spacing.control) {
                        VStack(alignment:.leading,spacing:5) {
                            Text(entry.name + " · \(entry.line+1)").fontWeight(.semibold)
                            Text(entry.summary).lineLimit(2).foregroundStyle(Palette.muted).textSelection(.enabled)
                        }
                        Spacer()
                        Button { prepare(entry,"toggle") } label: {
                            StateLabel(text:entry.enabled ? tr("Enabled") : tr("Disabled"),color:entry.enabled ? Palette.green : Palette.muted)
                        }.buttonStyle(ActionStyle()).help(entry.enabled ? tr("Disable repository") : tr("Enable repository"))
                        IconButton("pencil", tr("Edit repository")) { selected = entry; source = entry.text }
                        IconButton("trash",tr("Remove repository")) { prepare(entry,"delete") }
                    }.padding(Spacing.row).disabled(entry.locked == true)
                        .help(entry.locked == true ? tr("Source URL contains credentials. Edit it directly on the server.") : entry.path)
                }
                Text(tr("Select the status to enable or disable a source. Changes are checked with apt-cache before saving."))
                    .foregroundStyle(Palette.muted)
            }
            if let issue { Notice(text:issue) }
            HStack {
                Spacer()
                Button(editing ? tr("Back") : tr("Close")) {
                    if editing { creating = false; selected = nil; issue = nil }
                    else { dismiss() }
                }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
                if editing {
                    Button(tr("Save")) {
                        let entry = selected ?? RepositoryEntry(path:name,revision:"",text:"",line:0,enabled:false)
                        prepare(entry,creating ? "create" : "edit",source)
                    }.buttonStyle(ActionStyle(primary:true)).disabled(source.isEmpty || (creating && name.isEmpty))
                }
            }
        }.frame(height:425).sheetBody(width:704)
            .modifier(ConfirmSheetAction(action:$pending,connection:connection))
            .task { await items.loadRepositories(on: connection) }
    }
    private func prepare(_ entry:RepositoryEntry,_ operation:String,_ body:String = "") {
        do { pending = try entry.change(operation,body:body) }
        catch { issue = error.localizedDescription }
    }
}
