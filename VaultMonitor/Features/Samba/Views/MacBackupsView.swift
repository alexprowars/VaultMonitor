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
            RecordList(rows: data.value ?? [], error: data.error, loading: data.loading) { entry in
                HStack {
                    Glyph(name: "desktopcomputer", size: 33)
                    VStack(alignment: .leading, spacing: Spacing.tight) {
                        Text((entry.name as NSString).deletingPathExtension).fontWeight(.semibold)
                        Text(entry.name).foregroundStyle(Palette.muted).lineLimit(1)
                    }
                    Spacer()
                    Text(Format.bytes(Double(entry.bytes))).monospacedDigit()
                    Text(Date(timeIntervalSince1970: entry.modified),format: .dateTime.day().month().year().hour().minute())
                        .foregroundStyle(Palette.muted)
                }.padding(Spacing.row)
            }.frame(height: 275)
            HStack { Spacer(); Button(tr("Close")) { dismiss() }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction) }
        }.sheetBody(width: 650).task {
            await data.loadBackups(on: connection, info: info, share: share)
        }
    }
}
