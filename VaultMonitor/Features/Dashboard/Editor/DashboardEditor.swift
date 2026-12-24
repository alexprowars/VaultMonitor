import SwiftUI

struct DashboardEditorBar: View {
    @Binding var layouts: DashboardLayouts
    let server: String
    let add: () -> Void
    @Environment(Workspace.self) private var model

    var body: some View {
        let local = layouts.scope == .server
        HStack(spacing: Spacing.compact) {
            Label(local ? server : tr("Shared layout"), systemImage: local ? "server.rack" : "square.grid.2x2")
                .font(.groupHeading).lineLimit(1).truncationMode(.middle)
                .help(local ? tr("This server only") : tr("For servers without a custom layout"))
            Spacer(minLength: 0)
            CreateButton(tr("Add widget"), primary: false, action: add)
            Button(tr("Reset")) { layouts.reset() }
                .buttonStyle(ActionStyle()).disabled(layouts.draft == layouts.fallback)
                .help(local ? tr("Use the shared layout") : tr("Restore the original layout"))
            CommandDivider()
            Button(tr("Cancel")) { layouts.cancel() }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
            Button(tr("Done")) {
                do { try layouts.save() }
                catch { model.error = error.localizedDescription }
            }.buttonStyle(ActionStyle(primary: true)).keyboardShortcut(.defaultAction)
        }.frame(minHeight: 40)
    }
}

struct EditableWidget<Content: View>: View {
    let item: DashboardWidget
    @Binding var layouts: DashboardLayouts
    let graphics: [GraphicsSample]
    @ViewBuilder let content: () -> Content
    @State private var targeted = false
    @State private var favorites = false
    @Environment(Workspace.self) private var model

    private var widget: Binding<DashboardWidget> {
        Binding(get: { layouts.draft?.widgets.first { $0.id == item.id } ?? item }, set: { updated in
            layouts.update { config in
                guard let index = config.widgets.firstIndex(where: { $0.id == item.id }) else { return }
                config.widgets[index] = updated
            }
        })
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Spacing.tight) {
                HStack(spacing: Spacing.small) {
                    Image(systemName: "line.3.horizontal")
                    Text(item.kind.title).font(.detailLabel).lineLimit(1)
                }
                .foregroundStyle(Palette.muted)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle()).help(tr("Drag to reorder"))
                .draggable(item.id.uuidString) {
                    Label(item.kind.title, systemImage: item.kind.symbol)
                        .padding(Spacing.control).panel(Palette.canvas)
                }
                Menu { options } label: {
                    HStack(spacing: 3) {
                        Text(item.size.rawValue).font(.detailLabel)
                        Image(systemName: "chevron.down").font(.system(size: 9))
                    }.padding(.horizontal, 7).frame(height: 22).panel(Palette.chrome, radius: 6)
                }.barMenu().fixedSize().help(tr("Widget settings")).accessibilityLabel(tr("Widget settings"))
                IconButton("minus.circle", tr("Remove widget"), subject: item.kind.title, size: 25) {
                    layouts.update { $0.widgets.removeAll { $0.id == item.id } }
                }
            }.padding(.leading, Spacing.control).padding(.trailing, Spacing.tight)
                .frame(height: DashboardLayout.editorHeight)
            content().disabled(true).allowsHitTesting(false)
        }
        .background(Palette.chrome, in: RoundedRectangle(cornerRadius: LayoutMetrics.panelRadius))
        .overlay {
            RoundedRectangle(cornerRadius: LayoutMetrics.panelRadius)
                .strokeBorder(targeted ? Palette.accent : Palette.border, lineWidth: targeted ? 2 : 1)
                .allowsHitTesting(false)
        }
        .contentShape(Rectangle())
        .contextMenu { options }
        .dropDestination(for: String.self, action: { values, _ in
            guard let text = values.first, let id = UUID(uuidString: text), id != item.id,
                  layouts.draft?.widgets.contains(where: { $0.id == id }) == true else { return false }
            layouts.update { $0.move(id, to: item.id) }
            return true
        }, isTargeted: { targeted = $0 })
        .sheet(isPresented: $favorites) {
            FavoriteRows(widget: widget, names: names)
        }
    }

    private var names: [String] {
        switch item.kind {
        case .services: model.sections.serviceSummary.records.value?.map(\.id) ?? []
        case .docker: model.sections.docker.containers.value?.map(\.name) ?? []
        case .machines: model.sections.dashboard.machines.value?.guests.map(\.name) ?? []
        default: []
        }
    }

    @ViewBuilder private var options: some View {
        if item.kind.sizes.count > 1 {
            Picker(tr("Size"), selection: widget.size) {
                ForEach(item.kind.sizes, id: \.self) { size in Text(size.rawValue).tag(size) }
            }.pickerStyle(.inline)
        }
        if item.kind.usesPeriod {
            Picker(tr("Chart time range"), selection: widget.period) {
                Text(tr("Follow dashboard")).tag(ActivityRange?.none)
                ForEach(ActivityRange.allCases, id: \.self) { range in
                    Text(range.title).tag(Optional(range))
                }
            }
        }
        if item.kind == .cpu { Toggle(tr("Show cores"), isOn: widget.showCores) }
        if item.kind == .memory || item.kind == .swap {
            Toggle(tr("Show percentage"), isOn: widget.showPercent)
        }
        if item.kind == .memory { Toggle(tr("Show swap"), isOn: widget.showSwap) }
        if item.kind == .power {
            let sensors = model.sections.dashboard.agent.value?.response.history?.powerSensors ?? []
            Picker(tr("Sensor"), selection: widget.powerSensor) {
                Text(tr("Automatic")).tag(String?.none)
                ForEach(sensors) { Text($0.label).tag(Optional($0.id)) }
                if let id = item.powerSensor, !sensors.contains(where: { $0.id == id }) {
                    Text(id + " · " + tr("Unavailable")).tag(Optional(id))
                }
            }
        }
        if item.kind == .gpu {
            Picker("GPU", selection: widget.gpuID) {
                Text(tr("All")).tag(String?.none)
                ForEach(graphics) { gpu in Text(gpu.name + " · " + gpu.id).tag(Optional(gpu.id)) }
                if let id = item.gpuID, !graphics.contains(where: { $0.id == id }) {
                    Text(id + " · " + tr("Unavailable")).tag(Optional(id))
                }
            }
        }
        if item.kind.isTable {
            Picker(tr("Filter"), selection: widget.filter.mode) {
                ForEach(DashboardFilter.Mode.allCases, id: \.self) { mode in Text(mode.title).tag(mode) }
            }
            Button(tr("Choose favorites…")) { favorites = true }
        }
        Divider()
        Button(tr("Move earlier")) { move(-1) }.disabled(layouts.preview.widgets.first?.id == item.id)
        Button(tr("Move later")) { move(1) }.disabled(layouts.preview.widgets.last?.id == item.id)
    }

    private func move(_ offset: Int) {
        layouts.update { config in
            guard let index = config.widgets.firstIndex(where: { $0.id == item.id }),
                  config.widgets.indices.contains(index + offset) else { return }
            config.widgets.swapAt(index, index + offset)
        }
    }
}

private struct FavoriteRows: View {
    @Binding var widget: DashboardWidget
    let names: [String]
    @State private var selected: Set<String> = []
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    private var name: String {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty, widget.kind == .services, !text.hasSuffix(".service") { return text + ".service" }
        return text
    }

    var body: some View {
        let choices = selected.union(names).sorted()
        VStack(alignment: .leading, spacing: Spacing.row) {
            EditorHeader(title: tr("Favorites"), symbol: "star", context: widget.kind.title)
            HStack {
                SearchBox(query: $query, hint: tr("Find or enter an exact name"))
                Button(tr("Add")) {
                    selected.insert(name)
                    query = ""
                }.buttonStyle(ActionStyle()).disabled(name.isEmpty || selected.contains(name))
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Spacing.compact) {
                    ForEach(choices.filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }, id: \.self) { value in
                        Toggle(value, isOn: Binding(get: { selected.contains(value) }, set: { enabled in
                            if enabled { selected.insert(value) } else { selected.remove(value) }
                        }))
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(height: 205)
            Hairline()
            HStack {
                Button(tr("Cancel")) { dismiss() }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
                Spacer()
                Button(tr("Done")) {
                    widget.filter = DashboardFilter(mode: .favorites, favorites: selected)
                    dismiss()
                }.buttonStyle(ActionStyle(primary: true)).keyboardShortcut(.defaultAction)
            }
        }.sheetBody(width: 440).onAppear { selected = widget.filter.favorites }
    }
}
