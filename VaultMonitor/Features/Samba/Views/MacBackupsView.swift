import SwiftUI

struct MacBackupsView: View {
    let connection: SSHSession
    let share: SambaShare
    let info: SambaInventory
    @State private var data = Feed<[MacBackup]>()
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.row) {
            Label(tr("Mac backups") + " · " + share.name, systemImage: "clock.arrow.circlepath").font(.dialogTitle)
            Text(tr("Allocated disk space and the latest file modification in each backup bundle. This is not a backup verification."))
                .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            let grid = RecordGrid.fileHistory()
            RecordList(rows: data.value ?? [], error: data.error, loading: data.loading, header: { grid.header }) { entry in
                grid.row {
                    HStack(spacing: Spacing.small) {
                        Glyph(name: "desktopcomputer")
                        VStack(alignment: .leading, spacing: Spacing.tight) {
                            Text((entry.name as NSString).deletingPathExtension).font(.rowTitle)
                            Text(entry.name).font(.detailText).foregroundStyle(Palette.muted)
                        }.truncationMode(.middle).help(entry.name)
                    }
                    Text(Format.bytes(Double(entry.bytes)))
                    Text(Date(timeIntervalSince1970: entry.modified), format: .dateTime.day().month().year().hour().minute())
                        .foregroundStyle(Palette.muted)
                }.recordInsets(.detail)
            }.frame(height: 275)
            HStack { Spacer(); Button(tr("Close")) { dismiss() }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction) }
        }.sheetBody(width: 650).task {
            await data.loadBackups(on: connection, info: info, share: share)
        }
    }
}
