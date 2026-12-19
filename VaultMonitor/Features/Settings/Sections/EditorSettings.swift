import SwiftUI

struct EditorSettings: View {
    @AppStorage(EditorApplication.key) private var editorPath = ""
    var body: some View {
        SettingsGroup(title: tr("External editor"), detail: tr("Saving a remote text file in this editor uploads changes while connected.")) {
            HStack {
                Text(EditorApplication.url(editorPath).deletingPathExtension().lastPathComponent).lineLimit(1)
                Spacer()
                Button(tr("Default")) { editorPath = "" }.buttonStyle(ActionStyle()).disabled(editorPath.isEmpty)
                Button(tr("Choose editor…")) {
                    Task { if let url = await EditorApplication.choose() { editorPath = url.path } }
                }.buttonStyle(ActionStyle())
            }
            if FileManager.default.fileExists(atPath: EditorApplication.edits.path) {
                Button(tr("Show local copies in Finder")) {
                    NSWorkspace.shared.open(EditorApplication.edits)
                }.buttonStyle(ActionStyle())
            }
        }
    }
}
