import SwiftUI
import AppKit

struct DocumentEditor: View {
    @Bindable var edit: DocumentDraft
    let connection: SSHSession
    let onSaved: @MainActor () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var discard = false
    @State private var restore = false
    private var document: OpenDocument { edit.document }

    var body: some View {
        VStack(spacing: Spacing.row) {
            HStack {
                Glyph(name: "doc.text", size: 34)
                VStack(alignment: .leading, spacing: 3) {
                    Text(document.name).font(.dialogTitle)
                    Text((document.remote ? connection.server.name : tr("This Mac")) + " · " + document.path)
                        .foregroundStyle(Palette.muted).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                Text("UTF-8 · " + Format.bytes(Double(edit.text.utf8.count))).foregroundStyle(Palette.muted)
            }
            Group {
                if let review = edit.review { difference(review) }
                else { CodeText(text: $edit.text, nginx: document.path.contains("/nginx/")).disabled(edit.saving) }
            }.panel(Palette.field, radius: 8).clipShape(RoundedRectangle(cornerRadius: 8))
            if let error = edit.error { Notice(text: error).lineLimit(4).textSelection(.enabled) }
            if let check = edit.check { Text(check.note).foregroundStyle(Palette.muted) }
            HStack {
                Button(tr("Cancel")) { if edit.dirty && edit.version == nil { discard = true } else { dismiss() } }.buttonStyle(ActionStyle())
                    .keyboardShortcut(.cancelAction)
                Spacer()
                if edit.saving { ProgressView().controlSize(.small) }
                if edit.version != nil {
                    Button(tr("Restore version")) { restore = true }.buttonStyle(ActionStyle(primary: true))
                } else {
                    if case .compose = edit.check {
                        if edit.validated { Label(tr("Valid"), systemImage: "checkmark.circle").foregroundStyle(Palette.green) }
                        Button(tr("Test configuration")) { edit.validate(on: connection) }.buttonStyle(ActionStyle())
                    }
                    if edit.review != nil { Button(tr("Edit")) { edit.review = nil }.buttonStyle(ActionStyle()) }
                    Button(edit.review == nil ? tr("Review changes") : tr("Save")) {
                        if edit.review == nil { edit.reviewChanges() }
                        else { edit.save(on: connection, onSaved: onSaved) }
                    }.buttonStyle(ActionStyle(primary: true)).disabled(!edit.dirty).keyboardShortcut("s")
                }
            }.disabled(edit.saving)
        }
        .frame(height: 510).sheetBody(width: 825)
        .interactiveDismissDisabled((edit.dirty && edit.version == nil) || edit.saving)
        .alert(tr("Restore this configuration?"), isPresented: $restore) {
            Button(tr("Cancel"), role: .cancel) {}
            Button(tr("Restore version"), role: .destructive) { edit.save(on: connection, onSaved: onSaved) }
        } message: {
            Text(connection.server.name + " · " + document.path + "\n" + tr("VaultMonitor will save the current file, test the restored version and roll back on failure."))
        }
        .alert(tr("Discard changes?"), isPresented: $discard) {
            Button(tr("Cancel"), role: .cancel) {}
            Button(tr("Discard"), role: .destructive) { dismiss() }
        }
    }

    private func difference(_ rows: [ReviewLine]) -> some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(rows) { row in
                    let added = row.before == nil, deleted = row.after == nil
                    let color = added ? Palette.green : deleted ? Palette.red : Palette.muted
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.compact) {
                        Text(row.before.map(String.init) ?? "").frame(width: 42, alignment: .trailing)
                        Text(row.after.map(String.init) ?? "").frame(width: 42, alignment: .trailing)
                        Text(added ? "+" : deleted ? "−" : " ")
                        Text(verbatim: row.text.replacingOccurrences(of: "\r", with: "␍")).foregroundStyle(Palette.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }.padding(.vertical, 3).foregroundStyle(color)
                        .background(color.opacity(added || deleted ? 0.13 : 0))
                }
            }.font(.codeText).textSelection(.enabled)
        }
    }
}
