import SwiftUI

struct LogsView: View {
    let connection: SSHSession
    @Environment(Workspace.self) private var model
    @Bindable var vm: LogsViewModel
    @State private var choosing = false

    var body: some View {
        let request = vm.request(revision: model.refreshID)
        let rows = vm.visible
        VStack(spacing: Spacing.control) {
            HStack(spacing: Spacing.control) {
                Button { choosing = true } label: {
                    HStack {
                        Image(systemName: vm.journal ? "doc.text" : "cube")
                        Text(vm.source.title).truncationMode(.middle)
                        Image(systemName: "chevron.down").font(.caption)
                    }
                }.buttonStyle(ActionStyle()).frame(maxWidth: 250, alignment: .leading)
                    .popover(isPresented: $choosing, arrowEdge: .bottom) { sourcePicker }
                SearchBox(query: $vm.query, hint: tr("Search logs"))
                if vm.journal { Toggle(tr("Errors only"), isOn: $vm.errorsOnly).toggleStyle(.checkbox).fixedSize() }
                IconButton(vm.paused ? "play.fill" : "pause.fill", vm.paused ? tr("Resume from the latest entries") : tr("Pause")) {
                    vm.paused.toggle()
                }.panel(Palette.chrome, radius: 7)
                IconButton("arrow.down.to.line", tr("Auto-scroll")) { vm.autoScroll.toggle() }
                    .barControl(selected: vm.autoScroll)
            }
            if let message = vm.live.error { Notice(text: message) }
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(rows) { row in entry(row).id(row.id) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: rows.last?.id) { _, last in
                    if vm.autoScroll, let last { reader.scrollTo(last, anchor: .bottom) }
                }
                .onChange(of: vm.autoScroll) {
                    if vm.autoScroll, let last = rows.last { reader.scrollTo(last.id, anchor: .bottom) }
                }
            }
            .panel().clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay {
                if rows.isEmpty && vm.live.error == nil {
                    PanelMessage(message: vm.query.isEmpty ? tr("No events available") : tr("No matches"))
                }
            }
            HStack {
                StateLabel(text: vm.paused ? tr("Pause") : vm.live.running ? tr("Live") : tr("Stream stopped"),
                           color: vm.paused ? Palette.amber : vm.live.running ? Palette.green : Palette.muted)
                Text(tr("·  \(String(rows.count)) of \(String(vm.live.rows.count))")).monospacedDigit()
                Spacer()
                Text(tr("Up to 1,500 entries · Mac time"))
            }.font(.detailText).foregroundStyle(Palette.muted)
        }
        .onChange(of: vm.errorsOnly) { vm.paused = false }
        .task(id: request) {
            await vm.follow(request, on: connection)
        }
    }

    private var sourcePicker: some View {
        VStack(alignment: .leading, spacing: 9) {
            Button(tr("All system logs")) { select(nil) }.buttonStyle(ActionStyle())
            SearchBox(query: $vm.unitQuery, hint: tr("Filter by service"))
            if let error = vm.units.error { Notice(text: error) }
            ScrollView {
                LazyVStack(alignment: .leading) {
                    ForEach((vm.units.value ?? []).filter { vm.unitQuery.isEmpty || $0.id.localizedCaseInsensitiveContains(vm.unitQuery) }) { unit in
                        Button { select(unit.id) } label: {
                            StateLabel(text: unit.id, color: unit.running ? Palette.green : Palette.muted)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(5).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
        }.padding(Spacing.panel).frame(width: 320, height: 355).background(Palette.panel)
        .task { await vm.loadUnits(on: connection, revision: model.refreshID) }
    }

    private func select(_ unit: String?) {
        choosing = false
        vm.source = .journal(unit)
        vm.unitQuery = ""
        vm.paused = false
    }

    private func entry(_ row: LogEntry) -> some View {
        let severity = row.priority ?? 7
        return HStack(alignment: .firstTextBaseline, spacing: Spacing.control) {
            Group {
                if let date = row.date { Text(date, format: .dateTime.hour().minute().second()) }
                else { Text("—") }
            }.foregroundStyle(Palette.muted).frame(width: 83, alignment: .leading)
            if vm.journal { Text(row.source).lineLimit(1).truncationMode(.middle).help(row.source)
                .foregroundStyle(Palette.accent).frame(width: 139, alignment: .leading) }
            Text(row.message).foregroundStyle(severity <= 3 ? Palette.red : severity == 4 ? Palette.amber : Palette.text)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        }
        .textSelection(.enabled).font(.system(size: 11.5, design: .monospaced))
        .padding(.horizontal, Spacing.row).padding(.vertical, Spacing.small)
        .background(severity <= 3 ? Palette.red.opacity(0.055) : .clear)
        .overlay(alignment: .bottom) { Palette.grid.frame(height: 0.5) }
        .contentShape(Rectangle())
        .contextMenu {
            if vm.journal, row.source.hasSuffix(".service") { Button(tr("Only \(row.source)")) { select(row.source) } }
            Button(tr("Details")) {
                model.inspect(.details(row.source, "doc.text", { [(tr("Time"), row.date?.formatted(.dateTime.day().month().year().hour().minute().second().locale(Localization.shared.selection.locale)) ?? "—"),
                    (tr("Priority"), row.priority.map(String.init) ?? "—"), (tr("Message"), row.message)] }))
            }
        }
    }
}
