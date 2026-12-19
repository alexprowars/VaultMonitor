import SwiftUI

struct SMBProtocolsView: View {
    let connection: SSHSession
    let info: SambaInventory
    @Environment(\.dismiss) private var dismiss
    @State private var low = ""
    @State private var high = ""
    @State private var pending: RemoteChange?
    @State private var error: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Label(tr("SMB versions"), systemImage: "slider.horizontal.3").font(.dialogTitle)
            Text(tr("Server-wide setting for all shares. Clients outside this range may be unable to reconnect."))
                .foregroundStyle(Palette.amber).fixedSize(horizontal: false, vertical: true)
            Text((info.minimum ?? "—") + " → " + (info.maximum ?? "—")).monospaced()
            picker(tr("Minimum"), $low)
            picker(tr("Maximum"), $high)
            if !SMBDialect.valid(low,high) { Notice(text: tr("Choose a valid SMB 2 or SMB 3 range.")) }
            if let error { Notice(text: error) }
            HStack {
                Spacer()
                Button(tr("Cancel")) { dismiss() }.buttonStyle(ActionStyle())
                Button(tr("Apply")) {
                    let fields = ["server min protocol":low,"server max protocol":high]
                    do {
                        pending = try SambaRequest(action: "protocols",revision: info.revision,fields: fields)
                            .change(tr("Change SMB versions for all shares?"), low + " → " + high, destructive: true)
                    } catch { self.error = error.localizedDescription }
                }.buttonStyle(ActionStyle(primary: true)).disabled(!SMBDialect.valid(low,high))
            }
        }.sheetBody().modifier(ConfirmSheetAction(action: $pending, connection: connection))
            .onAppear {
                low = SMBDialect.canonical(info.minimum ?? "SMB2_02")
                high = SMBDialect.canonical(info.maximum ?? "SMB3")
            }
    }
    private func picker(_ title: String, _ selection: Binding<String>) -> some View {
        Picker(title, selection: selection) {
            if !SMBDialect.values.contains(selection.wrappedValue) { Text(selection.wrappedValue).tag(selection.wrappedValue) }
            ForEach(SMBDialect.values, id: \.self) { Text($0).tag($0) }
        }
    }
}
