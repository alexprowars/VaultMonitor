import SwiftUI

struct DependenciesView: View {
    let connection: SSHSession
    let package: PackageRow
    @Environment(\.dismiss) private var dismiss
    @State private var reverse = false
    @State private var data = Feed<String>()
    var body: some View {
        VStack(alignment:.leading,spacing: Spacing.panel) {
            Label(package.name + " · " + package.version,systemImage:"shippingbox").font(.dialogTitle)
            Picker(tr("Dependencies"),selection:$reverse) {
                Text(tr("Dependencies")).tag(false)
                Text(tr("Reverse dependencies")).tag(true)
            }.labelsHidden().pickerStyle(.segmented)
            ScrollView {
                if data.loading { ProgressView() }
                Text(data.error ?? data.value ?? "—").textSelection(.enabled).font(.codeText)
                    .frame(maxWidth:.infinity,alignment:.leading).padding(Spacing.row)
            }.frame(height:285).panel(Palette.field)
            HStack { Spacer(); Button(tr("Close")) { dismiss() }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction) }
        }.sheetBody(width:560).task(id:reverse) {
            data = Feed<String>()
            await data.loadDependencies(on: connection, package: package, reverse: reverse)
        }
    }
}
