import SwiftUI

struct ServicesView: View {
    let connection: SSHSession
    var uptime: Double? = nil
    @Environment(Workspace.self) private var model
    @Environment(\.summaryRowHeight) private var rowHeight
    @Bindable var vm: ServicesViewModel
    @State private var target: ServiceRow?
    @State private var action: Debian.ServiceAction = .start

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.row) {
            if !vm.summary {
                PanelTabs(section: $vm.section, titles: ["systemd", "Supervisor"])
            }
            if vm.summary || vm.section == 0 {
                systemd
            } else {
                RequiresSoftware(.supervisor, .python) {
                    SupervisorView(connection: connection, vm: vm.supervisor)
                }
            }
        }
        .onChange(of: vm.section) { model.inspection = nil }
    }

    private var systemd: some View {
        VStack(spacing: Spacing.row) {
            if !vm.summary {
                HStack {
                    SearchBox(query: $vm.query, hint: tr("Service name or status")).frame(maxWidth: 350)
                    Spacer()
                    Text(tr("Services · \(String(vm.visible.count))")).foregroundStyle(Palette.muted)
                }
            }
            VStack(spacing: 0) {
                if vm.summary { PanelHeading(title: tr("Services")) { model.page = .services } }
                cells(header: true, service: nil)
                if let error = vm.records.error {
                    PanelMessage(message: error, failed: true)
                } else if vm.visible.isEmpty {
                    PanelMessage(message: vm.records.loading ? tr("Loading…") : tr("No services found"))
                } else if vm.summary {
                    ForEach(vm.visible) { cells(header: false, service: $0) }
                    Spacer(minLength: 0)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(vm.visible) { cells(header: false, service: $0) }
                        }
                    }
                }
            }.padding(9).panel()
        }
        .task(id: model.refreshID) {
            await vm.load(on: connection, revision: model.refreshID)
        }
        .alert("\(action.label) \(target?.id ?? "")?", isPresented: .init(get: { target != nil },
                                                                          set: { if !$0 { target = nil } })) {
            Button(tr("Cancel"), role: .cancel) {}
            Button(action.label, role: action == .start ? nil : .destructive) {
                guard let target else { return }
                vm.run(action, for: target, on: connection, workspace: model)
            }
        } message: {
            Text(tr("Server \(connection.server.name) · \(connection.server.address). Changing the service state may interrupt related applications."))
        }
    }

    private func cells(header: Bool, service: ServiceRow?) -> some View {
        GeometryReader { space in
            let width = space.size.width - 16
            let actions: CGFloat = vm.summary ? 99 : 158
            let compact = vm.summary && width < 448
            let remaining = width - actions
            HStack(spacing: 0) {
                HStack(spacing: 0) {
                Group {
                    if let service {
                        Label {
                            Text(service.name).fontWeight(.medium).help(service.id)
                        } icon: {
                            Image(systemName: service.symbol).foregroundStyle(Palette.symbol)
                        }
                    } else { Text(tr("Service")) }
                }.frame(width: remaining * 0.39, alignment: .leading)
                Group {
                    if let service {
                        StateLabel(text: service.status,
                                   color: service.failed ? Palette.red : service.running ? Palette.green : Palette.muted)
                    } else { Text(tr("Status")) }
                }.frame(width: remaining * 0.31, alignment: .leading)
                Group {
                    if let service, let changed = service.changedAt, let uptime, uptime >= changed {
                        Text(Format.elapsed(uptime - changed, compact: compact))
                    } else { Text(header ? tr("Since") : "—") }
                }.frame(width: remaining * 0.30, alignment: .leading)
                }.contentShape(Rectangle()).onTapGesture { if let service { model.inspect(.service(service)) } }
                Group {
                    if let service {
                        if vm.busy == service.id { ProgressView().controlSize(.small) }
                        else { controls(service) }
                    } else { Text(tr("Actions")) }
                }.frame(width: actions, alignment: .leading)
            }
            .font(.system(size: compact ? 11 : 12, weight: header ? .medium : .regular))
            .lineLimit(1).minimumScaleFactor(0.82)
            .padding(.horizontal, Spacing.compact).frame(maxHeight: .infinity)
        }.listRowSurface(header: header, height: vm.summary ? rowHeight : 37)
            .background(model.inspectorVisible && service != nil && model.inspection?.id == service?.id ? Palette.accent.opacity(0.13) : Color.clear, in: RoundedRectangle(cornerRadius: 5))
    }

    private func controls(_ service: ServiceRow) -> some View {
        HStack(spacing: 5) {
            if !vm.summary {
                IconButton(service.autoStart ? "power.circle.fill" : "power.circle",
                           (service.autoStart ? tr("Disable autostart") : tr("Enable autostart")) + " · " + service.boot) {
                    model.propose { try service.toggleBoot() }
                }.disabled(!service.configurable || model.changing)
            }
            ServiceControls(name: service.name, compact: vm.summary, supports: service.supports) { operation in
                action = operation
                target = service
            }
        }
    }
}

struct ServiceControls: View {
    let name: String
    var compact = false
    let supports: (Debian.ServiceAction) -> Bool
    let perform: (Debian.ServiceAction) -> Void
    @Environment(Workspace.self) private var model

    var body: some View {
        ForEach(Debian.ServiceAction.allCases) { operation in
            let enabled = supports(operation)
            Button { perform(operation) } label: {
                Image(systemName: operation.symbol).font(.system(size: operation == .restart ? 12 : 10, weight: .semibold))
                    .frame(width: compact ? 29 : 35, height: compact ? 22 : 26)
                    .panel(Palette.chrome, radius: 6)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Palette.symbol.opacity(enabled ? 1 : 0.32))
            .disabled(model.changing || !enabled)
            .help("\(operation.label) \(name)").accessibilityLabel("\(operation.label) \(name)")
        }
    }
}
