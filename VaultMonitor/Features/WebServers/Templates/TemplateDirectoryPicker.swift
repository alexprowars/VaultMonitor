import SwiftUI

struct TemplateDirectoryPicker: View {
    @Binding var path: String
    @State private var problem: String?
    @State private var choosing = false

    var body: some View {
        let folder = TemplateStore.directory(path)
        VStack(alignment: .leading, spacing: Spacing.tight) {
            HStack(spacing: Spacing.control) {
                Label(folder.path, systemImage: "folder")
                    .font(.codeDetail).foregroundStyle(Palette.muted).lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading).help(folder.path)
                    .accessibilityLabel(tr("Template folder")).accessibilityValue(folder.path)
                if !path.isEmpty {
                    Button(tr("Default")) { path = ""; problem = nil }
                        .buttonStyle(ActionStyle()).fixedSize().help(TemplateStore.defaultDirectory.path)
                }
                Button(tr("Change folder…")) { Task { await choose() } }
                    .buttonStyle(ActionStyle()).fixedSize()
            }
            if let problem { FieldError(message: problem) }
        }.disabled(choosing)
    }

    private func choose() async {
        choosing = true
        defer { choosing = false }
        let panel = NSOpenPanel()
        panel.title = tr("Template folder")
        panel.message = tr("This Mac uses one library for all servers. Changing folders leaves existing templates where they are.")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = TemplateStore.directory(path)
        panel.prompt = tr("Select this folder")
        guard await panel.begin() == .OK, let url = panel.url else { return }
        guard FileManager.default.isReadableFile(atPath: url.path), FileManager.default.isWritableFile(atPath: url.path) else {
            problem = tr("Choose a folder you can read and write.")
            return
        }
        problem = nil
        path = url.standardizedFileURL == TemplateStore.defaultDirectory.standardizedFileURL ? "" : url.path
    }
}
