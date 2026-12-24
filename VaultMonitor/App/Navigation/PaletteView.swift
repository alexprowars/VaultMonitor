import SwiftUI
import SwiftData

struct PaletteView: View {
    @Environment(Workspace.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \SavedServer.name) private var servers: [SavedServer]
    @Query private var keys: [SSHKey]
    @FocusState private var focused: Bool
    @State private var vm = PaletteViewModel()

    var body: some View {
        @Bindable var vm = vm
        let items = vm.entries(servers: servers, keys: keys, connected: model.session != nil, readOnly: model.session?.profile.readOnly == true)
        VStack(spacing: Spacing.control) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(Palette.muted)
                TextField(tr("Search pages and actions…"), text: $vm.query).textFieldStyle(.plain)
                    .font(.system(size: 16)).focused($focused)
                    .onSubmit { if items.indices.contains(vm.index) { choose(items[vm.index]) } }
                    .onKeyPress(.downArrow) { vm.index = min(vm.index + 1, max(0, items.count-1)); return .handled }
                    .onKeyPress(.upArrow) { vm.index = max(0,vm.index-1); return .handled }
                if vm.loading { ProgressView().controlSize(.small) }
                Button("Esc") { dismiss() }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
            }
            Divider()
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(items) { item in
                            let selected = items.indices.contains(vm.index) && items[vm.index].id == item.id
                            Button { choose(item) } label: {
                                HStack(spacing: Spacing.control) {
                                    Image(systemName: item.icon).foregroundStyle(Palette.accent).frame(width: 19)
                                    Text(item.title).fontWeight(selected ? .semibold : .regular).lineLimit(1)
                                    Spacer()
                                    Text(item.scope).font(.caption).opacity(0.8)
                                    if selected { Image(systemName: "return") }
                                }.padding(.horizontal, Spacing.row).frame(height: 34)
                                    .foregroundStyle(Palette.text)
                                    .background(selected ? Palette.selection : .clear, in: RoundedRectangle(cornerRadius: 8))
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain).id(item.id)
                        }
                    }
                }.onChange(of: vm.index) { if items.indices.contains(vm.index) { reader.scrollTo(items[vm.index].id) } }
                .onChange(of: vm.query) { vm.index = 0; if let item = items.first { reader.scrollTo(item.id) } }
                .overlay { if items.isEmpty && !vm.loading { PanelMessage(message: tr("No results")) } }
            }.frame(height: 330)
            HStack {
                Text(tr("↑↓ Select    ↩ Run"))
                Spacer()
                if !vm.unavailable.isEmpty { Text(tr("Unavailable") + " · " + vm.unavailable.joined(separator: ", ")) }
            }.font(.caption).foregroundStyle(Palette.muted)
        }.sheetBody(width: 610)
            .onAppear { focused = true }
            .task(id: model.session?.id) { await vm.load(on: model.session) }
    }

    private func choose(_ item: PaletteEntry) { model.paletteSelection = item; dismiss() }
}
