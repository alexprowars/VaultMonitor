import SwiftUI

struct SiteDirectoryPicker: View {
    let folders: [String]
    @Binding var selection: String
    private static let root = (NginxSite.folder as NSString).lastPathComponent + "/"

    var body: some View {
        let missing = !selection.isEmpty && !folders.contains(selection)
        FieldMenu(label: tr("Site directory"), selection: $selection,
                  values: [""] + (missing ? [selection] : []) + folders,
                  unavailable: missing ? [selection] : []) {
            $0.isEmpty ? Self.root : Self.root + $0 + "/"
        }.help(NginxSite.folder + selection)
    }
}
