import SwiftUI

enum VMResourceTab: CaseIterable {
    case hardware, pinning, priorities, disks, network

    var title: String {
        switch self {
        case .hardware: tr("Hardware")
        case .pinning: tr("CPU pinning")
        case .priorities: tr("Priorities")
        case .disks: tr("Disks")
        case .network: tr("Network")
        }
    }
}

struct VMTuningEditor: View {
    @Binding var draft: VMRequest
    @Binding var tab: VMResourceTab
    let report: VMResourceInfo
    let targets: [String]
    private var host: VMHostResources { report.host }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.row) {
            Picker(tr("VM resources"), selection: $tab) {
                ForEach(VMResourceTab.allCases, id: \.self) { item in
                    if item != .network || !draft.usesWizard { Text(item.title).tag(item) }
                }
            }.panelTabStyle()
            Group {
                switch tab {
                case .hardware: hardware
                case .pinning: VMPinning(tuning: $draft.tuning, cpu: draft.cpu, report: report)
                case .priorities: priorities
                case .disks: disks
                case .network: VMNetworkLimits(values: $draft.tuning.nics, names: report.nics, report: report)
                }
            }.disabled(!report.editable && tab != .pinning)
        }
    }

    private var hardware: some View {
        VStack(alignment: .leading, spacing: Spacing.row) {
            HStack(spacing: Spacing.row) {
                VMNumberField("vCPU", $draft.cpu, hint: "1–\(host.maximum)").disabled(report.locked.contains("cpu"))
                VMNumberField(tr("Memory") + " · MiB", $draft.memory, hint: "256–4194304").disabled(report.locked.contains("memory"))
            }
            Field(label: tr("CPU model")) {
                Picker(tr("CPU model"), selection: $draft.tuning.model) {
                    if !host.models.contains(draft.tuning.model) {
                        Text(draft.tuning.model + " · " + tr("Current selection")).tag(draft.tuning.model)
                    }
                    ForEach(host.models, id: \.self) { model in
                        Text(modelTitle(model)).tag(model)
                    }
                }.labelsHidden().controlSize(.large).frame(maxWidth: .infinity, alignment: .leading)
                    .disabled(report.locked.contains("model"))
            }
            if !host.cores.isEmpty {
                Text(tr("Host") + " · " + tr("Physical cores") + " \(host.cores.count) · " + tr("Threads") + " \(host.threads.count)")
                    .foregroundStyle(Palette.muted)
            }
            if draft.cpu > 0 && draft.tuning.pins.count > draft.cpu {
                Notice(text: tr("Assignments for removed vCPUs will be cleared."))
            }
            if !Set(report.locked).isDisjoint(with: ["model", "cpu", "memory"]) {
                Notice(text: tr("Advanced libvirt settings are preserved. Some fields are read-only."))
            } else if !draft.usesWizard {
                Text(tr("host-passthrough exposes the host CPU. For migration, choose a model supported by both hosts."))
                    .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
            if !draft.usesWizard {
                Divider()
                HStack(spacing: Spacing.row) {
                    metric(tr("Pinned"), "\(draft.tuning.pinned) / \(draft.cpu) vCPU")
                    metric(tr("CPU limit"), draft.tuning.percent > 0 ? "\(draft.tuning.percent)%" : "—")
                    metric(tr("Soft memory limit"), draft.tuning.softMiB > 0 ? "\(draft.tuning.softMiB) MiB" : "—")
                }.padding(Spacing.row).panel()
            }
        }
    }

    private func metric(_ key: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: Spacing.small) {
            Text(key).font(.detailLabel).foregroundStyle(Palette.muted)
            Text(value).font(.groupHeading).monospacedDigit()
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func modelTitle(_ model: String) -> String {
        switch model {
        case "default": tr("Hypervisor default")
        case "host-model" where !host.hostModel.isEmpty: "host-model · " + host.hostModel
        default: model
        }
    }

    private func unavailable(_ key: String, _ controller: String) -> Bool {
        report.locked.contains(key) || !host.controllers.contains(controller)
    }

    private var priorities: some View {
        VStack(alignment: .leading, spacing: Spacing.row) {
            HStack(spacing: Spacing.row) {
                let range = host.shareRange
                VMNumberField(tr("CPU weight"), $draft.tuning.shares, hint: "\(range.lowerBound)–\(range.upperBound)")
                    .disabled(unavailable("shares", "cpu"))
                VMNumberField(tr("I/O weight"), $draft.tuning.weight, hint: "100–1000")
                    .disabled(unavailable("weight", "io"))
            }
            Text(tr("Higher weights give the VM priority during contention. Zero uses the host default."))
                .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            Divider()
            HStack(spacing: Spacing.row) {
                VMNumberField(tr("CPU limit") + " · %", $draft.tuning.percent, hint: "0–\(min(256, max(1, draft.cpu)) * 100)")
                    .disabled(unavailable("percent", "cpu"))
                VMNumberField(tr("Soft memory limit") + " · MiB", $draft.tuning.softMiB, hint: "0–\(max(0, draft.memory))")
                    .disabled(unavailable("softMiB", "memory"))
            }
            Text(tr("100% is one logical CPU for the entire VM. The soft memory limit applies under memory pressure. Zero removes a limit."))
                .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            if !Set(["cpu", "memory", "io"]).isSubset(of: host.controllers) {
                Notice(text: tr("A required cgroup controller is unavailable on the host."))
                if draft.tuning.hasUnavailableWeightsOrLimits(report) {
                    Button(tr("Clear unavailable limits")) { draft.tuning.clearUnavailableLimits(report) }
                        .buttonStyle(ActionStyle())
                }
            }
            if !Set(report.locked).isDisjoint(with: ["shares", "weight", "softMiB", "percent"]) {
                Notice(text: tr("Advanced libvirt settings are preserved. Some fields are read-only."))
            }
        }
    }

    @ViewBuilder private var disks: some View {
        if targets.isEmpty { Text(tr("No entries")).foregroundStyle(Palette.muted) }
        else {
            Text(tr("Set limits per disk. Zero means unlimited.")).foregroundStyle(Palette.muted)
            ForEach(targets.indices, id: \.self) { index in
                let locked = report.locked.contains("disks\(index)")
                let disk = limitBinding($draft.tuning.disks, index, VMDiskLimit())
                VStack(alignment: .leading, spacing: Spacing.control) {
                    Label(targets[index], systemImage: "internaldrive").font(.groupHeading)
                    if locked { Notice(text: tr("Advanced libvirt settings are preserved. Some fields are read-only.")) }
                    else {
                        HStack(spacing: Spacing.control) {
                            VMNumberField(tr("Read") + " · MiB/s", disk.read)
                            VMNumberField(tr("Write") + " · MiB/s", disk.write)
                            VMNumberField(tr("Read") + " · IOPS", disk.readIOPS)
                            VMNumberField(tr("Write") + " · IOPS", disk.writeIOPS)
                        }
                    }
                }.padding(Spacing.row).panel()
            }
        }
    }
}

struct VMNetworkLimits: View {
    @Binding var values: [VMNetworkLimit]
    let names: [String]
    let report: VMResourceInfo

    var body: some View {
        if names.isEmpty { Text(tr("No network adapter")).foregroundStyle(Palette.muted) }
        else {
            Text(tr("Average bandwidth per adapter. Zero means unlimited.")).foregroundStyle(Palette.muted)
            ForEach(names.indices, id: \.self) { index in
                let nic = limitBinding($values, index, VMNetworkLimit())
                VStack(alignment: .leading, spacing: Spacing.control) {
                    Label("NIC \(index + 1) · " + names[index], systemImage: "network").font(.groupHeading)
                    if report.locked.contains("nics\(index)") {
                        Notice(text: tr("Advanced libvirt settings are preserved. Some fields are read-only."))
                    } else {
                        HStack(spacing: Spacing.row) {
                            VMNumberField(tr("Receive") + " · KiB/s", nic.receive)
                            VMNumberField(tr("Send") + " · KiB/s", nic.send)
                        }.disabled(!report.host.tc)
                    }
                }.padding(Spacing.row).panel()
            }
            if !report.host.tc {
                Notice(text: tr("Network limits require tc from iproute2 on the host."))
                if values.contains(where: { $0 != VMNetworkLimit() }) {
                    Button(tr("Clear unavailable limits")) { values = [] }.buttonStyle(ActionStyle())
                }
            }
        }
    }
}

private struct VMNumberField: View {
    let label, hint: String
    @Binding var value: Int

    init(_ label: String, _ value: Binding<Int>, hint: String = "") {
        self.label = label
        self.hint = hint
        _value = value
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(label).font(.controlLabel)
                Spacer(minLength: 2)
                if !hint.isEmpty { Text(hint).font(.detailText).monospacedDigit() }
            }.foregroundStyle(Palette.muted)
            TextField("0", value: $value, format: .number.grouping(.never)).formField()
                .accessibilityLabel(label)
        }.frame(maxWidth: .infinity)
    }
}

private func limitBinding<T: Sendable>(_ values: Binding<[T]>, _ index: Int, _ empty: T) -> Binding<T> {
    Binding(get: { values.wrappedValue.indices.contains(index) ? values.wrappedValue[index] : empty },
            set: { value in
                var list = values.wrappedValue
                while list.count <= index { list.append(empty) }
                list[index] = value
                values.wrappedValue = list
            })
}
