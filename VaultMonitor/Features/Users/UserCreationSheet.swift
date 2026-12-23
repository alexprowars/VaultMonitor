import SwiftUI

struct UserCreationSheet: View {
    let connection: SSHSession
    let vm: UsersViewModel
    @State var draft = UserDraft()
    @State private var browsing = false
    @State private var pending: RemoteChange?
    @State private var problem: UserDraft.Issue?
    @State private var issue: String?
    @Environment(Workspace.self) private var model

    var body: some View {
        EditorSheet(title: tr("Create User"), symbol: "person.badge.plus", context: connection.server.name,
                    width: LayoutMetrics.formWidth, height: 480,
                    dirty: draft != UserDraft(), message: vm.records.error ?? issue) {
            Field(label: tr("New username"), required: true) {
                TextField(tr("New username"), text: $draft.name,
                          prompt: Text(tr("For example, backup")).foregroundStyle(Palette.muted))
                    .formField().formTarget(.name, problem)
            }
            VStack(alignment: .leading, spacing: Spacing.small) {
                HStack(alignment: .top, spacing: Spacing.row) {
                    Field(label: tr("Password")) {
                        SecureField(tr("Password"), text: $draft.password,
                                    prompt: Text(tr("Optional")).foregroundStyle(Palette.muted))
                            .formField().formTarget(.password, problem)
                    }
                    Field(label: tr("Repeat password"), required: !draft.password.isEmpty) {
                        SecureField(tr("Repeat password"), text: $draft.repeated,
                                    prompt: Text(tr("Repeat password")).foregroundStyle(Palette.muted))
                            .formField().formTarget(.repeated, problem)
                    }
                }
                Text(tr("Leave both fields empty to disable password login."))
                    .font(.detailText).foregroundStyle(Palette.muted)
            }
            Hairline()
            VStack(alignment: .leading, spacing: Spacing.small) {
                Toggle(tr("Allow shell access"), isOn: $draft.allowShell).toggleStyle(.checkbox)
                Text(draft.allowShell ? tr("The user can open Bash after signing in.") :
                        tr("The login shell will be set to nologin."))
                    .font(.detailText).foregroundStyle(Palette.muted)
            }
            VStack(alignment: .leading, spacing: Spacing.compact) {
                Toggle(tr("Create a home directory"), isOn: $draft.createHome).toggleStyle(.checkbox)
                if draft.createHome {
                    HStack(alignment: .top, spacing: Spacing.small) {
                        TextField(tr("Home directory"), text: $draft.path,
                                  prompt: Text(tr("Default path on the server")).foregroundStyle(Palette.muted))
                            .formField().formTarget(.path, problem)
                        IconButton("folder", tr("Choose directory")) { browsing = true }
                            .fieldControl().panel(Palette.field, radius: LayoutMetrics.fieldRadius)
                    }
                } else {
                    Text(tr("The account will use /nonexistent. No folder will be created."))
                        .font(.detailText).foregroundStyle(Palette.muted)
                }
            }
        } actions: {
            Button(tr("Create User")) {
                do { pending = try vm.createUser(draft) }
                catch let error as UserDraft.Issue { problem = error }
                catch { issue = error.localizedDescription }
            }
            .buttonStyle(ActionStyle(primary: true)).keyboardShortcut(.defaultAction)
            .disabled(draft.name.isEmpty || problem != nil || model.changing || vm.records.error != nil || vm.records.value == nil)
        }
        .onChange(of: draft) { recheck() }
        .onChange(of: vm.records.updated) { recheck() }
        .onDisappear { draft = UserDraft(); pending = nil }
        .modifier(ConfirmSheetAction(action: $pending, connection: connection))
        .sheet(isPresented: $browsing) {
            RemoteFolderPicker(connection: connection, folder: FolderTab(start), canChoose: UserDraft.validHome) {
                draft.path = $0
            }
        }
    }

    private func recheck() {
        issue = nil
        if let data = vm.records.value { problem = problem?.rechecked { try draft.validate(in: data) } }
    }

    private var start: String {
        if UserDraft.validHome(draft.path) { return FilePath.parent(draft.path) }
        return model.files.remote.current.ready ? model.files.remote.current.path : "/"
    }
}
