import SwiftUI

struct ComposeView: View {
    let connection: SSHSession
    let query: String
    @Environment(Workspace.self) private var model
    @Bindable var vm: ComposeViewModel
    @State private var adding = false
    @State private var creating = false

    var body: some View {
        VStack(spacing: Spacing.control) {
            if let project = vm.selected { details(project) }
            else {
                HStack {
                    Text(tr("Compose projects")).font(.headline)
                    Spacer()
                    Button(tr("Open project")) { adding = true }.buttonStyle(ActionStyle())
                    Button(tr("New project")) { creating = true }.buttonStyle(ActionStyle(primary: true))
                        .disabled(model.changing)
                }
                let rows = (vm.records.value ?? []).filter {
                    query.isEmpty || ($0.name + " " + $0.folder).localizedCaseInsensitiveContains(query)
                }
                RecordList(rows: rows, error: vm.records.error, loading: vm.records.loading) { project in
                    Button { select(project) } label: {
                        HStack(spacing: Spacing.control) {
                            Glyph(name: "shippingbox", size: 33)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(project.name).fontWeight(.semibold)
                                Text(project.folder).foregroundStyle(Palette.muted).truncationMode(.middle)
                            }
                            Spacer()
                            Text(project.status).monospacedDigit()
                            Image(systemName: "chevron.right").foregroundStyle(Palette.muted)
                        }.lineLimit(1).padding(Spacing.row).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }.task(id: model.refreshID) {
                    await vm.loadProjects(on: connection, revision: model.refreshID)
                }
            }
        }
        .sheet(isPresented: $creating) { ComposeCreator(connection: connection, projects: vm) }
        .alert(tr("Open project"), isPresented: $adding) {
            TextField(tr("Project name"), text: $vm.name)
            TextField("/srv/app/compose.yaml", text: $vm.path)
            Button(tr("Cancel"), role: .cancel) {}
            Button(tr("Open")) { select(ComposeProject(name: vm.name, files: [vm.path])) }.disabled(vm.path.isEmpty || vm.name.isEmpty)
        } message: { Text(tr("Use the existing project name and absolute path on the server.")) }
    }

    private func select(_ project: ComposeProject) {
        do { _ = try project.prefix; vm.selected = project; vm.services.reset() }
        catch { model.error = error.localizedDescription }
    }

    private func details(_ project: ComposeProject) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                IconButton("chevron.left", tr("Back")) { vm.selected = nil }
                Text(project.name).font(.headline)
                Spacer()
                if vm.busy || model.changing { ProgressView().controlSize(.small) }
                Button(tr("Test configuration")) { propose(.check, project) }.buttonStyle(ActionStyle())
                Button(".env") { vm.edit(FilePath.join(project.folder, ".env"), project, allowNew: true, on: connection, workspace: model) }.buttonStyle(ActionStyle())
            }
            VStack(alignment: .leading, spacing: Spacing.compact) {
                ForEach(project.files, id: \.self) { file in
                    HStack {
                        Text(file).monospaced().lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                        Spacer()
                        IconButton("square.and.pencil", tr("Edit")) { vm.edit(file, project, allowNew: false, on: connection, workspace: model) }
                    }
                }
            }.padding(Spacing.control).panel()
            HStack(spacing: 7) {
                Button(tr("Start / apply")) { propose(.up, project) }.buttonStyle(ActionStyle(primary: true))
                Button(tr("Stop")) { propose(.stop, project) }.buttonStyle(ActionStyle())
                Button(tr("Restart")) { propose(.restart, project) }.buttonStyle(ActionStyle())
                Button(tr("Pull images")) { propose(.pull, project) }.buttonStyle(ActionStyle())
                Button(tr("Update")) { propose(.update, project) }.buttonStyle(ActionStyle())
                Spacer()
                IconButton("doc.text", tr("Logs")) { logs(project, service: nil) }
            }
            let rows = (vm.services.value ?? []).filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }
                .map { Service(id: $0) }
            RecordList(rows: rows, error: vm.services.error, loading: vm.services.loading) { item in
                HStack {
                    Label(item.id, systemImage: "cube")
                    Spacer()
                    IconButton("doc.text", tr("Logs")) { logs(project, service: item.id) }
                    IconButton("arrow.down.circle", tr("Update")) { propose(.update, project, item.id) }
                    IconButton("play.fill", tr("Start")) { propose(.up, project, item.id) }
                    IconButton("stop.fill", tr("Stop")) { propose(.stop, project, item.id) }
                    IconButton("arrow.clockwise", tr("Restart")) { propose(.restart, project, item.id) }
                }.padding(9)
            }
        }.disabled(vm.busy || model.changing)
            .task(id: project.id + model.refreshID.uuidString) {
                await vm.loadServices(project, on: connection, revision: model.refreshID)
            }
    }

    private struct Service: Identifiable { let id: String }

    private func propose(_ action: ComposeProject.Action, _ project: ComposeProject, _ service: String? = nil) {
        model.propose { try project.change(action, service: service) }
    }
    private func logs(_ project: ComposeProject, service: String?) {
        do {
            _ = try project.change(.check, service: service)
            let command = try project.prefix + " logs --tail 200 --follow" + (service.map { " " + $0 } ?? "")
            model.newTab(title: service ?? project.name, command: command)
        } catch { model.error = error.localizedDescription }
    }
}
