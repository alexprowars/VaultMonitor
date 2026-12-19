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
                    .buttonStyle(.plain)
            }
        }.padding(.horizontal, 11).frame(height: 32).panel(Palette.panel, radius: 9)
    }
}
