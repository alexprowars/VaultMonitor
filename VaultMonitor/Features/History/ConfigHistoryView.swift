import SwiftUI

struct ConfigHistoryView: View {
    let connection: SSHSession
    @Bindable var vm: ConfigHistoryModel
    @Environment(Workspace.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.row) {
            HStack {
                Label(tr("Configuration versions"), systemImage: "doc.on.doc").font(.headline)
                Spacer()
                if vm.opening { ProgressView().controlSize(.small) }
                SearchBox(query: $vm.query, hint: tr("Search")).frame(maxWidth: 250)
            }
            Text(tr("Previous versions of Nginx, PHP, Samba and Compose files are saved on this server for your SSH account. Separate .env files are excluded."))
                .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            RecordList(rows: vm.visible, error: vm.versions.error, loading: vm.versions.loading) { entry in
                HStack(spacing: Spacing.control) {
                    Glyph(name: "doc.badge.clock", size: 33)
                    VStack(alignment: .leading, spacing: Spacing.tight) {
                        Text(entry.path).fontWeight(.semibold).lineLimit(1).truncationMode(.middle).help(entry.path)
                        HStack(spacing: Spacing.compact) {
                            Text(entry.title + " · " + Format.bytes(Double(entry.size)) + " ·")
                            Text(Date(timeIntervalSince1970: entry.time), format: .dateTime.day().month().year().hour().minute().second())
                                .monospacedDigit()
                        }.font(.caption).foregroundStyle(Palette.muted).lineLimit(1)
                    }
                    Spacer()
                    Button(tr("Compare & restore")) { vm.review(entry, on: connection, workspace: model) }
                        .buttonStyle(ActionStyle()).disabled(model.changing || vm.opening)
                }.padding(Spacing.control)
            }
            Text("~/.local/share/vaultmonitor/versions").font(.caption.monospaced()).foregroundStyle(Palette.muted)
        }.task(id: model.refreshID) { await vm.load(on: connection, revision: model.refreshID) }
    }
}
