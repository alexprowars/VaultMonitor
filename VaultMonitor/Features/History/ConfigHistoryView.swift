import SwiftUI

struct ConfigHistoryView: View {
    let connection: SSHSession
    @Bindable var vm: ConfigHistoryModel
    @Environment(Workspace.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.row) {
            HStack {
                Label(tr("Configuration versions"), systemImage: "doc.on.doc").font(.groupHeading)
                Spacer()
                if vm.opening { ProgressView().controlSize(.small) }
                SearchBox(query: $vm.query, hint: tr("Search")).frame(maxWidth: 250)
            }
            Text(tr("Previous versions of Nginx, PHP, MySQL, MariaDB, Samba and Compose files are saved on this server for your SSH account. Separate .env files are excluded."))
                .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            let grid = RecordGrid.fileHistory(actionsWidth: LayoutMetrics.rowActionSize)
            RecordList(rows: vm.visible, error: vm.versions.error, loading: vm.versions.loading,
                       filtered: !vm.query.isEmpty, header: { grid.header }) { entry in
                grid.row {
                    HStack(spacing: Spacing.small) {
                        Glyph(name: "doc.badge.clock")
                        VStack(alignment: .leading, spacing: Spacing.tight) {
                            Text(entry.path).font(.rowTitle).truncationMode(.middle).help(entry.path)
                            Text(entry.title).font(.detailText).foregroundStyle(Palette.muted)
                        }
                    }
                    Text(Format.bytes(Double(entry.size)))
                    Text(Date(timeIntervalSince1970: entry.time), format: .dateTime.day().month().year().hour().minute().second())
                        .foregroundStyle(Palette.muted)
                } commands: {
                    IconButton("clock.arrow.circlepath", tr("Compare & restore"), subject: entry.path) {
                        vm.review(entry, on: connection, workspace: model)
                    }.disabled(model.changing || vm.opening)
                }.recordInsets(.detail)
            }
            Text("~/.local/share/vaultmonitor/versions").font(.codeDetail).foregroundStyle(Palette.muted)
        }.task(id: model.refreshID) { await vm.load(on: connection, revision: model.refreshID) }
    }
}
