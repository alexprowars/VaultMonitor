import SwiftUI

struct EnvironmentEditor: View {
    let connection: SSHSession
    let deployment: ContainerDeployment
    @Environment(Workspace.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var vm = EnvironmentViewModel()
    @State private var discard = false
    var body: some View {
        @Bindable var vm = vm
        VStack(alignment: .leading, spacing: Spacing.row) {
            HStack {
                Label(tr("Environment variables"), systemImage: "list.bullet.rectangle").font(.dialogTitle)
                Spacer()
                Text(deployment.item.name).fontWeight(.medium).foregroundStyle(Palette.muted)
            }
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
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(spacing: 7) {
                        ForEach($vm.rows) { $field in
                            HStack {
                                TextField(tr("Name"), text: $field.key).formField().frame(width: 235)
                                    .disabled(deployment.managed)
                                if field.visible {
                                    TextField(tr("Value"), text: $field.value).formField().disabled(deployment.managed)
                                } else {
                                    SecureField(tr("Value"), text: $field.value).formField().disabled(deployment.managed)
                                }
                                IconButton(field.visible ? "eye.slash" : "eye", field.visible ? tr("Hide value") : tr("Show value")) {
                                    field.visible.toggle()
                                }
                                if !deployment.managed {
                                    IconButton("minus.circle", tr("Delete")) { vm.rows.removeAll { $0.id == field.id } }
                                }
                            }.id(field.id)
                        }
                    }.padding(9)
                }.panel().overlay {
                    if vm.busy { ProgressView() }
                    else if vm.loaded && vm.rows.isEmpty { Text(tr("No entries")).foregroundStyle(Palette.muted) }
                }
                HStack {
                    if !deployment.managed {
                        Button(tr("Add variable")) {
                            let new = EnvironmentField(key: "", value: "")
                            vm.rows.append(new)
                            reader.scrollTo(new.id)
                        }.buttonStyle(ActionStyle()).disabled(!vm.loaded)
                    }
                    Spacer()
                    Button(tr("Close")) {
                        if vm.changed { discard = true } else { dismiss() }
                    }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
                    if !deployment.managed {
                        Button(tr("Apply")) {
                            do { vm.pending = try deployment.change(environment: vm.rows) }
                            catch { vm.error = error.localizedDescription }
                        }.buttonStyle(ActionStyle(primary: true)).disabled(!vm.changed || !vm.loaded || model.changing)
                    }
                }
            }
        }.frame(height: 450).sheetBody(width: 710)
        .interactiveDismissDisabled(vm.changed)
        .task { await vm.load(deployment, on: connection) }
        .alert(vm.pending?.title ?? "", isPresented: Binding(get: { vm.pending != nil }, set: { if !$0 { vm.pending = nil } }),
               presenting: vm.pending) { change in
            Button(tr("Cancel"), role: .cancel) {}
            Button(tr("Confirm"), role: .destructive) {
                model.apply(change, on: connection)
                dismiss()
            }
        } message: { change in Text(connection.server.name + "\n" + change.detail) }
        .alert(tr("Discard changes?"), isPresented: $discard) {
            Button(tr("Cancel"), role: .cancel) {}
            Button(tr("Discard"), role: .destructive) { dismiss() }
        }
        .sheet(item: $vm.source) { draft in
            DocumentEditor(edit: draft, connection: connection) {
                vm.source = nil
                model.refreshID = UUID()
                dismiss()
            }
        }
    }
}
