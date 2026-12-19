import SwiftUI

struct RecordList<Row: Identifiable, Content: View>: View {
    let rows: [Row]
    let error: String?
    let loading: Bool
    @ViewBuilder let content: (Row) -> Content

    var body: some View {
        VStack(spacing: 0) {
            if let error { PanelMessage(message: error, failed: true) }
            else if rows.isEmpty {
                if loading { ProgressView().controlSize(.small) }
                else { PanelMessage(message: tr("No entries")) }
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(rows) { row in
                            VStack(spacing: 0) {
                                content(row)
                                Palette.grid.frame(height: 0.7)
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .panel().clipShape(RoundedRectangle(cornerRadius: 12))
    }
}
