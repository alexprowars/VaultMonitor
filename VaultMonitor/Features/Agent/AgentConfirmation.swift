import SwiftUI

extension AgentAction {
    var title: String {
        switch self {
        case .status: tr("Refresh")
        case .install: tr("Install Agent")
        case .start: tr("Start")
        case .stop: tr("Stop")
        case .restart: tr("Restart")
        case .configure: tr("Collection settings")
        case .update: tr("Update Agent")
        case .uninstall: tr("Uninstall")
        }
    }

    var detail: String {
        switch self {
        case .status: ""
        case .install:
            tr("Upload the agent over SSH and start a systemd service at boot. It will collect host metrics even when VaultMonitor is closed. No network port is opened.")
        case .start: tr("Start monitoring now and enable it at boot.")
        case .stop: tr("Save buffered samples, stop monitoring and turn off autostart. Existing history will remain on the server.")
        case .restart: tr("Save buffered samples, restart the agent and enable it at boot.")
        case .configure: tr("The agent saves a batch at each interval and on a normal stop. A running agent will restart to apply changes.")
        case .update: tr("Install the bundled version. The current settings, history and running state will be preserved.")
        case .uninstall: tr("Stop the service and remove the agent. Leave both options off to keep your data for a future installation.")
        }
    }
}

struct AgentConfirmation: View {
    let action: AgentAction
    let current: AgentStatus
    let release: AgentRelease
    let server: Server
    @State var config: AgentConfiguration
    var operation: AgentViewModel?
    @State private var submitted = false
    let confirm: (AgentRequest) -> Void
    @Environment(Workspace.self) private var model
    @State private var password = ""
    @State private var deleteHistory = false
    @State private var deleteConfig = false

    var body: some View {
        EditorSheet(title: action.title, symbol: "waveform.path.ecg", context: server.name + " · " + server.address,
                    width: action == .configure ? LayoutMetrics.formWidth : LayoutMetrics.promptWidth,
                    height: action == .configure || action == .install ? LayoutMetrics.editorHeight : 384,
                    dirty: config != current.config || !password.isEmpty || deleteHistory || deleteConfig,
                    message: submitted ? operation?.changeError : nil) {
            Text(action.detail).fixedSize(horizontal: false, vertical: true)
            if action == .install || action == .update {
                Text("VaultMonitor Agent " + release.version + " · " + current.arch.uppercased())
                    .font(.itemLabel)
            }
            if action == .configure || action == .install { intervals }
            if action == .uninstall {
                Toggle(tr("Delete monitoring history"), isOn: $deleteHistory)
                Toggle(tr("Delete agent settings"), isOn: $deleteConfig)
                if deleteHistory || deleteConfig { Notice(text: tr("Selected data will be permanently deleted.")) }
            }
            if !current.root {
                Field(label: tr("sudo password")) {
                    SecureField(tr("sudo password"), text: $password).formField()
                    Text(tr("Leave empty for passwordless sudo. VaultMonitor does not store this password."))
                        .font(.detailText).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
        } actions: {
            if operation?.changing != nil { ProgressView().controlSize(.small) }
            Button(action == .configure ? tr("Save") : action.title) {
                let request = AgentRequest(action, current: current, config: config, password: password,
                                           deleteConfig: deleteConfig, deleteHistory: deleteHistory)
                password = ""
                submitted = true
                confirm(request)
            }
            .buttonStyle(ActionStyle(primary: action != .uninstall, destructive: action == .uninstall))
            .disabled(model.changing || model.packageJob != nil || model.access.locked ||
                      action == .configure && config == current.config ||
                      config.sampleSeconds > config.flushSeconds)
        }
        .disabled(operation?.changing != nil)
        .interactiveDismissDisabled(operation?.changing != nil)
        .onDisappear { password = "" }
    }

    private var intervals: some View {
        VStack(alignment: .leading, spacing: Spacing.control) {
            interval(tr("Sample interval"), $config.sampleSeconds, [5, 10, 15, 30, 60]) { tr("\(String($0)) sec") }
            interval(tr("Save to SQLite"), $config.flushSeconds, [60, 300, 900, 1800]) {
                $0 % 60 == 0 ? String($0 / 60) + " " + tr("min") : tr("\(String($0)) sec")
            }
            if config.sampleSeconds > config.flushSeconds {
                FieldError(message: tr("The save interval must be at least as long as the sample interval."))
            }
            interval(tr("Keep history"), $config.retentionDays, [7, 14, 30, 90, 180, 365]) { tr("\($0) days") }
            if config.retentionDays < current.config.retentionDays {
                Notice(text: tr("Older samples will be removed at the next cleanup."))
            }
        }.padding(Spacing.panel).panel()
    }

    private func interval(_ title: String, _ selection: Binding<Int>, _ options: [Int],
                          label: @escaping (Int) -> String) -> some View {
        Group {
            if action == .install {
                LabeledContent(title, value: label(selection.wrappedValue)).monospacedDigit()
            } else {
                Field(label: title) {
                    FieldMenu(label: title, selection: selection,
                              values: Set(options + [selection.wrappedValue]).sorted(), title: label)
                }
            }
        }
    }
}
