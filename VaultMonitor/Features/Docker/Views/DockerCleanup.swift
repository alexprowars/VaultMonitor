import SwiftUI

struct DockerCleanup: View {
    let connection: SSHSession
    @Environment(\.dismiss) private var dismiss
    @State private var feed = Feed<[DockerCandidate]>()
    @State private var chosen = Set<String>()
    @State private var action: RemoteChange?
    @State private var refresh = UUID()
    private var selected: [DockerCandidate] { (feed.value ?? []).filter { chosen.contains($0.id) } }
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Label(tr("Docker cleanup"), systemImage: "trash").font(.dialogTitle)
                Spacer()
                IconButton("arrow.clockwise", tr("Refresh")) { refresh = UUID() }.disabled(feed.loading)
            }
            Text(tr("Select unused resources to remove. Image sizes exclude shared layers. Actual space reclaimed may differ."))
                .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            RecordList(rows: feed.value ?? [], error: feed.error, loading: feed.loading) { row in
                Toggle(isOn: Binding(get: { chosen.contains(row.id) }, set: { value in
                    if value { chosen.insert(row.id) } else { chosen.remove(row.id) }
                })) {
                    HStack {
                        Text(row.section.title).foregroundStyle(Palette.muted).frame(width: 106, alignment: .leading)
                        Text(verbatim: row.name).lineLimit(1).truncationMode(.middle).help(row.key)
                        Spacer()
                        Text(row.bytes.map { Format.bytes(Double($0)) } ?? "?").monospacedDigit()
                    }
                }.toggleStyle(.checkbox).padding(Spacing.control)
            }
            if selected.contains(where: { $0.kind == "volume" }) {
                Text(tr("All data in the selected volumes will be permanently deleted.")).foregroundStyle(Palette.red)
            }
            HStack {
                VStack(alignment: .leading, spacing: Spacing.tight) {
                    Text(tr("Estimated space")).foregroundStyle(Palette.muted)
                    Text(DockerTools.estimate(selected)).font(.dialogTitle).monospacedDigit()
                }
                Spacer()
                Button(tr("Cancel")) { dismiss() }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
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
