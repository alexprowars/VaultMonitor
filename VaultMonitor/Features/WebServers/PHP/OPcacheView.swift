import SwiftUI

struct OPcacheView: View {
    let connection: SSHSession
    let version: PHPInstallation
    @Bindable var vm: OPcacheModel
    @Environment(Workspace.self) private var model

    var body: some View {
        let options = (vm.endpoints.value ?? []).filter { $0.version == version.id }
        VStack(alignment: .leading, spacing: Spacing.row) {
            if let error = vm.endpoints.error { Notice(text: error) }
            else if let choice = options.first(where: { $0.id == vm.selected }) ?? options.first(where: { $0.live == true }) ?? options.first {
                HStack {
                    Picker(tr("Pool"), selection: Binding(get: { choice.id }, set: { vm.selected = $0 })) {
                        ForEach(options) { Text($0.name).tag($0.id) }
                    }.fittedPicker(maxWidth: 200)
                    Text(choice.endpoint).font(.codeText).foregroundStyle(Palette.muted).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    if vm.snapshot.loading { ProgressView().controlSize(.small) }
                    Button(tr("Reset OPcache")) { model.propose { try OPcacheRequest(choice, reset: true).reset() } }
                        .buttonStyle(ActionStyle()).disabled(model.changing || vm.snapshot.value?.enabled != true || vm.snapshot.error != nil)
                }
                .task(id: choice.id + model.refreshID.uuidString) {
                    await vm.monitor(choice, on: connection, revision: model.refreshID)
                }
                if let error = vm.snapshot.error { Notice(text: error) }
                else if let sample = vm.snapshot.value {
                    if sample.enabled {
                        ScrollView {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 165), spacing: 10)], spacing: 10) {
                                metric(tr("Hit rate"), Format.percent(sample.ratio))
                                metric(tr("Cached scripts"), String(sample.scripts ?? 0))
                                metric(tr("Keys"), "\(sample.keys ?? 0) / \(sample.capacity ?? 0)")
                                metric(tr("Used memory"), Format.bytes(sample.used ?? 0))
                                metric(tr("Free memory"), Format.bytes(sample.free ?? 0))
                                metric(tr("Wasted memory"), Format.bytes(sample.wasted ?? 0))
                                metric(tr("Hits"), String(sample.hits ?? 0))
                                metric(tr("Misses"), String(sample.misses ?? 0))
                            }
                            if sample.full == true { Notice(text: tr("The cache is full.")) }
                            if sample.pending == true { Notice(text: tr("Cache restart pending.")) }
                        }
                    } else { Notice(text: tr("OPcache is disabled or its status API is restricted for this pool.")) }
                }
            } else if vm.endpoints.loading { ProgressView() }
            else { Notice(text: tr("No local pool socket or loopback endpoint found.")) }
            Spacer(minLength: 0)
            Text(tr("Shared PHP-FPM cache · Updated every 10 seconds via FastCGI."))
                .font(.detailText).foregroundStyle(Palette.muted)
        }.task(id: version.id + model.refreshID.uuidString) {
            await vm.loadTargets(version.id, on: connection, revision: model.refreshID)
        }
    }

    private func metric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: Spacing.compact) {
            Text(label).font(.controlLabel).foregroundStyle(Palette.muted)
            Text(value).font(.dialogTitle).monospacedDigit()
        }.frame(maxWidth: .infinity, alignment: .leading).padding(Spacing.row).panel()
    }
}
