import SwiftUI

struct SearchBox: View {
    @Binding var query: String
    let hint: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: Spacing.compact) {
            Image(systemName: "magnifyingglass").font(.smallSymbol).foregroundStyle(Palette.muted).accessibilityHidden(true)
            TextField(hint, text: $query).textFieldStyle(.plain)
                .font(.panelText).accessibilityLabel(hint).focused($focused)
            if !query.isEmpty {
                IconButton("xmark.circle.fill", tr("Clear search"), size: LayoutMetrics.rowActionSize) {
                    query = ""
                    focused = true
                }
            }
        }
        .padding(.leading, Spacing.row).padding(.trailing, query.isEmpty ? Spacing.row : Spacing.tight)
        .frame(height: LayoutMetrics.toolbarItemHeight).toolbarSurface()
        .overlay {
            Capsule().strokeBorder(focused ? Palette.accent : Palette.border, lineWidth: focused ? 2 : 1)
                .allowsHitTesting(false)
        }
    }
}
