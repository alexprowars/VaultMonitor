import SwiftUI

extension VMView {
    @ViewBuilder func templates(_ data: VMInventory) -> some View {
        let offline = data.machines.filter { $0.off && $0.persistent }
        let unavailable = blocked || data.availablePools.isEmpty
        HStack(spacing: Spacing.control) {
            Button { vm.open(.newTemplate) } label: {
                Label(tr("New template"), systemImage: "plus")
            }.buttonStyle(ActionStyle(primary: true)).disabled(unavailable)
            Menu(tr("From VM")) {
                ForEach(offline) { machine in
                    Button(machine.name) { vm.open(.captureTemplate, guest: machine) }
                }
            }.fixedSize().controlSize(.large).disabled(unavailable || offline.isEmpty)
                .help(tr("Choose a powered-off VM to copy its disks."))
            Spacer(minLength: 0)
            SearchBox(query: $vm.query, hint: tr("Search")).frame(maxWidth: 200)
        }
        if data.availablePools.isEmpty {
            Notice(text: tr("Choose an active directory pool in Storage."))
        }
        let saved = data.templates.filter { matchesTemplate($0, data) }
        let standard = VMTemplate.builtins.filter { matchesTemplate($0, data) }
        if saved.isEmpty && standard.isEmpty {
            PanelMessage(message: tr("No entries")).panel()
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Spacing.row) {
                    if !saved.isEmpty || vm.query.isEmpty {
                        SectionLabel(tr("Saved on server"))
                        if saved.isEmpty {
                            HStack(spacing: Spacing.row) {
                                Glyph(name: "square.stack.3d.up", color: Palette.muted, size: 34)
                                Text(tr("Save settings for repeat installations or copy the disks of a powered-off VM."))
                                    .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                            }.padding(Spacing.row).panel()
                        } else {
                            templateGroup(saved, data)
                        }
                    }
                    if !standard.isEmpty {
                        SectionLabel(tr("Built-in presets"))
                        templateGroup(standard, data)
                    }
                }
            }
        }
    }

    private func matchesTemplate(_ item: VMTemplate, _ data: VMInventory) -> Bool {
        let pool = data.availablePools.first { $0.id == item.pool }?.name ?? ""
        return vm.matches([item.name, item.source, item.allocation, item.image, pool].joined(separator: " "))
    }

    private func templateGroup(_ rows: [VMTemplate], _ data: VMInventory) -> some View {
        VStack(spacing: 0) {
            ForEach(rows) { item in
                if item.id != rows.first?.id { Divider().padding(.leading, Spacing.row) }
                HStack(spacing: Spacing.row) {
                    Glyph(name: item.hasDisks ? "externaldrive.fill" : item.mode == "cloud" ? "cloud" : "square.stack.3d.up",
                          color: item.hasDisks ? Palette.purple : Palette.accent, size: 35)
                    VStack(alignment: .leading, spacing: Spacing.tight) {
                        HStack(spacing: Spacing.compact) {
                            Text(item.name).font(.headline).help(item.name)
                            Text(item.source).foregroundStyle(Palette.muted).font(.detailLabel)
                        }
                        Text(item.allocation).foregroundStyle(Palette.muted).help(item.allocation)
                        if let pool = data.availablePools.first(where: { $0.id == item.pool }) {
                            Text(location(item, pool)).font(.detailText).foregroundStyle(Palette.muted)
                                .truncationMode(.middle).help(item.image.isEmpty ? pool.path : item.image)
                        }
                    }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    Button(tr("New VM")) {
                        vm.editor = item.draft(.create, inventory: data, preferredPool: vm.poolID)
                    }.buttonStyle(ActionStyle()).disabled(blocked || !data.kvm || data.availablePools.isEmpty)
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
                    }.disabled(blocked || data.availablePools.isEmpty)
                }.padding(Spacing.row)
            }
        }.panel()
    }

    private func location(_ item: VMTemplate, _ pool: VMPool) -> String {
        var labels = [pool.name]
        if item.hasDisks { labels.append(Format.bytes(item.bytes)) }
        if !item.image.isEmpty { labels.append((item.image as NSString).lastPathComponent) }
        labels.append(Date(timeIntervalSince1970: item.date).formatted(date: .abbreviated, time: .shortened))
        return labels.joined(separator: " · ")
    }
}
