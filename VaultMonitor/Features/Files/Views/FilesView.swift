import SwiftUI
import QuickLook

struct FilesView: View {
    @Environment(Workspace.self) private var model
    let connection: SSHSession
    var body: some View {
        let browser = model.files
        VStack(spacing: Spacing.compact) {
            HStack(spacing: Spacing.control) {
                FilePaneView(pane: browser.local, remote: false, connection: connection)
                FilePaneView(pane: browser.remote, remote: true, connection: connection)
            }
            if !browser.external.isEmpty { ExternalBar(browser: browser, connection: connection) }
            if !browser.transfers.jobs.isEmpty { TransferBar(queue: browser.transfers) }
            if browser.busy {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(browser.progress).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button(tr("Cancel")) { browser.cancel() }.buttonStyle(ActionStyle())
                }
            } else if let notice = browser.notice {
                HStack { Notice(text: notice); IconButton("xmark", tr("Close")) { browser.notice = nil } }
            }
        }
        .quickLookPreview(Binding(get: { browser.preview?.url }, set: { if $0 == nil { browser.preview = nil } }))
        .onDisappear { browser.preview = nil }
        .onChange(of: model.refreshID) { browser.refresh() }
    }
}
