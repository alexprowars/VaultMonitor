import SwiftUI

struct CertificatesView: View {
    let connection: SSHSession
    @Environment(Workspace.self) private var model
    @Bindable var vm: CertificatesViewModel
    @State private var agreed = false

    var body: some View {
        VStack(spacing: Spacing.row) {
            HStack {
                Text("Certbot").font(.headline)
                if model.changing { ProgressView().controlSize(.small) }
                Spacer()
                if let plan = model.sections.inventory?.plan(for: .python) {
                    InstallSoftwareButton(plan: plan, label: plan.title).help(tr("Delete certificate…"))
                }
                SearchBox(query: $vm.query, hint: tr("Search")).frame(maxWidth: 240)
                Button(vm.creating ? tr("Cancel") : tr("New certificate")) { vm.creating.toggle(); agreed = false }
                    .buttonStyle(ActionStyle(primary: !vm.creating)).disabled(model.changing)
            }
            if vm.creating, let inventory = model.sections.inventory,
               let plan = inventory.plan(for: .nginx) ?? inventory.plan(for: .nginxPlugin) {
                SoftwareOffer(plan: plan)
            } else if vm.creating {
                VStack(alignment: .leading, spacing: Spacing.control) {
                    Text(tr("Request a certificate using the Nginx plugin. Install it separately in the site configuration."))
                    HStack {
                        TextField("example.org, www.example.org", text: $vm.domains).formField()
                        TextField("admin@example.org", text: $vm.email).formField()
                    }
                    HStack {
                        Toggle(tr("I agree to the Let’s Encrypt terms"), isOn: $agreed).toggleStyle(.checkbox)
                        Link(tr("Terms"), destination: URL(string: "https://letsencrypt.org/repository/")!)
                        Spacer()
                        Button(tr("Request")) {
                            model.propose { try vm.issue(accepted: agreed) }
                            if model.pendingChange != nil { vm.creating = false; agreed = false }
                        }.buttonStyle(ActionStyle(primary: true)).disabled(!agreed || vm.domains.isEmpty || vm.email.isEmpty || model.changing)
                    }
                }.padding(Spacing.row).panel()
            }
            let rows = vm.filtered
            RecordList(rows: rows, error: vm.feed.error, loading: vm.feed.loading) { item in
                certificate(item)
            }
        }.task(id: model.refreshID) {
            await vm.load(on: connection, revision: model.refreshID)
        }
    }

    private func certificate(_ item: Certificate) -> some View {
        let days = item.expires.map { Int(floor($0.timeIntervalSinceNow / 86400)) }
        let status = days.map { $0 < 0 ? tr("Expired") : tr("Days left") + " · \($0)" } ?? tr("Unknown")
        return HStack(spacing: Spacing.row) {
            Button {
                model.inspect(.details(item.id, "lock.shield", {
                    [(tr("Domains"), item.domains), (tr("Expires"), item.expires?.formatted(.dateTime.day().month().year().hour().minute().locale(Localization.shared.selection.locale)) ?? "—"),
                     (tr("Certificate"), item.path), (tr("Private key path"), item.key), (tr("Key type"), item.keyType)]
                }))
            } label: {
                HStack(spacing: Spacing.row) {
                    Glyph(name: "lock.shield", size: 34)
                    VStack(alignment: .leading, spacing: Spacing.tight) {
                        Text(item.id).font(.headline)
                        Text(item.domains).foregroundStyle(Palette.muted)
                    }.lineLimit(1).truncationMode(.middle)
                    Spacer()
                    VStack(alignment: .trailing, spacing: Spacing.tight) {
                        StateLabel(text: status, color: (days ?? 0) < 0 ? Palette.red : (days ?? 0) <= 30 ? Palette.amber : Palette.green)
                        if let date = item.expires { Text(date, format: .dateTime.day().month().year()).foregroundStyle(Palette.muted) }
                    }.fixedSize()
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            MoreMenu(subject: item.id) {
                Button(tr("Dry run"), systemImage: "checkmark.shield") { model.propose { try item.renew(test: true) } }
                Button(tr("Renew"), systemImage: "arrow.clockwise") { model.propose { try item.renew(test: false) } }
                Divider()
                Button(tr("Delete certificate…"), systemImage: "trash", role: .destructive) {
                    model.propose { try item.delete() }
                }.disabled(model.sections.inventory?.missing(.python) == true)
            }
        }.disabled(model.changing).padding(Spacing.row)
    }
}
