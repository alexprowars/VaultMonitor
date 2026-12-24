import SwiftUI

struct VMDiskTools: View {
    let connection: SSHSession
    let vm: VMViewModel
    let target: VMDiskTarget
    @Environment(Workspace.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var feed = Feed<VMDiskInfo>()
    @State var mode: VMDiskMode = .compact
    @State private var output = ""
    @State private var compressed = false
    @State private var switchGuest = true
    @State private var confirm = false
    @State private var refresh = UUID()

    private var request: VMDiskRequest? {
        guard let info = feed.value, !feed.loading, feed.error == nil else { return nil }
        return target.operation(info, mode: mode, output: output, compressed: compressed, switchGuest: switchGuest)
    }

    private var canStart: Bool {
        guard !model.changing, !vm.diskBusy, vm.feed.error == nil, let data = vm.feed.value, data.writable,
              let request, data.availablePools.contains(where: {
                  $0.id == request.pool && $0.stamp == request.poolStamp
              }) else { return false }
        return request.id.isEmpty || data.machines.contains { $0.id == request.id && $0.stamp == request.stamp && $0.off }
    }

    private var nameTaken: Bool {
        mode == .convert && vm.feed.value?.files.contains { $0.pool == target.request.pool && $0.name == output } == true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.panel) {
            HStack(spacing: Spacing.row) {
                Glyph(name: "internaldrive")
                VStack(alignment: .leading, spacing: 3) {
                    Text(tr("Disk tools")).font(.dialogTitle)
                    Text([target.guestName, target.filename].compactMap { $0 }.joined(separator: " · "))
                        .lineLimit(1).truncationMode(.middle).foregroundStyle(Palette.muted).help(target.request.image)
                }
                Spacer()
                if let info = feed.value {
                    Text(mode == .convert ? info.format.title + " → " + info.format.other.title : info.format.title)
                        .font(.controlLabel).fixedSize()
                }
            }
            if let error = feed.error {
                Notice(text: error)
                Button(tr("Refresh")) { refresh = UUID() }.buttonStyle(ActionStyle())
            } else if let info = feed.value {
                HStack(spacing: Spacing.row) {
                    amount(tr("Virtual size"), info.virtual)
                    Divider()
                    amount(tr("On disk"), info.allocated)
                    Divider()
                    amount(tr("Free in pool"), info.available)
                }.fixedSize(horizontal: false, vertical: true).padding(Spacing.row).panel()
                PanelTabs(selection: $mode, values: info.modes, label: tr("Action")) { $0.title }
                Text(mode.explanation).fixedSize(horizontal: false, vertical: true)
                if mode == .convert {
                    conversion(info)
                } else {
                    Text(tr("Only a smaller verified copy will replace the file. The virtual size stays the same."))
                        .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                }
                let raw = mode == .convert ? info.format.other == .raw : info.format == .raw
                let estimate = raw ? info.virtual : info.estimate
                Label {
                    Text((raw ? tr("Temporary space up to") : tr("Estimated space before compression")) + " " + Format.bytes(estimate))
                        .monospacedDigit()
                } icon: {
                    Image(systemName: estimate > info.available ? "exclamationmark.triangle" : "internaldrive")
                }.font(.detailText).foregroundStyle(estimate > info.available ? Palette.amber : Palette.muted)
            } else {
                ProgressView(tr("Checking source disk…")).frame(maxWidth: .infinity, minHeight: 100)
            }
            Divider()
            HStack(spacing: Spacing.row) {
                DraftCancel(dirty: compressed || !switchGuest || output != (feed.value?.suggestion ?? ""))
                Spacer()
                Text(tr("Keep SSH connected.")).font(.detailText).foregroundStyle(Palette.muted)
                Button(mode.title) { confirm = true }
                    .buttonStyle(ActionStyle(primary: true)).keyboardShortcut(.defaultAction)
                    .disabled(!canStart || nameTaken)
            }
        }
        .sheetBody(width: 560)
        .task(id: refresh) {
            await feed.poll { try await target.inspect(connection) }
            if let info = feed.value { output = info.suggestion }
        }
        .alert(mode.title + "?", isPresented: $confirm) {
            Button(tr("Cancel"), role: .cancel) {}
            Button(mode.title) {
                Task {
                    do { try await model.authorize(mode.title, on: connection); start() }
                    catch { feed.error = error.localizedDescription }
                }
            }
        } message: {
            if let request {
                Text(confirmation(request))
            }
        }
    }

    private func amount(_ label: String, _ bytes: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.detailText).foregroundStyle(Palette.muted)
            Text(Format.bytes(bytes)).font(.groupHeading).monospacedDigit()
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func conversion(_ info: VMDiskInfo) -> some View {
        VStack(alignment: .leading, spacing: Spacing.control) {
            Field(label: tr("File name")) {
                TextField(tr("File name"), text: $output).formField()
            }
            if nameTaken {
                Text(tr("This name already exists. Choose a different file name.")).foregroundStyle(Palette.red)
            } else if request == nil {
                Text(tr("Enter a new file name ending in") + " ." + info.format.other.rawValue).foregroundStyle(Palette.red)
            }
            if info.format.other == .qcow2 {
                Toggle(tr("Compress QCOW2 during conversion"), isOn: $compressed)
            }
            if let guest = target.guestName {
                Toggle(isOn: $switchGuest) {
                    Text(tr("Connect the new disk to") + " " + guest + " · " + target.request.device)
                        .lineLimit(1).truncationMode(.middle)
                }
            }
        }
    }

    private func confirmation(_ request: VMDiskRequest) -> String {
        if mode == .convert {
            let switchText = request.switchGuest ? tr("The VM will use the new disk on its next boot.") :
                                                  tr("Existing disk connections will stay unchanged.")
            return [request.image, "→ " + request.destination, mode.explanation, switchText].joined(separator: "\n")
        }
        return request.image + "\n" + tr("Only a smaller verified copy will replace the file. The virtual size stays the same.")
    }

    private func start() {
        guard canStart, !nameTaken, let request, model.session === connection, !model.access.locked else { return }
        vm.diskJob = VMDiskJob(request, on: connection) { [weak model] in
            guard let model, model.session === connection else { return }
            model.refreshID = UUID()
        }
        dismiss()
    }
}

struct VMDiskJobBar: View {
    let job: VMDiskJob
    let clear: () -> Void
    private var stage: VMDiskEvent.Stage { job.progress?.stage ?? .checking }

    var body: some View {
        HStack(spacing: Spacing.row) {
            Glyph(name: "internaldrive", size: 32)
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text((job.request.destination as NSString).lastPathComponent).font(.groupHeading)
                        .lineLimit(1).truncationMode(.middle).help(job.request.destination)
                    Spacer()
                    if job.running && !job.cancelled {
                        Text(stage.title).font(.detailText).foregroundStyle(Palette.muted)
                        if let value = job.progress?.percent, stage == .writing || stage == .comparing {
                            Text("\(value)%").monospacedDigit()
                        }
                    }
                }
                if job.cancelled {
                    Text(tr("Disk operation cancelled.")).foregroundStyle(Palette.muted)
                } else if job.running {
                    if let percent = job.progress?.percent, stage == .writing || stage == .comparing {
                        ProgressView(value: Double(percent), total: 100).progressViewStyle(.linear)
                    } else {
                        ProgressView().progressViewStyle(.linear).controlSize(.small)
                    }
                } else if let error = job.error {
                    Text(error).foregroundStyle(Palette.red).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                } else if let result = job.progress, let before = result.before, let after = result.after {
                    outcome(result, before, after)
                }
            }
            if job.running {
                Button(tr("Cancel")) { job.cancel() }.buttonStyle(ActionStyle()).disabled(!job.cancellable)
            } else {
                IconButton("xmark", tr("Clear completed"), action: clear)
            }
        }.padding(Spacing.row).panel()
    }

    @ViewBuilder private func outcome(_ result: VMDiskEvent, _ before: Double, _ after: Double) -> some View {
        if job.request.mode == .convert {
            Text(tr("Verified copy") + " · " + Format.bytes(after) + " · " +
                 (result.switched == true ? tr("New disk connected") : tr("Original disk kept")))
                .foregroundStyle(Palette.green)
            if job.request.switchGuest && result.switched != true {
                Text(tr("Could not switch the VM to the copy. Both files are available in the pool."))
                    .foregroundStyle(Palette.amber).fixedSize(horizontal: false, vertical: true)
            }
        } else if result.changed == true {
            Text(Format.bytes(before) + " → " + Format.bytes(after) + " · " + tr("Space reclaimed") + " " + Format.bytes(before - after))
                .monospacedDigit().foregroundStyle(Palette.green)
        } else {
            Text(tr("No space savings. The original disk was kept.")).foregroundStyle(Palette.muted)
        }
    }
}
