import SwiftUI

struct CertificatesView: View {
    let connection: SSHSession
    @Environment(Workspace.self) private var model
    @State private var pending: RemoteChange?
    @State private var problem: Certificate.Issue?
    @Bindable var vm: CertificatesViewModel
    @State private var agreed = false

    var body: some View {
        VStack(spacing: Spacing.row) {
            PanelToolbar {
                Text("Certbot").font(.groupHeading)
                if model.changing { ProgressView().controlSize(.small) }
                SearchBox(query: $vm.query, hint: tr("Search")).frame(minWidth: 148, maxWidth: 240)
            } trailing: {
                if let plan = model.sections.inventory?.plan(for: .python) {
                    InstallSoftwareButton(plan: plan, label: plan.title).fixedSize().help(plan.title)
                }
                if vm.creating {
                    DraftCancel(dirty: vm.hasDraft || agreed, onCancel: clearDraft).disabled(model.changing)
                } else {
                    CreateButton(tr("New certificate")) { vm.creating = true }.disabled(model.changing)
                }
            }
            if vm.creating, let inventory = model.sections.inventory,
               let plan = inventory.plan(for: .nginx) ?? inventory.plan(for: .nginxPlugin) {
                SoftwareOffer(plan: plan)
            } else if vm.creating {
                form
            }
            let rows = vm.filtered
            let grid = RecordGrid(columns: [
                .init(tr("Certificate"), weight: 64, minimum: 174),
                .init(tr("Status"), weight: 20, minimum: 126),
                .init(tr("Expires"), weight: 16, minimum: 106, numeric: true)
            ], actionsWidth: LayoutMetrics.rowActionSize)
            RecordList(rows: rows, error: vm.feed.error, loading: vm.feed.loading, filtered: !vm.query.isEmpty,
                       selected: model.inspectorVisible ? model.inspection?.id : nil, header: { grid.header }) { item in
                certificate(item, grid: grid)
            }
        }.task(id: model.refreshID) {
            await vm.load(on: connection, revision: model.refreshID)
        }
    }

    private func clearDraft() {
        vm.clearDraft()
        agreed = false
        problem = nil
    }

    private var form: some View {
        InlineForm(title: tr("New certificate"), message: problem?.message) {
            Text(tr("Request a certificate using the Nginx plugin. Install it separately in the site configuration."))
                .font(.detailText).foregroundStyle(Palette.muted)
            HStack(alignment: .fieldCenter, spacing: Spacing.control) {
                Field(label: tr("Domains"), required: true) {
                    TextField("example.org, www.example.org", text: $vm.domains).formField().formTarget(.domains, problem)
                }
                Field(label: tr("Email"), required: true) {
                    TextField("", text: $vm.email, prompt: Text(verbatim: "admin@example.org"))
                        .formField().formTarget(.email, problem)
                }
            }
            HStack(spacing: Spacing.control) {
                RequiredToggle(title: tr("I agree to the Let’s Encrypt terms"), isOn: $agreed).formTarget(.terms, problem)
                Link(tr("Terms"), destination: URL(string: "https://letsencrypt.org/repository/")!)
                Spacer()
                Button(tr("Request")) {
                    do {
                        pending = try vm.issue(accepted: agreed)
                        problem = nil
                    } catch let invalid as Certificate.Issue { problem = invalid }
                    catch { model.error = error.localizedDescription }
                }.buttonStyle(ActionStyle(primary: true)).fieldControl().disabled(model.changing)
            }
        }
        .onChange(of: [vm.domains, vm.email, String(agreed)]) {
            problem = problem?.rechecked { _ = try vm.issue(accepted: agreed) }
        }
        .modifier(ConfirmSheetAction(action: $pending, connection: connection, dismissOnSuccess: false) { _ in
            clearDraft()
        })
    }

    private func certificate(_ item: Certificate, grid: RecordGrid) -> some View {
        grid.row(open: { model.inspect(.certificate(item.id, in: vm.feed)) }) {
            HStack(spacing: Spacing.small) {
                Glyph(name: "lock.shield")
                VStack(alignment: .leading, spacing: Spacing.tight) {
                    Text(item.id).font(.rowTitle).help(item.id)
                    Text(item.domains).font(.detailText).foregroundStyle(Palette.muted).help(item.domains)
                }.truncationMode(.middle)
            }
            StateLabel(item.displayStatus)
            if let date = item.expires {
                Text(date, format: .dateTime.day().month().year()).foregroundStyle(Palette.muted)
            } else { Text("—") }
        } commands: {
            MoreMenu(subject: item.id) {
                Button(tr("Dry run"), systemImage: "checkmark.shield") {
                    model.propose { try item.renew(test: true).requiring(vm.feed) { $0.contains(item) } }
                }
                Button(tr("Renew"), systemImage: "arrow.clockwise") {
                    model.propose { try item.renew(test: false).requiring(vm.feed) { $0.contains(item) } }
                }
                Divider()
                Button(tr("Delete certificate…"), systemImage: "trash", role: .destructive) {
                    model.propose { try item.delete().requiring(vm.feed) { $0.contains(item) } }
                }.disabled(model.sections.inventory?.missing(.python) == true)
            }
        }.disabled(model.changing).recordInsets(.detail)
    }
}

extension Inspection {
    @MainActor static func certificate(_ id: String, in feed: Feed<[Certificate]>) -> Self {
        let current = { [weak feed] in feed?.error == nil ? feed?.value?.first { $0.id == id } : nil }
        return .details(id, "lock.shield", recordID: id, status: {
            current()?.displayStatus ?? .init(tr("Unavailable"), .unknown)
        }) {
            guard let item = current() else { return [] }
            let date = item.expires?.formatted(.dateTime.day().month().year().hour().minute()
                .locale(Localization.shared.selection.locale))
            return [(tr("Domains"), item.domains), (tr("Expires"), date ?? "—"),
                    (tr("Certificate"), item.path), (tr("Private key path"), item.key), (tr("Key type"), item.keyType)]
        }
    }
}
