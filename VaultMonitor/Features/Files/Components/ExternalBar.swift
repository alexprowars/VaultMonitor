import SwiftUI

struct ExternalBar: View {
    @Environment(Workspace.self) private var model
    let browser: FileBrowser
    let connection: SSHSession
    @State private var expanded = false
    @State private var ending: ExternalDocument?
    var body: some View {
        HStack {
            Button { expanded.toggle() } label: {
                Label(tr("External editor") + " · \(browser.external.count)", systemImage: "square.and.pencil")
            }.buttonStyle(ActionStyle())
            .popover(isPresented: $expanded) {
                ScrollView {
                    VStack(alignment: .leading, spacing: Spacing.control) {
                        ForEach(browser.external) { edit in
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text(edit.path).lineLimit(1).truncationMode(.middle).help(edit.path)
                                    Spacer()
                                    IconButton("folder", tr("Show in Finder")) {
                                        NSWorkspace.shared.activateFileViewerSelecting([edit.url])
                                    }
                                    if edit.error != nil {
                                        IconButton("arrow.clockwise", tr("Retry")) {
                                            browser.monitor(edit, on: connection, access: model.access)
                                        }
                                    }
                                    IconButton("stop.circle", tr("Stop syncing")) { ending = edit }.disabled(edit.uploading)
                                }
                                if let issue = edit.error {
                                    Text(issue).foregroundStyle(Palette.red).textSelection(.enabled)
                                } else if edit.uploading { ProgressView().controlSize(.small) }
                                else if let date = edit.lastSent {
                                    Text(tr("Uploaded") + " · " + date.formatted(date: .omitted, time: .standard))
                                        .foregroundStyle(Palette.green)
                                } else { Text(tr("Watching for changes")).foregroundStyle(Palette.muted) }
                            }.padding(9).panel()
                        }
                    }
                }.frame(width: 455, height: 245).padding(Spacing.panel).modifier(AppTheme())
                .alert(tr("Stop syncing?"), isPresented: Binding(get: { ending != nil }, set: { if !$0 { ending = nil } }),
                       presenting: ending) { edit in
                    Button(tr("Cancel"), role: .cancel) {}
                    Button(tr("Stop syncing"), role: .destructive) {
                        if !edit.stop() { NSWorkspace.shared.activateFileViewerSelecting([edit.url]) }
                        browser.external.removeAll { $0 === edit }
                    }
                } message: { edit in Text(edit.path + "\n" + tr("Close the file in your editor first. Any unsent changes will stay on this Mac.")) }
            }
            if browser.external.contains(where: { $0.error != nil }) {
                Text(tr("Upload paused. Check the local copy.")).foregroundStyle(Palette.red)
            } else if browser.external.contains(where: { $0.uploading }) {
                ProgressView().controlSize(.small)
            } else { Text(tr("Upload on save")).foregroundStyle(Palette.muted) }
            Spacer()
        }.padding(Spacing.small).panel()
    }
}
