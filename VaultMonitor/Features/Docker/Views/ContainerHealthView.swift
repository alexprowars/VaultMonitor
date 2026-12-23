import SwiftUI

struct ContainerHealthView: View {
    let item: ContainerRow
    let connection: SSHSession
    @State private var info = Feed<ContainerResources>()
    @State private var cpu = ""
    @State private var memory = ""
    @State private var pending: RemoteChange?
    @State private var issue: String?

    var body: some View {
        EditorSheet(title: item.name, symbol: "cube", context: connection.server.name,
                    width: LayoutMetrics.formWidth, height: 490, dirty: !cpu.isEmpty || !memory.isEmpty, message: issue) {
            if let error = info.error { Notice(text:error) }
            if let values = info.value {
                HStack {
                    StateLabel(.containerHealth(values.health))
                    Spacer()
                    Text(tr("Consecutive failures") + " · \(values.failures)").foregroundStyle(Palette.muted)
                }
                if !values.checks.isEmpty {
                    VStack(spacing: 7) {
                        ForEach(Array(values.checks.reversed().enumerated()),id:\.offset) { _, check in
                            HStack {
                                Text(String(check.time.prefix(19)).replacingOccurrences(of:"T",with:" ")).monospacedDigit()
                                Spacer()
                                StateLabel(.init(tr("Exit code") + " \(check.exit)", check.exit == 0 ? .healthy : .failure))
                            }
                        }
                    }.padding(Spacing.row).panel()
                }
                Text(tr("Resource limits")).font(.groupHeading)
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
        } actions: {
            Button(tr("Apply")) {
                do { pending = try info.value?.change(item:item,cpu:cpu,memory:memory) }
                catch { issue = error.localizedDescription }
            }.buttonStyle(ActionStyle(primary:true)).disabled(info.value == nil || info.error != nil || (memory.isEmpty && cpu.isEmpty))
        }.modifier(ConfirmSheetAction(action:$pending,connection:connection))
            .task {
                await info.monitor(on: connection, item: item)
            }
    }
}

struct DockerPortLinks: View {
    let bindings: [PublishedPort]
    let ports: String
    let server: Server
    let subject: String
    let isAvailable: @MainActor () -> Bool
    @State private var hovered = false

    private var primaryLink: (PublishedPort, URL)? {
        for port in bindings {
            if let url = port.preferredAddress(server) { return (port, url) }
        }
        return nil
    }

    var body: some View {
        HStack(spacing: Spacing.tight) {
            if let (port, url) = primaryLink {
                Link(destination: url) {
                    caption(port).underline(hovered).foregroundStyle(Palette.accent)
                }
                .buttonStyle(.plain)
                .environment(\.openURL, OpenURLAction { _ in isAvailable() ? .systemAction : .discarded })
                .onHover { hovered = $0 }
                .accessibilityLabel(tr("Open published port in browser") + " · " + subject)
                .accessibilityValue(port.title)
                .help(url.absoluteString + "\n" + ports)
                .contextMenu { destinations }
            } else if let port = bindings.first {
                caption(port).foregroundStyle(Palette.muted)
                    .help(tr("Server loopback only") + "\n" + ports)
            }
            if bindings.count > 1 {
                Menu { destinations } label: {
                    Text("+\(bindings.count - 1)").foregroundStyle(Palette.accent)
                        .frame(minWidth: LayoutMetrics.rowActionSize, minHeight: LayoutMetrics.rowActionSize)
                        .contentShape(Rectangle())
                }.barMenu().fixedSize().help(ports)
                    .accessibilityLabel(tr("Ports") + " · " + subject).accessibilityValue(ports)
            }
        }
    }

    private func caption(_ port: PublishedPort) -> some View {
        ViewThatFits(in: .horizontal) {
            Text(port.title).fixedSize()
            Text(verbatim: "\(port.host) → \(port.container)").fixedSize()
            Text(String(port.host))
        }.frame(minHeight: LayoutMetrics.rowActionSize)
    }

    @ViewBuilder private var destinations: some View {
        ForEach(bindings) { port in
            if port.preferredAddress(server) == nil {
                Text(port.title + " · " + tr("Server loopback only"))
            } else {
                ForEach([port.prefersHTTPS, !port.prefersHTTPS], id: \.self) { secure in
                    if let url = port.address(server, secure: secure) {
                        Button((secure ? "HTTPS" : "HTTP") + " · " + port.title) {
                            if isAvailable() { NSWorkspace.shared.open(url) }
                        }
                    }
                }
            }
        }
    }
}
