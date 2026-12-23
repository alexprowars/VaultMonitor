import SwiftUI

struct EditorSettings: View {
    @AppStorage(EditorApplication.key) private var editorPath = ""

    var body: some View {
        let application = EditorApplication.url(editorPath)
        SettingsGroup(title: tr("External editor"), detail: tr("Saving a remote text file in this editor uploads changes while connected.")) {
            SettingsRow {
                Text(application.deletingPathExtension().lastPathComponent).help(application.path)
            } control: {
                Button(tr("Default")) { editorPath = "" }.buttonStyle(ActionStyle()).disabled(editorPath.isEmpty)
                Button(tr("Choose editor…")) {
                    Task { if let url = await EditorApplication.choose() { editorPath = url.path } }
                }.buttonStyle(ActionStyle())
            }
            if FileManager.default.fileExists(atPath: EditorApplication.edits.path) {
                SettingsRow {
                    Text(tr("Local copies"))
                } control: {
                    Button(tr("Show in Finder")) {
                        NSWorkspace.shared.open(EditorApplication.edits)
                    }.buttonStyle(ActionStyle()).accessibilityLabel(tr("Show local copies in Finder"))
                }
            }
        }
    }
}
