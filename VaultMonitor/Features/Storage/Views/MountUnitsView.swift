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
            let grid = RecordGrid(columns: [
                .init(tr("Name"), weight: 66, minimum: 155),
                .init(tr("Status"), weight: 17, minimum: 105),
                .init(tr("Autostart"), weight: 17, minimum: 104)
            ], actionsWidth: LayoutMetrics.rowActionsWidth(3) + Spacing.small)
            RecordList(rows: filtered, error: feed.error, loading: feed.loading,
                       filtered: !query.isEmpty || !all, header: { grid.header }) { item in
                grid.row {
                    HStack(spacing: Spacing.small) {
                        Glyph(name: "externaldrive", color: item.running ? Palette.green : Palette.muted)
                        VStack(alignment: .leading, spacing: Spacing.tight) {
                            Text(item.name).font(.rowTitle).help(item.file)
                            let path = item.what.isEmpty ? item.location : item.what + " → " + item.location
                            Text(path).font(.detailText).foregroundStyle(Palette.muted)
                                .truncationMode(.middle).textSelection(.enabled).help(path)
                        }
                    }
                    StateLabel(item.displayStatus).help(item.displayStatus.text)
                    Text(item.bootTitle).foregroundStyle(Palette.muted).help(item.bootTitle)
                } commands: {
                    HStack(spacing: Spacing.tight) {
                        IconButton(item.boot == "enabled" ? "power.circle.fill" : "power.circle", item.bootAction,
                                   subject: item.name + " · " + item.bootTitle) {
                            model.propose { try item.change(autostart: true).requiring(feed) { $0.contains(item) } }
                        }.disabled(!item.canEnable || model.changing)
                        CommandDivider()
                        IconButton(item.running ? "stop.fill" : "play.fill", item.startStopTitle, subject: item.name) {
                            model.propose { try item.change(autostart: false).requiring(feed) { $0.contains(item) } }
                        }.disabled(!item.canStartOrStop || model.changing)
                        IconButton("folder", tr("Open in Files"), subject: item.name + " · " + item.file) {
                            model.files.remote.add(FilePath.parent(item.file))
                            model.page = .files
                        }.disabled(item.file.isEmpty)
                    }
                }.recordInsets(.detail)
            }
        }
    }
}
