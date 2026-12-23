import SwiftUI

extension VMViewModel {
    struct TemplateRow: Identifiable {
        struct ID: Hashable {
            let pool, template: String
        }
        let item: VMTemplate
        let pool: VMPool?
        let sectionTitle: String?
        var id: ID { ID(pool: item.pool, template: item.id) }
    }

    func templateRows(in data: VMInventory) -> [TemplateRow] {
        let pools = data.availablePools
        var rows: [TemplateRow] = []
        func append(_ items: [VMTemplate], title: String) {
            let first = rows.count
            for item in items {
                let pool = pools.first { $0.id == item.pool }
                guard matches([item.name, item.source, item.allocation, item.image, pool?.name ?? ""].joined(separator: " ")) else { continue }
                rows.append(TemplateRow(item: item, pool: pool, sectionTitle: rows.count == first ? title : nil))
            }
        }
        append(data.templates, title: tr("Saved on server"))
        append(VMTemplate.builtins, title: tr("Built-in presets"))
        return rows
    }
}

struct VMTemplatesView: View {
    @Environment(\.locale) private var locale
    @Bindable var vm: VMViewModel
    let data: VMInventory
    let blocked: Bool
    let submit: (VMRequest) -> Void

    var body: some View {
        let offline = data.machines.filter { $0.off && $0.persistent }
        let unavailable = blocked || data.availablePools.isEmpty
        PanelToolbar {
            SearchBox(query: $vm.query, hint: tr("Search")).frame(minWidth: 140, maxWidth: 240)
        } trailing: {
            Menu(tr("From VM")) {
                ForEach(offline) { machine in
                    Button(machine.name) { vm.open(.captureTemplate, guest: machine) }
                }
            }.fixedSize().controlSize(.large).disabled(unavailable || offline.isEmpty)
                .help(tr("Choose a powered-off VM to copy its disks."))
            CreateButton(tr("New template")) { vm.open(.newTemplate) }.disabled(unavailable)
        }
        if data.availablePools.isEmpty {
            Notice(text: tr("Choose an active directory pool in Storage."))
        } else if data.templates.isEmpty && vm.query.isEmpty {
            Text(tr("Save settings for repeat installations or copy the disks of a powered-off VM."))
                .font(.panelText).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        }
        let grid = RecordGrid(columns: [
            .init(tr("Name"), weight: 45, minimum: 155),
            .init(tr("Resources"), weight: 55, minimum: 372)
        ], actionsWidth: LayoutMetrics.rowActionsWidth(2))
        RecordList(rows: vm.templateRows(in: data), error: nil, loading: vm.feed.loading,
                   filtered: !vm.query.isEmpty, sectionTitle: \.sectionTitle) { row in
            let item = row.item
            grid.row {
                HStack(spacing: Spacing.small) {
                    Glyph(name: item.hasDisks ? "externaldrive.fill" : item.mode == "cloud" ? "cloud" : "square.stack.3d.up",
                          color: item.hasDisks ? Palette.purple : Palette.accent)
                    VStack(alignment: .leading, spacing: Spacing.tight) {
                        Text(item.name).font(.rowTitle).help(item.name)
                        Text(item.source).foregroundStyle(Palette.muted).font(.detailText).help(item.source)
                    }
                }
                VStack(alignment: .leading, spacing: Spacing.tight) {
                    Text(item.allocation).lineLimit(2).fixedSize(horizontal: false, vertical: true).help(item.allocation)
                    if let pool = row.pool {
                        let description = location(item, pool)
                        Text(description).font(.detailText).foregroundStyle(Palette.muted).truncationMode(.middle)
                            .help(description + "\n" + (item.image.isEmpty ? pool.path : item.image))
                    }
                }
            } commands: {
                HStack(spacing: Spacing.tight) {
                    IconButton("plus", tr("New VM"), subject: item.name) {
                        vm.editor = item.draft(.create, inventory: data, preferredPool: vm.poolID)
                    }.disabled(unavailable || !data.kvm)
                    MoreMenu(subject: item.name) {
                        if item.builtin {
                            Button(tr("Customize and save")) {
                                vm.editor = item.draft(.newTemplate, inventory: data, preferredPool: vm.poolID)
                            }
                        } else {
                            Button(tr("Edit template")) {
                                vm.editor = item.draft(.editTemplate, inventory: data, preferredPool: vm.poolID)
                            }
                            Button(tr("Delete template"), role: .destructive) {
                                submit(item.draft(.deleteTemplate, inventory: data, preferredPool: vm.poolID))
                            }
                        }
                    }.disabled(unavailable)
                }
            }.recordInsets(.detail)
        }
    }

    private func location(_ item: VMTemplate, _ pool: VMPool) -> String {
        var labels = [pool.name]
        if item.hasDisks { labels.append(Format.bytes(item.bytes)) }
        if !item.image.isEmpty { labels.append((item.image as NSString).lastPathComponent) }
        let format = Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale)
        labels.append(Date(timeIntervalSince1970: item.date).formatted(format))
        return labels.joined(separator: " · ")
    }
}
