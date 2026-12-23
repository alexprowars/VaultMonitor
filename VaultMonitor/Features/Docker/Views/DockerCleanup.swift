import SwiftUI

struct DockerCleanup: View {
    let connection: SSHSession
    @Environment(\.dismiss) private var dismiss
    @State private var feed = Feed<[DockerCandidate]>()
    @State private var chosen = Set<String>()
    @State private var action: RemoteChange?
    @State private var refresh = UUID()
    private var selected: [DockerCandidate] { (feed.value ?? []).filter { chosen.contains($0.id) } }

    private func toggle(_ id: String) {
        if !chosen.insert(id).inserted { chosen.remove(id) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Label(tr("Docker cleanup"), systemImage: "trash").font(.dialogTitle)
                Spacer()
                IconButton("arrow.clockwise", tr("Refresh")) { refresh = UUID() }.disabled(feed.loading)
            }
            Text(tr("Select unused resources to remove. Image sizes exclude shared layers. Actual space reclaimed may differ."))
                .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            let grid = RecordGrid(columns: [
                .init(tr("Type"), weight: 12, minimum: 128),
                .init(tr("Name"), weight: 75, minimum: 112),
                .init(tr("Size"), weight: 13, minimum: 84, numeric: true)
            ])
            RecordList(rows: feed.value ?? [], error: feed.error, loading: feed.loading, header: { grid.header }) { row in
                grid.row {
                    HStack(spacing: Spacing.small) {
                        Toggle(row.name, isOn: Binding(get: { chosen.contains(row.id) }, set: { value in
                            if value != chosen.contains(row.id) { toggle(row.id) }
                        })).labelsHidden().toggleStyle(.checkbox)
                        Text(row.section.title).foregroundStyle(Palette.muted)
                            .recordLink { toggle(row.id) }
                    }
                    Text(verbatim: row.name).font(.rowTitle).truncationMode(.middle).help(row.key)
                        .recordLink { toggle(row.id) }
                    Text(row.bytes.map { Format.bytes(Double($0)) } ?? "—")
                        .recordLink(.trailing) { toggle(row.id) }
                }.recordInsets()
            }
            if selected.contains(where: { $0.kind == "volume" }) {
                Text(tr("All data in the selected volumes will be permanently deleted.")).foregroundStyle(Palette.red)
            }
            HStack {
                DraftCancel(dirty: !chosen.isEmpty)
                Spacer()
                VStack(alignment: .leading, spacing: Spacing.tight) {
                    Text(tr("Estimated space")).foregroundStyle(Palette.muted)
                    Text(DockerTools.estimate(selected)).font(.dialogTitle).monospacedDigit()
                }
                Button(tr("Delete") + " · \(selected.count)") {
                    do { action = try DockerTools.cleanup(selected) }
                    catch { feed.error = error.localizedDescription }
                }.buttonStyle(ActionStyle(destructive: true)).disabled(selected.isEmpty || feed.loading || feed.error != nil)
            }
        }.frame(height: 425).sheetBody(width: 640)
        .modifier(ConfirmSheetAction(action: $action, connection: connection))
        .task(id: refresh) {
            feed = Feed<[DockerCandidate]>()
            chosen = []
            await feed.scan(on: connection)
        }
    }
}
