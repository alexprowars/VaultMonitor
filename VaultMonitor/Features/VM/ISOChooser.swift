import SwiftUI

struct ISOChooser: View {
    let connection: SSHSession
    let vm: VMViewModel
    let pool: VMPool
    @Environment(Workspace.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var source: ISOSource = .debian
    @State var catalog = Feed<ISOCatalog>()
    @State private var refresh = UUID()
    @State private var selected: ISOCatalog.Image?
    @State private var catalogName = ""
    @State var link = ""
    @State var customName = ""
    @State private var checksum = ""

    private var custom: Bool { source == .url }
    private var filename: String { custom ? customName : catalogName }
    private var currentPool: VMPool? {
        vm.feed.value?.availablePools.first { $0.id == pool.id && $0.stamp == pool.stamp && $0.path == pool.path }
    }
    private var request: ISORequest? {
        guard let currentPool else { return nil }
        if custom { return ISORequest(pool: currentPool, url: link, name: customName, sha256: checksum) }
        guard let selected, !catalog.loading, catalog.error == nil else { return nil }
        return ISORequest(pool: currentPool, url: selected.url, name: catalogName, sha256: selected.sha256, size: selected.size)
    }

    private var problem: String? {
        guard let currentPool, vm.feed.error == nil else {
            return tr("The volume or storage pool changed. Check its mount and refresh.")
        }
        if custom && !link.isEmpty && ISORequest.link(link) == nil {
            return tr("Use a public HTTP or HTTPS link without credentials. Check the URL and redirects.")
        }
        if !filename.isEmpty && !ISORequest.validName(filename) {
            return tr("Enter a file name ending in .iso without folder separators.")
        }
        if custom && !checksum.isEmpty && !ISORequest.validChecksum(checksum.trimmingCharacters(in: .whitespacesAndNewlines)) {
            return tr("SHA-256 must contain 64 hexadecimal characters.")
        }
        if vm.feed.value?.files.contains(where: { $0.pool == pool.id && $0.name == filename }) == true {
            return tr("This name already exists. Choose a different file name.")
        }
        if !custom, let size = selected?.size, Double(size) > currentPool.available {
            return tr("Insufficient space in this storage pool.")
        }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.panel) {
            HStack(spacing: Spacing.row) {
                Glyph(name: "arrow.down.circle")
                VStack(alignment: .leading, spacing: 3) {
                    Text(tr("Download ISO")).font(.dialogTitle)
                    Text(connection.server.name + " · " + pool.path).foregroundStyle(Palette.muted)
                        .lineLimit(1).truncationMode(.middle).help(pool.path)
                }
                Spacer()
                Text(Format.bytes(currentPool?.available ?? pool.available) + " " + tr("available"))
                    .foregroundStyle(Palette.muted).monospacedDigit().fixedSize()
            }
            Picker(tr("Source"), selection: $source) {
                ForEach(ISOSource.allCases) { Text($0.title).tag($0) }
            }.panelTabStyle()
            if custom {
                Field(label: tr("Direct ISO link")) {
                    TextField(text: $link, prompt: Text(verbatim: "https://example.org/installer.iso")) {
                        Text(tr("Direct ISO link"))
                    }.formField().onChange(of: link) { old, new in
                        if customName.isEmpty || customName == ISORequest.suggestedName(old) {
                            customName = ISORequest.suggestedName(new)
                        }
                    }
                }
            } else {
                catalogList
            }
            if custom || selected != nil {
                Field(label: tr("File name")) {
                    TextField("installer.iso", text: custom ? $customName : $catalogName).formField()
                }
                if custom {
                    Field(label: tr("SHA-256 (optional)")) {
                        TextField(tr("Checksum from the publisher"), text: $checksum).font(.codeDetail).formField()
                    }
                } else if let selected {
                    VStack(alignment: .leading, spacing: Spacing.small) {
                        Label(tr("Automatic SHA-256 verification"), systemImage: "checkmark.shield")
                            .font(.controlLabel)
                        Text(selected.sha256).font(.codeDetail).foregroundStyle(Palette.muted).textSelection(.enabled)
                    }
                }
            }
            if let problem {
                Notice(text: problem)
            } else if custom {
                Text(tr("Use a public HTTP or HTTPS link. Without a checksum, only the image format and transfer size can be checked."))
                    .fixedSize(horizontal: false, vertical: true).foregroundStyle(Palette.muted)
            }
            Divider()
            HStack(spacing: Spacing.row) {
                Button(tr("Cancel")) { dismiss() }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
                Spacer()
                Text(tr("Keep the SSH session connected.")).font(.detailText).foregroundStyle(Palette.muted)
                Button(tr("Download to server")) { start() }.buttonStyle(ActionStyle(primary: true)).keyboardShortcut(.defaultAction)
                    .disabled(request == nil || problem != nil || model.changing || vm.downloading || vm.feed.value?.writable != true)
            }
        }
        .sheetBody(width: 600)
        .task(id: source.rawValue + refresh.uuidString) {
            let distro = source
            selected = nil
            catalog.reset()
            guard !custom else { return }
            await catalog.poll { try await distro.catalog(on: connection) }
            if !Task.isCancelled, let first = catalog.value?.images.first { select(first) }
        }
    }

    @ViewBuilder private var catalogList: some View {
        VStack(alignment: .leading, spacing: Spacing.small) {
            HStack {
                SectionLabel(tr("Official images") + " · x86-64")
                Spacer()
                if catalog.value?.partial == true {
                    Text(tr("Some images are unavailable.")).foregroundStyle(Palette.amber).font(.detailText)
                }
                IconButton("arrow.clockwise", tr("Refresh")) { refresh = UUID() }.disabled(catalog.loading)
            }
            if let error = catalog.error {
                Notice(text: error)
            } else if let list = catalog.value {
                VStack(spacing: 0) {
                    ForEach(list.images) { image in
                        let chosen = selected?.id == image.id
                        Button { select(image) } label: {
                            HStack(spacing: Spacing.control) {
                                Image(systemName: chosen ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(chosen ? Palette.accent : Palette.muted).font(.smallSymbol)
                                Text(source.title + " " + image.version).font(.itemLabel)
                                Text(image.edition).foregroundStyle(Palette.muted)
                                Spacer()
                                if let size = image.size { Text(Format.bytes(Double(size))).monospacedDigit() }
                            }
                            .padding(.horizontal, Spacing.row).frame(height: 36)
                            .background(chosen ? Palette.selection : .clear).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected : [])
                    }
                }.clipShape(RoundedRectangle(cornerRadius: 9)).panel(Palette.field, radius: 9)
                if let selected {
                    Text(selected.url).font(.codeDetail).foregroundStyle(Palette.muted).lineLimit(1)
                        .truncationMode(.middle).textSelection(.enabled).help(selected.url)
                }
            } else {
                ProgressView(tr("Loading official images…")).controlSize(.small).frame(maxWidth: .infinity, minHeight: 95)
            }
        }
    }

    private func select(_ image: ISOCatalog.Image) {
        selected = image
        catalogName = image.name
    }

    private func start() {
        guard let request, problem == nil, !model.changing, !vm.downloading, vm.feed.value?.writable == true,
              model.session === connection, !model.access.locked else { return }
        vm.query = ""
        vm.isoDownload = ISODownload(request, on: connection) { [weak model, weak vm] in
            guard let model, model.session === connection, let vm, [.images, .storage, .agent].contains(vm.section) else { return }
            model.refreshID = UUID()
        }
        dismiss()
    }
}

struct ISODownloadBar: View {
    let download: ISODownload
    let clear: () -> Void

    var body: some View {
        HStack(spacing: Spacing.row) {
            Glyph(name: "opticaldisc", size: 32)
            VStack(alignment: .leading, spacing: Spacing.small) {
                HStack(spacing: Spacing.control) {
                    Text(download.name).font(.controlLabel).lineLimit(1).truncationMode(.middle)
                        .help(download.directory + "/" + download.name)
                    Spacer(minLength: 0)
                    summary
                }
                switch download.status {
                case .running:
                    if let progress = download.progress, let total = progress.total, total > 0 {
                        ProgressView(value: Double(progress.bytes), total: Double(total)).progressViewStyle(.linear)
                    } else {
                        ProgressView().progressViewStyle(.linear).controlSize(.small)
                    }
                case .complete:
                    if let digest = download.progress?.sha256 {
                        Text("SHA-256  " + digest).font(.codeDetail).foregroundStyle(Palette.muted)
                            .lineLimit(1).truncationMode(.middle).textSelection(.enabled).help(digest)
                    }
                case .failed(let message):
                    Text(message).foregroundStyle(Palette.red).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                case .cancelled: EmptyView()
                }
            }
            if download.status == .running {
                Button(tr("Cancel")) { download.cancel() }.buttonStyle(ActionStyle())
            } else {
                IconButton("xmark", tr("Clear completed"), action: clear)
            }
        }.padding(Spacing.row).panel()
    }

    @ViewBuilder private var summary: some View {
        switch download.status {
        case .running:
            if let p = download.progress {
                let bytes = Format.bytes(Double(p.bytes))
                let total = p.total.map { " / " + Format.bytes(Double($0)) } ?? ""
                let percent = p.total.flatMap { $0 > 0 ? Format.percent(100 * Double(p.bytes) / Double($0)) + "  ·  " : nil }
                Text((percent ?? "") + bytes + total + "  ·  " + Format.rate(p.rate)).monospacedDigit().font(.detailText).fixedSize()
            } else {
                Text(tr("Connecting…")).foregroundStyle(Palette.muted)
            }
        case .complete:
            StateLabel(text: download.checkingHash ? tr("SHA-256 verified") : tr("Downloaded without checksum verification"),
                       color: download.checkingHash ? Palette.green : Palette.amber)
        case .failed: StateLabel(text: tr("Failed"), color: Palette.red)
        case .cancelled: StateLabel(text: tr("Cancelled"), color: Palette.muted)
        }
    }
}
