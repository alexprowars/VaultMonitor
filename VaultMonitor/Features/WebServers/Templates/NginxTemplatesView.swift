import SwiftUI

struct NginxTemplatesView: View {
    @AppStorage(TemplateStore.preferenceKey) private var path = ""
    @State private var library = TemplateLibrary()
    @State private var search = ""
    @State private var editing: TemplateDraft?
    @State private var deleting: NginxTemplate?
    @State private var busy = false
    @Environment(\.locale) private var locale

    private var grid: RecordGrid {
        RecordGrid(columns: [
            .init(tr("Name"), weight: 60, minimum: 148),
            .init(tr("Parameters"), weight: 15, minimum: 88, numeric: true),
            .init(tr("Modified"), weight: 25, minimum: 124, numeric: true)
        ], actionsWidth: LayoutMetrics.rowActionSize)
    }

    var body: some View {
        VStack(spacing: Spacing.row) {
            PanelToolbar {
                SearchBox(query: $search, hint: tr("Search")).frame(minWidth: 140, maxWidth: 240)
            } trailing: {
                if busy || library.loading { ProgressView().controlSize(.small) }
                IconButton("arrow.clockwise", tr("Refresh")) { Task { await library.load(path: path) } }
                Button(tr("Import…")) { transfer(nil) }.buttonStyle(ActionStyle()).fixedSize()
                CreateButton(tr("New template")) { editing = TemplateDraft() }
            }
            TemplateDirectoryPicker(path: $path)
            if let error = library.error { Notice(text: error).lineLimit(3).help(error) }
            let rows = library.items.filter {
                search.isEmpty || ($0.template.name + " " + $0.template.metadata.description).localizedStandardContains(search)
            }
            RecordList(rows: rows, error: nil, loading: library.loading, filtered: !search.isEmpty,
                       emptyMessage: tr("Create or import an Nginx template on this Mac."), header: { grid.header }) { item in
                row(item)
            }
        }
        .disabled(busy || library.loading)
        .onChange(of: path) { search = "" }
        .task(id: path) { await library.load(path: path) }
        .sheet(item: $editing, onDismiss: { Task { await library.load(path: path) } }) { draft in
            TemplateEditor(draft: draft, store: library.store)
        }
        .alert(tr("Delete template?"), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
               presenting: deleting) { template in
            Button(tr("Cancel"), role: .cancel) {}
            Button(tr("Delete"), role: .destructive) {
                let store = library.store
                busy = true
                Task {
                    defer { busy = false }
                    do {
                        try await store.delete(template)
                        await library.load(path: path)
                    } catch { library.error = error.localizedDescription }
                }
            }
        } message: { template in
            Text(template.name + "\n" + tr("Existing sites will keep their configurations."))
        }
    }

    private func row(_ item: TemplateStore.Item) -> some View {
        let template = item.template
        let date = Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale)
        return grid.row(open: { editing = TemplateDraft(original: template) }) {
            HStack(spacing: Spacing.small) {
                Glyph(name: "doc.text", size: 33)
                VStack(alignment: .leading, spacing: Spacing.tight) {
                    Text(item.title).font(.rowTitle).help(item.title)
                    if !template.metadata.description.isEmpty {
                        Text(template.metadata.description).font(.detailText).foregroundStyle(Palette.muted)
                            .help(template.metadata.description)
                    }
                }
            }
            Text(String(template.parameters.count))
            Text(item.date, format: date).font(.detailText).foregroundStyle(Palette.muted)
        } commands: {
            MoreMenu(subject: template.name) {
                Button(tr("Edit template"), systemImage: "square.and.pencil") { editing = TemplateDraft(original: template) }
                Button(tr("Duplicate"), systemImage: "plus.square.on.square") {
                    var copy = template
                    copy.metadata.id = UUID()
                    copy.metadata.name += " · " + tr("Copy")
                    editing = TemplateDraft(copy: copy)
                }
                Button(tr("Export…"), systemImage: "square.and.arrow.up") { transfer(template) }
                Divider()
                Button(tr("Delete template"), systemImage: "trash", role: .destructive) { deleting = template }
            }
        }.recordInsets(template.metadata.description.isEmpty ? .singleLine : .detail)
    }

    private func transfer(_ template: NginxTemplate?) {
        busy = true
        let store = library.store
        Task {
            defer { busy = false }
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.canCreateDirectories = template != nil
            panel.message = template == nil ? tr("Select the folder containing template.json and nginx.conf.tpl.")
                : tr("Choose a destination for the template folder.")
            guard await panel.begin() == .OK, let url = panel.url else { return }
            do {
                if let template {
                    try await TemplateStore(path: url.path).save(template)
                    NSWorkspace.shared.activateFileViewerSelecting([url.appending(path: template.id.uuidString)])
                } else {
                    var copy = try await store.read(url)
                    copy.metadata.id = UUID()
                    editing = TemplateDraft(copy: copy)
                }
            } catch { library.error = error.localizedDescription }
        }
    }
}

struct TemplateDraft: Identifiable {
    var original: NginxTemplate?
    var copy: NginxTemplate?
    let id = UUID()
}
