import SwiftUI

struct SiteDirectoryPicker: View {
    let folders: [String]
    @Binding var selection: String
    private static let root = (NginxSite.folder as NSString).lastPathComponent + "/"

    var body: some View {
        Picker(tr("Site directory"), selection: $selection) {
            option("")
            if !selection.isEmpty && !folders.contains(selection) {
                option(selection).disabled(true)
            }
            ForEach(folders, id: \.self) { option($0) }
        }
        .labelsHidden()
        .lineLimit(1)
        .truncationMode(.middle)
        .help(NginxSite.folder + selection)
    }

    private func option(_ folder: String) -> some View {
        Text(folder.isEmpty ? Self.root : Self.root + folder + "/").tag(folder)
    }
}
