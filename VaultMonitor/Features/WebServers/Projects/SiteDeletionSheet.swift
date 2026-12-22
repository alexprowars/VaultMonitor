import SwiftUI

struct SiteDeletionSheet: View {
    let connection: SSHSession
    let site: NginxSite
    @State var vm = SiteDeletionModel()
    @Environment(Workspace.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var revision = UUID()

    var body: some View {
        @Bindable var vm = vm
        VStack(alignment: .leading, spacing: Spacing.panel) {
            HStack {
                Label(tr("Delete site"), systemImage: "trash").font(.dialogTitle)
                Spacer()
                Text(connection.server.name).foregroundStyle(Palette.muted).lineLimit(1)
            }
            if let error = vm.preview.error {
                Notice(text: error)
                Button(tr("Retry")) { revision = UUID() }.buttonStyle(ActionStyle()).disabled(vm.preview.loading)
            } else if let preview = vm.preview.value {
                content(preview)
            } else {
                ProgressView(tr("Checking linked resources…")).frame(maxWidth: .infinity, minHeight: 140)
            }
            if let issue = vm.issue { Notice(text: issue) }
            HStack {
                Button(tr("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(ActionStyle())
                Spacer()
                Button(tr("Delete site…"), role: .destructive) { vm.review(site) }
                    .buttonStyle(ActionStyle(destructive: true)).disabled(!canDelete)
            }
        }
        .sheetBody(width: 650)
        .task(id: revision) { await vm.load(site, on: connection) }
        .modifier(ConfirmSheetAction(action: $vm.pending, connection: connection, onSuccess: { [model, vm, site] output in
            model.sections.web.didDelete(site)
            if let warning = vm.preview.value?.incompleteMessage(output) {
                model.operationResult = nil
                model.error = warning
            }
        }))
    }

    private var canDelete: Bool {
        guard let plan = vm.preview.value, vm.preview.error == nil, !vm.preview.loading, !model.changing else { return false }
        return !plan.needsConfirmation(vm.selected) || vm.confirmation == (plan.domains.first ?? site.id)
    }

    @ViewBuilder private func content(_ plan: SiteDeletionPreview) -> some View {
        @Bindable var vm = vm
        let name = plan.domains.first ?? site.id
        VStack(alignment: .leading, spacing: Spacing.small) {
            Text(plan.domains.isEmpty ? site.id : plan.domains.joined(separator: ", "))
                .font(.headline).lineLimit(2).textSelection(.enabled)
            Text(verbatim: site.path + (site.enabled ? "\n→ " + site.linkPath : ""))
                .font(.codeDetail).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Text(tr("The Nginx configuration will be saved in Change History before deletion."))
                .font(.detailText).foregroundStyle(Palette.muted)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(Spacing.row).panel()
        if !plan.items.isEmpty {
            Text(tr("Also remove")).font(.headline)
            let height = plan.items.reduce(CGFloat(12)) { height, item in
                let hasNote = item.restriction != nil || item.needsDatabase == true || (item.id == "files" && !plan.workers.isEmpty)
                return height + 44 + (hasNote ? 18 : 0) + (item.source == nil ? 0 : 18)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.row) {
                    ForEach(plan.items) { item in
                        let reason = vm.restriction(item)
                        Toggle(isOn: Binding(get: { vm.selected.contains(item.id) },
                                             set: { vm.select(item, $0) })) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.title).font(.controlLabel)
                                Text(verbatim: item.target).font(.codeDetail).foregroundStyle(Palette.muted)
                                    .fixedSize(horizontal: false, vertical: true)
                                if let reason {
                                    Text(reason).font(.detailText).foregroundStyle(Palette.amber)
                                        .fixedSize(horizontal: false, vertical: true)
                                    if let source = item.sourceLocation {
                                        Text(verbatim: source).font(.codeDetail).foregroundStyle(Palette.muted)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }.toggleStyle(.checkbox).disabled(reason != nil)
                    }
                }.padding(Spacing.row)
            }.frame(height: min(270, height)).panel()
        }
        if plan.unlink {
            Text(vm.selected.contains("dbUser")
                 ? tr("The database link and the selected database user will be removed. System accounts will be kept.")
                 : tr("The database link will be removed. Database and system accounts will be kept."))
                .font(.detailText).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        }
        if plan.needsConfirmation(vm.selected) {
            VStack(alignment: .leading, spacing: Spacing.compact) {
                Label(tr("Permanent deletion. Check backups and use by other applications."), systemImage: "exclamationmark.triangle")
                    .foregroundStyle(Palette.amber).font(.controlLabel)
                if vm.selected.contains("files") {
                    Text(tr("All files inside the folder will be deleted, including .env, uploads and SQLite databases."))
                        .font(.detailText).fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Text(tr("Type to confirm")).foregroundStyle(Palette.muted)
                    Text(verbatim: name).font(.codeText).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
                    TextField(name, text: $vm.confirmation).formField().frame(minWidth: 175)
                }
            }
        }
    }
}
