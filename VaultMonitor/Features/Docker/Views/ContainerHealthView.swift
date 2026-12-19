import SwiftUI

struct HealthBadge: View {
    let status: String
    var body: some View {
        switch status {
        case "healthy": Label(tr("Healthy"), systemImage: "checkmark.circle.fill").foregroundStyle(Palette.green)
        case "unhealthy": Label(tr("Unhealthy"), systemImage: "exclamationmark.triangle.fill").foregroundStyle(Palette.red)
        case "starting": Label(tr("Starting"), systemImage: "clock").foregroundStyle(Palette.amber)
        default: Text(tr("No health check")).foregroundStyle(Palette.muted)
        }
    }
}

struct ContainerHealthView: View {
    let item: ContainerRow
    let connection: SSHSession
    @Environment(\.dismiss) private var dismiss
    @State private var info = Feed<ContainerResources>()
    @State private var cpu = ""
    @State private var memory = ""
    @State private var pending: RemoteChange?
    @State private var issue: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.panel) {
            Label(item.name, systemImage: "cube").font(.dialogTitle)
            if let error = info.error { Notice(text:error) }
            if let values = info.value {
                HStack {
                    HealthBadge(status: values.health)
                    Spacer()
                    Text(tr("Consecutive failures") + " · \(values.failures)").foregroundStyle(Palette.muted)
                }
                if !values.checks.isEmpty {
                    VStack(spacing: 7) {
                        ForEach(Array(values.checks.reversed().enumerated()),id:\.offset) { _, check in
                            HStack {
                                Text(String(check.time.prefix(19)).replacingOccurrences(of:"T",with:" ")).monospacedDigit()
                                Spacer()
                                StateLabel(text:tr("Exit code") + " \(check.exit)",color:check.exit == 0 ? Palette.green : Palette.red)
                            }
                        }
                    }.padding(Spacing.row).panel()
                }
                Text(tr("Resource limits")).font(.headline)
                HStack {
                    Field(label: tr("CPU cores")) {
                        TextField(values.cores > 0 ? String(values.cores) : tr("Unlimited"),text:$cpu).formField()
                    }
                    Field(label:"RAM · MiB") {
                        TextField(values.memory > 0 ? String(values.memory / 1_048_576) : tr("Unlimited"),text:$memory).formField()
                    }
                }
                Text(tr("Leave a field empty to keep its current limit.")).foregroundStyle(Palette.muted)
            } else if info.loading { ProgressView() }
            if let issue { Notice(text:issue) }
            HStack {
                Spacer()
                Button(tr("Close")) { dismiss() }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
                Button(tr("Apply")) {
                    do { pending = try info.value?.change(item:item,cpu:cpu,memory:memory) }
                    catch { issue = error.localizedDescription }
                }.buttonStyle(ActionStyle(primary:true)).disabled(info.value == nil || info.error != nil || (memory.isEmpty && cpu.isEmpty))
            }
        }.sheetBody(width:510).modifier(ConfirmSheetAction(action:$pending,connection:connection))
            .task {
                await info.monitor(on: connection, item: item)
            }
    }
}

struct DockerPortsMenu: View {
    let bindings: [PublishedPort]
    let server: Server
    var body: some View {
        Menu {
            ForEach(bindings) { port in
                let caption = "\(port.host) → \(port.container)/tcp"
                if port.address(server,secure:false) == nil {
                    Text(caption + " · " + tr("Server loopback only"))
                } else {
                    ForEach([port.container == 443,port.container != 443],id:\.self) { secure in
                        if let url = port.address(server,secure:secure) {
                            Button((secure ? "HTTPS" : "HTTP") + " · " + caption) { NSWorkspace.shared.open(url) }
                        }
                    }
                }
            }
        } label: { Image(systemName:"globe") }
        .menuIndicator(.hidden).menuStyle(.borderlessButton).fixedSize().help(tr("Open published port in browser"))
    }
}
