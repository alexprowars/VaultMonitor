import SwiftUI

struct VMPinning: View {
    @Binding var tuning: VMTuning
    let cpu: Int
    let report: VMResourceInfo
    @State private var selected = -1
    private var cores: [VMPhysicalCore] { report.host.cores }
    private var count: Int { min(256, max(1, cpu)) }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.control) {
            HStack(spacing: Spacing.compact) {
                Picker(tr("CPU pinning"), selection: $selected) {
                    Text(tr("All vCPUs")).tag(-1)
                    ForEach(0..<count, id: \.self) { i in
                        Text("vCPU \(i) · " + assignment(i)).tag(i)
                    }
                }.labelsHidden().controlSize(.large).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                if report.editable && !report.locked.contains("pins") {
                    Button(tr("One core per vCPU")) {
                        tuning.pins = cores.prefix(count).map(\.threads)
                    }.buttonStyle(ActionStyle()).disabled(cpu < 1 || cpu > cores.count || cpu > 256)
                    Button(tr("Reset all")) { tuning.pins = [] }.buttonStyle(ActionStyle()).disabled(tuning.pins.isEmpty)
                }
            }
            if report.locked.contains("pins") {
                Notice(text: tr("Advanced libvirt settings are preserved. Some fields are read-only."))
            } else if cores.isEmpty {
                Notice(text: tr("Host CPU topology is unavailable."))
            } else {
                if report.editable {
                    Text(tr("Select a core or individual threads. Unassigned vCPUs can run anywhere. Pinning does not reserve a core."))
                        .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    SectionLabel(tr("Physical cores") + " · \(cores.count)")
                    Spacer()
                    Text(tr("Pinned") + " · \(tuning.pinned) / \(count) vCPU").font(.detailLabel).foregroundStyle(Palette.muted)
                }
                let sockets = Set(cores.map(\.socket))
                ForEach(sockets.sorted(), id: \.self) { socket in
                    if sockets.count > 1 { Text(tr("Socket") + " \(socket)").font(.groupHeading) }
                    let grid = cores.contains { $0.threads.count > 2 } ? GridItem(.flexible()) : GridItem(.adaptive(minimum: 150), spacing: 8)
                    LazyVGrid(columns: [grid], spacing: 8) {
                        ForEach(cores.filter { $0.socket == socket }) { core in
                            HStack(spacing: Spacing.tight) {
                                chip(tr("Core") + " \(core.core)", core.threads, core: true)
                                ForEach(core.threads, id: \.self) { thread in
                                    chip(String(thread), [thread], core: false)
                                }
                            }.padding(Spacing.tight).panel(Palette.field, radius: 8)
                        }
                    }.disabled(!report.editable)
                }
            }
        }.onChange(of: cpu) { if selected >= count { selected = -1 } }
    }

    private func assignment(_ i: Int) -> String {
        let threads = tuning.bindingForCPU(i)
        if threads.isEmpty { return tr("Any thread") }
        return threads.prefix(8).map(String.init).joined(separator: ", ") + (threads.count > 8 ? " …" : "")
    }

    private func chip(_ title: String, _ threads: [Int], core: Bool) -> some View {
        let selection = tuning.pinSelection(threads, at: selected, cpuCount: count)
        return Button {
            tuning.togglePins(threads, at: selected, cpuCount: count)
        } label: {
            Text(title).lineLimit(1).minimumScaleFactor(0.8).font(core ? .controlLabel : .codeDetail)
                .foregroundStyle(selection == .all ? Palette.onAccent : Palette.text)
                .frame(minWidth: core ? 62 : 28, maxWidth: .infinity, minHeight: 26)
                .background(selection == .all ? Palette.accent : selection == .some ? Palette.accent.opacity(0.14) :
                    core ? Color.clear : Palette.panel, in: RoundedRectangle(cornerRadius: 5))
                .overlay(alignment: .bottom) {
                    if selection == .some { Capsule().fill(Palette.accent).frame(width: 14, height: 2) }
                }
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .help((core ? title + " · " : "") + tr("Threads") + " " + threads.map(String.init).joined(separator: ", "))
            .accessibilityAddTraits(selection == .all ? .isSelected : [])
    }
}
