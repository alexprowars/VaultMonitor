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
                    Text(tr("Compose projects")).font(.groupHeading)
                    Spacer()
                    Button(tr("Open project")) { adding = true }.buttonStyle(ActionStyle())
                    Button(tr("New project")) { creating = true }.buttonStyle(ActionStyle(primary: true))
                        .disabled(model.changing)
                }
                let rows = (vm.records.value ?? []).filter {
                    query.isEmpty || ($0.name + " " + $0.folder).localizedCaseInsensitiveContains(query)
                }
                let grid = RecordGrid(columns: [
                    .init(tr("Project"), weight: 72, minimum: 144),
                    .init(tr("Status"), weight: 28, minimum: 114)
                ], actionsWidth: 12)
                RecordList(rows: rows, error: vm.records.error, loading: vm.records.loading,
                           filtered: !query.isEmpty, header: { grid.header }) { project in
                    Button { select(project) } label: {
                        grid.row {
                            HStack(spacing: Spacing.small) {
                                Glyph(name: "shippingbox")
                                VStack(alignment: .leading, spacing: Spacing.tight) {
                                    Text(project.name).font(.rowTitle).help(project.name)
                                    Text(project.folder).font(.detailText).foregroundStyle(Palette.muted)
                                        .truncationMode(.middle).help(project.folder)
                                }
                            }
                            Text(project.status).help(project.status)
                        } commands: {
                            Image(systemName: "chevron.right").font(.detailLabel).foregroundStyle(Palette.muted)
                        }.recordInsets(.detail).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }.task(id: model.refreshID) {
                    await vm.loadProjects(on: connection, revision: model.refreshID)
                }
            }
        }
        .sheet(isPresented: $creating) { ComposeCreator(connection: connection, projects: vm) }
        .sheet(isPresented: $adding) {
            OpenComposeProject(server: connection.server.name, vm: vm, name: vm.name, path: vm.path)
        }
    }

    private func select(_ project: ComposeProject) {
        do { _ = try project.prefix; vm.selected = project; vm.services.reset() }
        catch { model.error = error.localizedDescription }
    }

    private struct OpenComposeProject: View {
        let server: String
        let vm: ComposeViewModel
        @State var name: String
        @State var path: String
        @State private var error: String?
        @Environment(\.dismiss) private var dismiss

        var body: some View {
            EditorSheet(title: tr("Open project"), symbol: "square.stack.3d.up", context: server,
                        width: LayoutMetrics.promptWidth, height: 386, dirty: name != vm.name || path != vm.path,
                        message: error) {
                Field(label: tr("Project name")) { TextField("app", text: $name).formField() }
                Field(label: tr("Path")) { TextField("/srv/app/compose.yaml", text: $path).formField() }
                Text(tr("Use the existing project name and absolute path on the server.")).foregroundStyle(Palette.muted)
            } actions: {
                Button(tr("Open")) {
                    let project = ComposeProject(name: name, files: [path])
                    do {
                        _ = try project.prefix
                        vm.name = name
                        vm.path = path
                        vm.selected = project
                        vm.services.reset()
                        dismiss()
                    } catch { self.error = error.localizedDescription }
                }.buttonStyle(ActionStyle(primary: true)).keyboardShortcut(.defaultAction)
                    .disabled(name.isEmpty || path.isEmpty)
            }
            .onChange(of: name) { error = nil }
            .onChange(of: path) { error = nil }
        }
    }

    private func details(_ project: ComposeProject) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                IconButton("chevron.left", tr("Back")) { vm.selected = nil }
                Text(project.name).font(.groupHeading)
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
                        IconButton("square.and.pencil", tr("Edit"), subject: file) { vm.edit(file, project, allowNew: false, on: connection, workspace: model) }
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
                IconButton("doc.text", tr("Logs"), subject: project.name) { logs(project, service: nil) }
            }
            let rows = (vm.services.value ?? []).filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }
                .map { Service(id: $0) }
            let grid = RecordGrid(columns: [.init(tr("Service"), weight: 1)], actionsWidth: 156)
            RecordList(rows: rows, error: vm.services.error, loading: vm.services.loading,
                       filtered: !query.isEmpty, header: { grid.header }) { item in
                grid.row {
                    HStack(spacing: Spacing.small) {
                        Glyph(name: "cube")
                        Text(item.id).font(.rowTitle).help(item.id)
                    }
                } commands: {
                    HStack(spacing: Spacing.tight) {
                        IconButton("doc.text", tr("Logs"), subject: item.id) { logs(project, service: item.id) }
                        IconButton("arrow.down.circle", tr("Update"), subject: item.id) { propose(.update, project, item.id) }
                        IconButton("play.fill", tr("Start"), subject: item.id) { propose(.up, project, item.id) }
                        IconButton("stop.fill", tr("Stop"), subject: item.id) { propose(.stop, project, item.id) }
                        IconButton("arrow.triangle.2.circlepath", tr("Restart"), subject: item.id) { propose(.restart, project, item.id) }
                    }
                }.recordInsets()
            }
        }.disabled(vm.busy || model.changing)
            .task(id: project.id + model.refreshID.uuidString) {
                await vm.loadServices(project, on: connection, revision: model.refreshID)
            }
    }

    private struct Service: Identifiable { let id: String }

    private func propose(_ action: ComposeProject.Action, _ project: ComposeProject, _ service: String? = nil) {
        model.propose { try vm.change(action, for: project, service: service) }
    }
    private func logs(_ project: ComposeProject, service: String?) {
        do {
            _ = try project.change(.check, service: service)
            let command = try project.prefix + " logs --tail 200 --follow" + (service.map { " " + $0 } ?? "")
            model.newTab(title: service ?? project.name, command: command)
        } catch { model.error = error.localizedDescription }
    }
}
