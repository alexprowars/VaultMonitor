import SwiftUI
import AppKit

struct ComposeCreator: View {
    let connection: SSHSession
    let projects: ComposeViewModel
    @State private var vm = ComposeCreatorModel()
    @Environment(Workspace.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var vm = vm
        VStack(alignment: .leading, spacing: Spacing.panel) {
            Label(tr("New Compose project"), systemImage: "square.stack.3d.up").font(.dialogTitle)
            HStack(spacing: Spacing.row) {
                Field(label: tr("Project name")) {
                    TextField("my-app", text: $vm.name).formField()
                }.frame(width: 162)
                Field(label: tr("Directory on server")) {
                    TextField("/srv/" + (vm.name.isEmpty ? "my-app" : vm.name), text: $vm.directory).formField()
                }
            }
            PanelTabs(section: $vm.source, titles: ["Nginx", "Redis", tr("File on Mac")])
            if vm.source == 2 {
                HStack {
                    Button(tr("Choose file…")) { Task { await choose() } }.buttonStyle(ActionStyle())
                    Text(vm.filename).lineLimit(1).truncationMode(.middle)
                }
                Text(tr("Only this YAML file is copied. Place any referenced files on the server first."))
                    .foregroundStyle(Palette.muted)
            } else {
                Text(verbatim: vm.source == 0 ? ComposeCreatorModel.web : ComposeCreatorModel.cache)
                    .font(.codeText).frame(maxWidth: .infinity, alignment: .leading).padding(Spacing.row).panel()
            }
            Text(connection.server.name + " · " + FilePath.join(vm.name.isEmpty && vm.directory.isEmpty ? "/srv/my-app" : vm.destination, "compose.yaml"))
                .font(.codeText).lineLimit(1).truncationMode(.middle)
            Text(tr("Review and validate the file before saving. Existing files are never replaced. Start the project separately."))
                .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            if let error = vm.error { Notice(text: error) }
            HStack {
                Button(tr("Cancel")) { dismiss() }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
                Spacer()
                Button(tr("Open editor")) {
                    do { vm.editor = try vm.makeDraft(existing: projects.records.value ?? []) }
                    catch { vm.error = error.localizedDescription }
                }.buttonStyle(ActionStyle(primary: true)).disabled(vm.name.isEmpty || (vm.source == 2 && vm.imported.isEmpty))
            }
        }
        .sheetBody(width: 570)
        .sheet(item: $vm.editor) { draft in
            DocumentEditor(edit: draft, connection: connection) {
                guard model.session === connection, case .compose(let project) = draft.check else { return }
                projects.services.reset()
                projects.selected = project
                model.refreshID = UUID()
                vm.editor = nil
                dismiss()
            }
        }
    }

    private func choose() async {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if await panel.begin() == .OK, let url = panel.url { vm.load(url) }
    }
}
