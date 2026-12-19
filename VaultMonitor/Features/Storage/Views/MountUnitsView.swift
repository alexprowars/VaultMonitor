import SwiftUI

struct MountUnitsView: View {
    let feed: Feed<[MountUnit]>
    let query: String
    @Environment(Workspace.self) private var model
    @Binding var all: Bool
    var body: some View {
        VStack(spacing: Spacing.control) {
            HStack {
                Text(tr("Mount units and on-demand mounts")).foregroundStyle(Palette.muted)
                Spacer()
                Toggle(tr("Include transient mounts"), isOn: $all).toggleStyle(.checkbox)
            }
            let filtered = (feed.value ?? []).filter {
                (all || $0.configured) && (query.isEmpty || [$0.name,$0.what,$0.location,$0.device].joined(separator: " ").localizedCaseInsensitiveContains(query))
            }
            RecordList(rows: filtered,error: feed.error,loading: feed.loading) { item in
                HStack(spacing: Spacing.control) {
                    Glyph(name: "externaldrive", color: item.running ? Palette.green : Palette.muted,size: 33)
                    VStack(alignment: .leading, spacing: Spacing.tight) {
                        Text(item.name).fontWeight(.semibold).help(item.file)
                        Text(item.what.isEmpty ? item.location : item.what + " → " + item.location)
                            .foregroundStyle(Palette.muted).truncationMode(.middle).textSelection(.enabled)
                    }.lineLimit(1)
                    Spacer()
                    StateLabel(text: item.statusTitle, color: item.running ? Palette.green : item.status == "failed" ? Palette.red : Palette.muted)
                    Button(item.running ? tr("Stop") : tr("Start")) {
                        model.propose { try item.change(autostart:false) }
                    }.buttonStyle(ActionStyle()).disabled(!item.adjustable || model.changing)
                    Menu {
                        Button(item.boot == "enabled" ? tr("Disable autostart") : tr("Enable autostart")) {
                            model.propose { try item.change(autostart:true) }
                        }.disabled(!item.canEnable || model.changing)
                        if !item.file.isEmpty {
                            Button(tr("Open in Files")) {
                                model.files.remote.add(FilePath.parent(item.file)); model.page = .files
                            }
                        }
                    } label: { Text(item.bootTitle) }
                    .frame(width: 140).help(item.boot + " · " + item.file)
                }.padding(11)
            }
        }
    }
}
