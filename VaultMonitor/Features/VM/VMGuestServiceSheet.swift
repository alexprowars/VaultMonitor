import SwiftUI

/// A one-shot, interactive SSH session. Opening the sheet does not execute
/// anything. In particular there is no fallback to the hypervisor's shell.
struct VMGuestServiceSheet: View {
    let connection: SSHSession
    let guest: VMGuest
    let service: VMGuestService
    let profile: VMSSHProfile
    @Environment(Workspace.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var shell: ShellController
    @State private var connecting = false
    @State private var phrase = ""
    @State private var error: String?
    @State private var interrupt = false
    @State private var verification = Feed<VMGuestAgentInfo>()

    init(connection: SSHSession, guest: VMGuest, service: VMGuestService, profile: VMSSHProfile) {
        self.connection = connection
        self.guest = guest
        self.service = service
        self.profile = profile
        _shell = State(initialValue: ShellController(guest: guest))
    }

    private var needsPhrase: Bool { profile.keyID != nil && profile.encrypted }
    private var running: Bool { shell.view != nil && !shell.finished }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.panel) {
            HStack(spacing: Spacing.row) {
                Glyph(name: "terminal")
                VStack(alignment: .leading, spacing: 3) {
                    Text("QEMU Guest Agent · " + service.title).font(.dialogTitle)
                    Text(connection.server.name + " → " + guest.name).foregroundStyle(Palette.muted)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                if connecting || running || verification.loading { ProgressView().controlSize(.small) }
            }
            Text(shell.endpoint ?? (profile.address.isEmpty ?
                 profile.user + " · " + tr("Automatic IP") + " · " + String(profile.port) : profile.endpoint(profile.address)))
                .font(.codeDetail).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
            if let terminal = shell.view {
                TerminalHost(terminal: terminal).padding(Spacing.row)
                    .frame(maxWidth: .infinity).frame(height: 310).panel(Palette.field)
                if shell.finished && shell.exitCode == 0 && service.expectsAgent {
                    if let response = verification.value {
                        StateLabel(text: tr("Connected") + " · QEMU Guest Agent " + response.version, color: Palette.green)
                    } else if let problem = verification.error {
                        Notice(text: tr("The service command succeeded, but the agent did not respond.") + " " + problem)
                    } else {
                        Text(tr("Checking the guest agent…")).foregroundStyle(Palette.muted)
                    }
                } else if shell.finished {
                    let result = shell.exitCode == 0 ? tr("Command completed") : tr("Command failed")
                    Text(result + (shell.exitCode.map { tr(" · exit code \(String($0))") } ?? ""))
                        .foregroundStyle(shell.exitCode == 0 ? Palette.green : Palette.red)
                } else {
                    Text(tr("Check the guest fingerprint and answer SSH or sudo prompts here."))
                        .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text(service.explanation).fixedSize(horizontal: false, vertical: true)
                Text(tr("The guest must allow root or sudo access. VaultMonitor checks the guest UUID before changing packages or services."))
                    .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                if needsPhrase {
                    Field(label: tr("Key passphrase")) {
                        SecureField(tr("Key passphrase"), text: $phrase).formField().disabled(connecting)
                    }
                }
                if let error { Notice(text: error) }
            }
            Divider()
            HStack {
                if running {
                    Button(tr("Interrupt")) { interrupt = true }.buttonStyle(ActionStyle(destructive: true))
                } else if shell.finished {
                    Spacer()
                    Button(tr("Done")) { dismiss() }.buttonStyle(ActionStyle(primary: true)).keyboardShortcut(.defaultAction)
                } else {
                    Button(tr("Cancel")) { dismiss() }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
                    Spacer()
                    Button(service.title) { connecting = true }
                        .buttonStyle(ActionStyle(primary: !service.destructive, destructive: service.destructive))
                        .disabled(connecting || model.changing || (needsPhrase && phrase.isEmpty))
                }
            }
        }
        .sheetBody(width: shell.view == nil ? 520 : 690)
        .interactiveDismissDisabled(running || connecting)
        .alert(tr("Interrupt the guest command?"), isPresented: $interrupt) {
            Button(tr("Cancel"), role: .cancel) {}
            Button(tr("Interrupt"), role: .destructive) { dismiss() }
        } message: { Text(tr("Closing SSH may interrupt package changes or leave the command running in the VM.")) }
        .task(id: shell.finished) {
            guard shell.finished, shell.exitCode == 0, service.expectsAgent, let target = shell.guest else { return }
            await verification.poll {
                // Allow the newly started service time to open its VirtIO port.
                for attempt in 0...2 {
                    guard model.session === connection, !model.access.locked else { throw CancellationError() }
                    do { return try await VMRequest(.agentInfo, target).send(connection, as: VMGuestAgentInfo.self) }
                    catch {
                        if attempt == 2 { throw error }
                        try await Task.sleep(for: .seconds(1))
                    }
                }
                throw CancellationError()
            }
        }
        .task(id: connecting) {
            guard connecting else { return }
            defer { connecting = false; phrase = "" }
            do {
                guard !model.access.locked, model.session === connection, !model.changing else { return }
                guard let target = shell.guest, target.id == guest.id, target.stamp == guest.stamp else {
                    throw Failure(tr("The VM or one of its resources changed. Refresh and retry."))
                }
                let launch = try await model.guestSSH.prepare(target, profile: profile, session: connection,
                                                              phrase: phrase, service: service)
                guard !Task.isCancelled, !model.access.locked, model.session === connection, !model.changing else { return }
                shell.startGuest(launch)
            } catch { self.error = error.localizedDescription }
        }
        .onDisappear {
            phrase = ""
            if shell.view != nil && model.session === connection && !model.access.locked { model.refreshID = UUID() }
            shell.stop()
        }
    }
}
