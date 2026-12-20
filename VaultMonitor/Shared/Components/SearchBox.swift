import SwiftUI

struct SearchBox: View {
    @Binding var query: String
    let hint: String
    var body: some View {
        HStack {
            Image(systemName: "magnifyingglass").foregroundStyle(Palette.muted)
            TextField(hint, text: $query).textFieldStyle(.plain)
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.muted) }
                    .buttonStyle(.plain).accessibilityLabel(tr("Clear search"))
            }
        }.padding(.horizontal, Spacing.row).frame(height: LayoutMetrics.buttonHeight).toolbarSurface()
    }
}
