import SwiftUI

struct SiteDetails: View {
    let connection: SSHSession
    @Bindable var vm: SiteDetailsModel
    @Environment(Workspace.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.panel) {
            HStack {
                Glyph(name: "globe", size: 37)
                VStack(alignment: .leading, spacing: 2) {
                    Text(vm.report.value?.domains.first ?? vm.site.id).font(.dialogTitle)
                    Text(vm.site.path).font(.codeText).foregroundStyle(Palette.muted).textSelection(.enabled)
                }.lineLimit(1).truncationMode(.middle)
                Spacer()
                StateLabel(text: vm.site.enabled ? tr("Enabled") : tr("Disabled"),
                           color: vm.site.enabled ? Palette.green : Palette.muted)
            }
            if let error = vm.report.error { Notice(text: error) }
            else if let data = vm.report.value {
                if let root = data.root { Label(root, systemImage: "folder").textSelection(.enabled) }
                php(data)
                statistics(data)
            } else { ProgressView().frame(maxWidth: .infinity, minHeight: 190) }
            if let issue = vm.issue { Notice(text: issue) }
            HStack {
                Text(tr("Updated every 30 seconds")).font(.caption).foregroundStyle(Palette.muted)
                Spacer()
                Button(tr("Done")) { dismiss() }.buttonStyle(ActionStyle(primary: true)).keyboardShortcut(.cancelAction)
            }
        }
        .sheetBody(width: 656)
        .task { await vm.load(on: connection) }
        .modifier(ConfirmSheetAction(action: $vm.pending, connection: connection))
    }

    private func php(_ data: SiteReport) -> some View {
        VStack(alignment: .leading, spacing: Spacing.control) {
            HStack {
                Text("PHP-FPM").font(.headline)
                if let current = data.targets.first(where: { $0.endpoint == data.endpoint }) {
                    Text(current.title).fontWeight(.medium).foregroundStyle(Palette.accent)
                }
                Spacer()
                if let endpoint = data.endpoint { Text(endpoint).font(.codeText).lineLimit(1).truncationMode(.middle) }
            }
            if let endpoint = data.endpoint {
                HStack {
                    Picker(tr("PHP version and pool"), selection: $vm.selected) {
                        Text(tr("Select a pool")).tag("")
                        ForEach(data.targets) { pool in
                            Text(pool.title + (pool.live == false ? " · " + tr("Stopped") : ""))
                                .tag(pool.id).disabled(pool.live == false || pool.endpoint == endpoint)
                        }
                    }.labelsHidden()
                    Button(tr("Switch PHP")) { vm.propose(data, changePHP: true) }
                        .buttonStyle(ActionStyle()).disabled(model.changing || !data.targets.contains {
                            $0.id == vm.selected && $0.endpoint != endpoint && $0.live != false
                        })
                }
            } else {
                Text(tr("Automatic switching needs one domain and one direct fastcgi_pass. Use the editor for static or complex sites."))
                    .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
        }.padding(Spacing.row).panel()
    }

    private func statistics(_ data: SiteReport) -> some View {
        let stats = data.statistics
        return VStack(alignment: .leading, spacing: Spacing.row) {
            HStack {
                Text(tr("HTTP statistics")).font(.headline)
                Spacer()
                if let path = stats.path { Text(path).font(.codeText).foregroundStyle(Palette.muted).lineLimit(1).truncationMode(.middle) }
            }
            if let explanation = stats.explanation {
                Text(explanation).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                if data.canLog {
                    Button(tr("Enable site statistics")) { vm.propose(data, changePHP: false) }
                        .buttonStyle(ActionStyle()).disabled(model.changing)
                }
            } else if let counts = stats.counts, counts.count == 5 {
                HStack {
                    metric(tr("Requests"), String(stats.count))
                    metric(tr("Traffic"), Format.bytes(Double(stats.bytes ?? 0)))
                    metric("4xx", String(counts[3]))
                    metric("5xx", String(counts[4]))
                }
                let colors = [Palette.muted, Palette.green, Palette.blue, Palette.amber, Palette.red]
                GeometryReader { frame in
                    HStack(spacing: 0) {
                        ForEach(0..<5, id: \.self) { i in
                            colors[i].frame(width: frame.size.width * CGFloat(counts[i]) / CGFloat(max(stats.count, 1)))
                        }
                    }
                }.frame(height: 7).background(Palette.field).clipShape(Capsule())
                HStack {
                    ForEach(0..<5, id: \.self) { i in
                        StatusDot(color: colors[i])
                        Text("\(i+1)xx · \(counts[i])").monospacedDigit()
                        Spacer(minLength: 0)
                    }
                }.font(.caption)
                Text(tr("Response body bytes · Up to 10,000 recent entries or 8 MB from the current log.") +
                     (stats.hasExclusions == true ? " " + tr("Requests excluded by access_log off are not counted.") : "") +
                     ((stats.skipped ?? 0) > 0 ? " " + tr("Unrecognized lines were skipped.") : ""))
                    .font(.caption).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
        }.padding(Spacing.row).panel()
    }

    private func metric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: Spacing.tight) {
            Text(label).font(.controlLabel).foregroundStyle(Palette.muted)
            Text(value).font(.dialogTitle).monospacedDigit()
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
