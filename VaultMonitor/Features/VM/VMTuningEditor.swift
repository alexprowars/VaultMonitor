import SwiftUI

extension EnvironmentValues {
    @Entry var vmIssue: VMFieldIssue?
}

enum VMResourceTab: CaseIterable, Sendable {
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

struct VMProcessorModel: View {
    @Binding var draft: VMRequest
    let report: VMResourceInfo
    @Environment(\.vmIssue) private var issue
    private var host: VMHostResources { report.host }

    var body: some View {
        Field(label: tr("CPU model")) {
            let models = host.models.contains(draft.tuning.model) ? host.models : [draft.tuning.model] + host.models
            FieldMenu(label: tr("CPU model"), selection: $draft.tuning.model, values: models) { model in
                host.models.contains(model) ? modelTitle(model) : model + " · " + tr("Current selection")
            }.formTarget(.model, issue)
                .disabled(report.locked.contains("model"))
        }
    }

    private func modelTitle(_ model: String) -> String {
        switch model {
        case "default": tr("Hypervisor default")
        case "host-model" where !host.hostModel.isEmpty: "host-model · " + host.hostModel
        default: model
        }
    }
}

struct VMTuningEditor: View {
    @Environment(\.vmIssue) private var issue
    @Binding var draft: VMRequest
    @Binding var tab: VMResourceTab
    let report: VMResourceInfo
    let targets: [String]
    var inlineProcessor = false
    @State private var pinning = false
    @State private var limits = false
    private var host: VMHostResources { report.host }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.row) {
            if inlineProcessor {
                processorSections
            } else {
                PanelTabs(selection: $tab, values: VMResourceTab.allCases.filter { $0 != .network || !draft.usesWizard },
                          label: tr("VM resources")) { (issue?.target.tab == $0 ? "⚠ " : "") + $0.title }
                Group {
                    switch tab {
                    case .hardware: hardware
                    case .pinning: VMPinning(tuning: $draft.tuning, cpu: draft.cpu, report: report).formTarget(.pins, issue)
                    case .priorities: priorities
                    case .disks: disks
                    case .network: VMNetworkLimits(values: $draft.tuning.nics, names: report.nics, report: report)
                    }
                }.disabled(!report.editable && tab != .pinning)
            }
        }
    }

    private var prioritySummary: String {
        let tuning = draft.tuning
        if tuning.percent > 0 { return "CPU · \(tuning.percent)%" }
        return tuning.shares == 0 && tuning.weight == 0 && tuning.softMiB == 0 ? tr("Default") : tr("Custom")
    }

    private var processorSections: some View {
        VStack(alignment: .leading, spacing: Spacing.row) {
            hardware.padding(Spacing.panel).panel().disabled(!report.editable)
            FormSection(title: tr("CPU pinning"), symbol: "cpu",
                        summary: draft.tuning.pinned == 0 ? tr("Automatic") : "\(draft.tuning.pinned) / \(draft.cpu) vCPU",
                        expanded: $pinning, invalid: issue?.target.tab == .pinning) {
                VMPinning(tuning: $draft.tuning, cpu: draft.cpu, report: report).formTarget(.pins, issue)
            }
            FormSection(title: tr("Priorities and limits"), symbol: "slider.horizontal.3",
                        summary: prioritySummary,
                        expanded: $limits, invalid: issue?.target.tab == .priorities) {
                priorities.disabled(!report.editable)
            }
            metrics
        }
        .onChange(of: issue?.id) {
            if issue?.target.tab == .pinning { pinning = true }
            if issue?.target.tab == .priorities { limits = true }
        }
    }

    private var hardware: some View {
        VStack(alignment: .leading, spacing: Spacing.row) {
            HStack(spacing: Spacing.row) {
                VMNumberField("vCPU", $draft.cpu, input: .cpu, hint: "1–\(host.maximum)").disabled(report.locked.contains("cpu"))
                VMNumberField(tr("Memory") + " · MiB", $draft.memory, input: .memory, hint: "256–4194304").disabled(report.locked.contains("memory"))
            }
            if !draft.usesWizard { VMProcessorModel(draft: $draft, report: report) }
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
            if !draft.usesWizard && !inlineProcessor {
                Divider()
                metrics
            }
        }
    }

    private var metrics: some View {
        HStack(spacing: Spacing.row) {
            metric(tr("Pinned"), "\(draft.tuning.pinned) / \(draft.cpu) vCPU")
            metric(tr("CPU limit"), draft.tuning.percent > 0 ? "\(draft.tuning.percent)%" : "—")
            metric(tr("Soft memory limit"), draft.tuning.softMiB > 0 ? "\(draft.tuning.softMiB) MiB" : "—")
        }.padding(Spacing.row).panel()
    }

    private func metric(_ key: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: Spacing.small) {
            Text(key).font(.detailLabel).foregroundStyle(Palette.muted)
            Text(value).font(.groupHeading).monospacedDigit()
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func unavailable(_ key: String, _ controller: String) -> Bool {
        report.locked.contains(key) || !host.controllers.contains(controller)
    }

    private var priorities: some View {
        VStack(alignment: .leading, spacing: Spacing.row) {
            HStack(spacing: Spacing.row) {
                let range = host.shareRange
                VMNumberField(tr("CPU weight"), $draft.tuning.shares, input: .shares, hint: "\(range.lowerBound)–\(range.upperBound)")
                    .disabled(unavailable("shares", "cpu"))
                VMNumberField(tr("I/O weight"), $draft.tuning.weight, input: .weight, hint: "100–1000")
                    .disabled(unavailable("weight", "io"))
            }
            Text(tr("Higher weights give the VM priority during contention. Zero uses the host default."))
                .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            Divider()
            HStack(spacing: Spacing.row) {
                VMNumberField(tr("CPU limit") + " · %", $draft.tuning.percent, input: .percent, hint: "0–\(min(256, max(1, draft.cpu)) * 100)")
                    .disabled(unavailable("percent", "cpu"))
                VMNumberField(tr("Soft memory limit") + " · MiB", $draft.tuning.softMiB, input: .softMiB, hint: "0–\(max(0, draft.memory))")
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
                        HStack(alignment: .top, spacing: Spacing.control) {
                            VMNumberField(tr("Read") + " · MiB/s", disk.read, input: .disk(index, .read))
                            VMNumberField(tr("Write") + " · MiB/s", disk.write, input: .disk(index, .write))
                            VMNumberField(tr("Read") + " · IOPS", disk.readIOPS, input: .disk(index, .readIOPS))
                            VMNumberField(tr("Write") + " · IOPS", disk.writeIOPS, input: .disk(index, .writeIOPS))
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
                        HStack(alignment: .top, spacing: Spacing.row) {
                            VMNumberField(tr("Receive") + " · KiB/s", nic.receive, input: .nic(index, .receive))
                            VMNumberField(tr("Send") + " · KiB/s", nic.send, input: .nic(index, .send))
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
    @Environment(\.vmIssue) private var issue
    let input: VMInput
    let label, hint: String
    @Binding var value: Int

    init(_ label: String, _ value: Binding<Int>, input: VMInput, hint: String = "") {
        self.input = input
        self.label = label
        self.hint = hint
        _value = value
    }

    var body: some View {
        Field(label: label, hint: hint) {
            TextField("0", value: $value, format: .number.grouping(.never)).formField()
                .accessibilityLabel(label).formTarget(input, issue)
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
