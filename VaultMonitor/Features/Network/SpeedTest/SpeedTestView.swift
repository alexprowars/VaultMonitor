import SwiftUI

struct SpeedTestView: View {
    let connection: SSHSession
    @Environment(Workspace.self) private var model
    @Bindable var test: SpeedTestViewModel

    private var client: SSHSpeedTestClient { SSHSpeedTestClient(connection: connection) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                HStack {
                    Label(connection.server.host, systemImage: "network").font(.groupHeading)
                    Spacer()
                    Text(tr("Port"))
                    TextField("5201", text: $test.port).formField().frame(width: 80)
                    Picker(tr("Duration"), selection: $test.seconds) {
                        ForEach([3,5,10], id: \.self) { Text(tr("\(String($0)) sec")).tag($0) }
                    }.fittedPicker(maxWidth: 180)
                }.disabled(test.running)
                HStack(spacing: Spacing.row) {
                    metric(tr("Download"), "arrow.down", test.download, test.running && test.upload != nil)
                    metric(tr("Upload"), "arrow.up", test.upload, test.running && test.upload == nil)
                }
                HStack {
                    Picker(tr("Server"), selection: $test.existingOnly) {
                        Text(tr("Automatic")).tag(false)
                        Text(tr("Existing server")).tag(true)
                    }.pickerStyle(.segmented).fixedSize()
                    Spacer()
                    IconButton("arrow.clockwise", tr("Check port")) { test.recheck() }
                }.disabled(test.running)
                HStack(alignment: .firstTextBaseline, spacing: Spacing.compact) {
                    Image(systemName: test.plan == .blocked ? "info.circle" : "network")
                        .foregroundStyle(test.plan == .blocked ? Palette.amber : Palette.accent)
                    Text(test.portHint).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                Text(tr("Direct TCP test in both directions. Requires iperf3 on the Mac and server, a reachable port and a trusted network. Firewall rules are unchanged."))
                    .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                if let issue = test.issue { Notice(text: issue) }
                HStack {
                    Spacer()
                    Button(test.running ? tr("Cancel") : tr("Run speed test")) {
                        test.toggle()
                    }.buttonStyle(ActionStyle(primary: !test.running)).disabled(!test.running && test.plan == .blocked)
                }
            }.padding(Spacing.section).panel()
        }
        .alert(tr("Start temporary iperf3 listener?"), isPresented: $test.confirm) {
            Button(tr("Cancel"),role: .cancel) {}
            Button(tr("Start")) { test.startTemporary() }
        } message: {
            Text(connection.server.host + " · TCP " + test.port + "\n" + tr("Each direction uses a single-use listener on the SSH interface for up to 25 seconds. Other hosts with network access could reach this port."))
        }
        .task(id: "\(test.port)·\(test.refresh)·\(model.refreshID)") {
            await test.checkPort(using: client)
        }
        .onDisappear { if test.running { test.toggle() } }
        .task(id: test.running) {
            await test.measure(using: client)
        }
    }

    private func metric(_ title: String, _ symbol: String, _ value: Double?, _ busy: Bool) -> some View {
        VStack(alignment: .leading, spacing: Spacing.control) {
            HStack { Label(title, systemImage: symbol); Spacer(); if busy { ProgressView().controlSize(.small) } }
            Text(value.map { String(format: "%.1f Mbps", $0) } ?? "—").font(.metricValue.monospacedDigit()).foregroundStyle(Palette.accent)
        }.padding(Spacing.panel).panel(Palette.field)
    }
}
