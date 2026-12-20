import SwiftUI

struct PartitionView: View {
    let disk: DiskRecord
    let connection: SSHSession
    @Environment(\.dismiss) private var dismiss
    @State private var path = ""
    @State private var readOnly = true
    @State private var method = "temporary"
    @State private var issue: String?
    @State private var pending: RemoteChange?
    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.panel) {
            Label(tr("Mount") + " · /dev/" + disk.device, systemImage: "externaldrive").font(.dialogTitle)
            Text(disk.filesystem + " · " + disk.uuid).monospaced().textSelection(.enabled)
            Picker(tr("Mount method"), selection: $method) {
                Text(tr("Temporary")).tag("temporary")
                Text("systemd · .mount").tag("mount")
                Text("systemd · .automount").tag("automount")
            }
            if method != "temporary" {
                Text(tr("Unit files will be created and started. Enable autostart separately."))
                    .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
            TextField("/mnt/data", text: $path).formField()
            Toggle(tr("Read only"), isOn: $readOnly).toggleStyle(.checkbox)
            Text(tr("Choose an empty directory. A missing final directory will be created.")).foregroundStyle(Palette.muted)
            Text(tr("This does not change /etc/fstab.")).foregroundStyle(Palette.muted)
            if let issue { Notice(text: issue) }
            HStack {
                Spacer()
                Button(tr("Cancel")) { dismiss() }.buttonStyle(ActionStyle())
                Button(tr("Apply")) {
                    do {
                        pending = try PartitionRequest(device: disk.device, uuid: disk.uuid, filesystem: disk.filesystem,
                                                       path: path, unmount: false, readOnly: readOnly, method: method).change()
                    } catch { issue = error.localizedDescription }
                }.buttonStyle(ActionStyle(primary: true))
            }
        }.sheetBody(width: 510).modifier(ConfirmSheetAction(action: $pending, connection: connection))
            .onAppear { path = "/mnt/" + disk.device }
    }
}
