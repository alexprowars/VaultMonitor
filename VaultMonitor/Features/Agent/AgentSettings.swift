import SwiftUI

struct AgentSettings: View {
    @Environment(Workspace.self) private var model

    var body: some View {
        SettingsGroup(title: "VaultMonitor Agent") {
            if let session = model.session, !model.access.locked {
                AgentPanel(session: session, vm: model.sections.agent).id(session.id)
            } else {
                Text(tr("Connect to a server to manage its optional monitoring agent."))
                    .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct AgentPanel: View {
    let session: SSHSession
    let vm: AgentViewModel
    @Environment(Workspace.self) private var model
    @State private var action: AgentAction?

    private var busy: Bool {
        model.changing || model.packageJob != nil || vm.changing != nil || vm.reading || vm.readError != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.control) {
            content
        }.task(id: session.id) {
            while !Task.isCancelled, model.session === session, !model.access.locked {
                if action == nil { await vm.refresh(on: session) }
                do { try await Task.sleep(for: .seconds(10)) } catch { break }
            }
        }.sheet(item: $action) { item in
            if let status = vm.status, let release = vm.release {
                AgentConfirmation(action: item, current: status, release: release, server: session.server,
                                  config: status.config) { request in
                    vm.apply(request, on: session, in: model)
                }
            }
        }
    }

    @ViewBuilder private var content: some View {
        HStack(spacing: Spacing.control) {
            VStack(alignment: .leading, spacing: 3) {
                Text(session.server.name).font(.itemLabel)
                Text(session.server.address).font(.detailText).foregroundStyle(Palette.muted)
            }.lineLimit(1).truncationMode(.middle)
            Spacer()
            if let status = vm.status, vm.readError == nil {
                StatusDot(color: status.healthy ? Palette.green : status.running || status.state == "failed" ? Palette.amber : Palette.muted)
                Text(status.label).fixedSize()
            }
            if vm.changing != nil || vm.reading && vm.status == nil {
                ProgressView().controlSize(.small).frame(width: LayoutMetrics.iconButtonSize)
            } else {
                IconButton("arrow.clockwise", tr("Refresh")) {
                    Task { await vm.refresh(on: session, manual: true) }
                }.disabled(vm.reading)
            }
        }
        if let message = vm.changeError ?? vm.readError { Notice(text: message) }
        if let status = vm.status, vm.readError == nil {
            if !status.root && !status.canSudo {
                Notice(text: tr("Managing the agent requires root or sudo."))
            }
            if let release = vm.release {
                Divider()
                if status.installed {
                    details(status, release)
                    controls(status).disabled(busy || !status.canManage)
                } else {
                    Text(tr("Keep CPU, memory, disk and network history for the host and VMs. Live SSH monitoring works without the agent."))
                        .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        button(.install, primary: true).disabled(busy || !status.canManage)
                        Spacer()
                        Text(release.version + " · " + status.arch.uppercased()).foregroundStyle(Palette.muted)
                    }
                }
            } else {
                Notice(text: tr("The bundled agent is missing or damaged."))
            }
        }
    }

    private func button(_ item: AgentAction, primary: Bool = false) -> some View {
        Button(item.title) { action = item }
            .buttonStyle(ActionStyle(primary: primary, destructive: item == .uninstall)).fixedSize()
    }

    @ViewBuilder private func details(_ status: AgentStatus, _ release: AgentRelease) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text("v" + status.version + " · " + status.arch.uppercased())
                Text(status.enabled ? tr("Autostart on") : tr("Autostart off"))
            }.foregroundStyle(Palette.muted).font(.detailText)
            Spacer()
            button(.configure).disabled(busy || !status.canManage)
            if release.canUpdate(status) {
                button(.update, primary: true).disabled(busy || !status.canManage)
            }
        }
        if let health = status.health {
            Grid(alignment: .leading, horizontalSpacing: Spacing.row, verticalSpacing: health.vmStatus == "ready" ? 3 : 7) {
                row(tr("Agent uptime"), Format.elapsed(Double(status.now) - Double(health.started)))
                if health.vmStatus == "ready" {
                    row(tr("Monitored VMs"), String(health.vmCount ?? 0))
                }
                row(tr("Buffered samples"), String(health.buffered))
                row(tr("SQLite size"), Format.bytes(Double(health.databaseBytes)))
                row(tr("Last save"), health.lastFlush > 0
                    ? Date(timeIntervalSince1970: Double(health.lastFlush)).formatted(date: .omitted, time: .standard)
                    : tr("Pending"))
                if health.writeBytes >= 0 {
                    row(tr("Written since start"), Format.bytes(Double(health.writeBytes)))
                }
            }.font(.detailText)
            if !health.fault.isEmpty { Notice(text: tr("SQLite write failed. The agent will retry.")) }
            if health.vmStatus == "error" {
                Notice(text: tr("VM sampling is unavailable. Check python3-libvirt and access to the read-only libvirt socket."))
            }
            if health.dropped > 0 { Notice(text: tr("Samples lost after buffer overflow") + " · " + String(health.dropped)) }
        }
        if status.running && !status.healthy && status.health?.fault.isEmpty != false {
            Notice(text: tr("The agent did not report a recent sample."))
        }
        if status.state == "failed" { Notice(text: tr("Check systemd and the vaultmonitor-agent service on the server.")) }
    }

    private func row(_ title: String, _ value: String) -> some View {
        GridRow {
            Text(title).foregroundStyle(Palette.muted)
            Text(value).monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    @ViewBuilder private func controls(_ status: AgentStatus) -> some View {
        Divider()
        HStack(spacing: Spacing.small) {
            if status.running {
                button(.stop)
                button(.restart)
            } else {
                button(.start, primary: true)
            }
            Spacer(minLength: 0)
            button(.uninstall)
        }
    }
}
