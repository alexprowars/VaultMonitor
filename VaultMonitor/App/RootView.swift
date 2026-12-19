import SwiftUI

struct RootView: View {
    @Environment(Workspace.self) private var model

    var body: some View {
        @Bindable var model = model
        @Bindable var connector = model.connector
        WindowLayout {
            if let connection = model.session {
                ConnectedView(connection: connection).id(connection.id)
                    .task { await model.watch(connection) }
            } else {
                PageContent {
                    if let recovery = model.connector.recovery, let server = model.connector.connecting {
                        RecoveryView(status: recovery, server: server)
                    } else if model.page == .servers { ServersView(vm: model.servers) }
                    else { WelcomeView(vm: model.servers) }
                }
            }
        }
        .sheet(isPresented: $model.palette, onDismiss: {
            let item = model.paletteSelection
            model.paletteSelection = nil
            if !model.access.locked { item?.run(model) }
        }) { PaletteView() }
        .sheet(item: $model.utility) { action in
            if let connection = model.session {
                if action == .hardware { HardwareView(connection: connection) }
                else { PowerView(connection: connection, action: action) }
            }
        }
        .sheet(item: $model.editor) { ServerEditor(server: $0) }
        .sheet(item: $connector.unlock) { UnlockKeyView(server: $0) }
        .sheet(isPresented: $model.showSettings) { SettingsView(vm: model.settings) }
        .sheet(isPresented: $model.showKeys) { KeyLibrary() }
        .sheet(isPresented: $model.showImport) { ImportKeyView() }
        .sheet(item: $connector.verifyHost) { key in
            VStack(alignment: .leading, spacing: Spacing.section) {
                Label(tr("Verify Host Key"), systemImage: "lock.shield").font(.dialogTitle)
                Text(tr("This is your first connection to \(key.server.address). Verify the key fingerprint with your administrator or in the server console."))
                    .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: Spacing.compact) {
                    SectionLabel(key.type)
                    Text(key.fingerprint).font(.codeText).textSelection(.enabled)
                }.padding(Spacing.section).panel(Palette.field)
                HStack {
                    Button(tr("Cancel")) { model.connector.answerTrust(false) }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
                    Spacer()
                    Button(tr("Trust and Connect")) { model.connector.answerTrust(true) }.buttonStyle(ActionStyle(primary: true))
                }
            }.sheetBody(width: 500).interactiveDismissDisabled()
        }
        .alert(tr("Close the current SSH session?"), isPresented: $model.confirmDisconnect) {
            Button(tr("Cancel"), role: .cancel) {}
            Button(tr("Disconnect"), role: .destructive) { model.disconnectAndSwitch() }
        } message: {
            let note = tr("All terminals and monitoring for \(model.session?.server.name ?? "") will stop.")
            let edits = model.files.external.isEmpty ? "" : "\n" + tr("External editing will stop. Unsent changes will remain on this Mac.")
            let operation = model.changing ? "\n" + tr("An operation is in progress. Disconnecting may interrupt it or leave it running on the server.") : ""
            Text(note + edits + operation + (model.files.transfers.pending > 0 ? "\n" + tr("Unfinished transfers will be cancelled and cannot be resumed after disconnecting.") : ""))
        }
        .alert("VaultMonitor", isPresented: Binding(get: { model.operationResult != nil },
            set: { if !$0 { model.operationResult = nil } })) {
            if let url = model.operationFinderURL {
                Button(tr("Open in Finder")) {
                    model.operationResult = nil
                    if !NSWorkspace.shared.open(url) { model.error = tr("Finder could not open this address.") }
                }
            }
            Button(tr("Done"), role: .cancel) { model.operationResult = nil }
        } message: { Text(model.operationResult ?? "") }
        .alert("VaultMonitor", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button(tr("Close")) { model.error = nil }
        } message: { Text(model.error ?? "") }
    }
}
