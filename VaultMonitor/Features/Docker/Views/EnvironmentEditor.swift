import SwiftUI

struct EnvironmentEditor: View {
    let connection: SSHSession
    let deployment: ContainerDeployment
    @Environment(Workspace.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var vm = EnvironmentViewModel()
    var body: some View {
        @Bindable var vm = vm
        VStack(alignment: .leading, spacing: Spacing.row) {
            EditorHeader(title: tr("Environment variables"), symbol: "list.bullet.rectangle",
                         context: connection.server.name + " · " + deployment.item.name)
            Hairline()
            if let project = deployment.project {
                Text(tr("Edit the Compose source to change service variables.")).foregroundStyle(Palette.muted)
                HStack {
                    Text("Compose · \(project.name) / \(deployment.service ?? "")")
                    Spacer()
                    Menu(tr("Edit")) {
                        ForEach(project.files, id: \.self) { path in Button(path) { vm.open(path, in: project, on: connection, workspace: model) } }
                        Button(".env") { vm.open(FilePath.join(project.folder, ".env"), in: project, on: connection, workspace: model) }
                    }.fixedSize()
                }
            } else {
                Text(tr("Values are hidden by default. Applying changes recreates the container with its current image."))
                    .foregroundStyle(Palette.muted)
            }
            if let error = vm.error { Notice(text: error) }
            HStack(spacing: Spacing.control) {
                Text(tr("Name")).frame(width: 235, alignment: .leading)
                Text(tr("Value"))
                Spacer()
            }.font(.controlLabel).foregroundStyle(Palette.muted).padding(.horizontal, Spacing.control)
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(spacing: Spacing.compact) {
                        ForEach($vm.rows) { $field in
                            let subject = tr("Environment variables") + " " + String(1 + (vm.rows.firstIndex { $0.id == field.id } ?? 0))
                            HStack(alignment: .top, spacing: Spacing.control) {
                                TextField(tr("Name"), text: $field.key).formField()
                                    .formTarget(.key(field.id), vm.issue).frame(width: 235)
                                    .disabled(deployment.managed)
                                Group {
                                    if field.visible { TextField(tr("Value"), text: $field.value) }
                                    else { SecureField(tr("Value"), text: $field.value) }
                                }.formField().formTarget(.value(field.id), vm.issue).disabled(deployment.managed)
                                IconButton(field.visible ? "eye.slash" : "eye", field.visible ? tr("Hide value") : tr("Show value"), subject: subject) {
                                    field.visible.toggle()
                                }
                                if !deployment.managed {
                                    IconButton("minus.circle", tr("Delete"), subject: subject) { vm.rows.removeAll { $0.id == field.id } }
                                }
                            }.environment(\.commandPlacement, .field).id(field.id)
                        }
                    }.padding(Spacing.control).environment(\.editorReader, reader)
                }.panel().overlay {
                    if vm.busy { ProgressView() }
                    else if vm.loaded && vm.rows.isEmpty { Text(tr("No entries")).foregroundStyle(Palette.muted) }
                }.onChange(of: vm.issue?.id) {
                    // Materialize the row before the field requests focus.
                    if let issue = vm.issue { reader.scrollTo(issue.target.row, anchor: .center) }
                }
                Hairline()
                HStack(spacing: Spacing.compact) {
                    DraftCancel(dirty: vm.changed, title: deployment.managed ? tr("Close") : tr("Cancel"))
                    Spacer()
                    if !deployment.managed {
                        CreateButton(tr("Add variable"), primary: false) {
                            let new = EnvironmentField(key: "", value: "")
                            vm.rows.append(new)
                            reader.scrollTo(new.id)
                        }.disabled(!vm.loaded)
                        Button(tr("Apply")) {
                            vm.prepare(deployment)
                        }.buttonStyle(ActionStyle(primary: true)).disabled(!vm.changed || !vm.loaded || model.changing)
                    }
                }
            }
        }.frame(height: 485).sheetBody(width: LayoutMetrics.editorWidth)
        .interactiveDismissDisabled(vm.changed)
        .onChange(of: vm.rows) { vm.revalidate() }
        .task { await vm.load(deployment, on: connection) }
        .modifier(ConfirmSheetAction(action: $vm.pending, connection: connection))
        .sheet(item: $vm.source) { draft in
            DocumentEditor(edit: draft, connection: connection) {
                vm.source = nil
                model.refreshID = UUID()
                dismiss()
            }
        }
    }
}
