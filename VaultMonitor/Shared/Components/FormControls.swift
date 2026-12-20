import SwiftUI

struct Glyph: View {
    let name: String
    var color = Palette.accent
    var size: CGFloat = 38
    var body: some View {
        Image(systemName: name).font(.system(size: size * 0.46, weight: .medium))
            .foregroundStyle(color).frame(width: size, height: size)
            .background(color.opacity(0.11), in: RoundedRectangle(cornerRadius: size * 0.28))
    }
}

struct SectionLabel: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View {
        Text(title.uppercased()).font(.system(size: 10, weight: .bold)).tracking(1.3).foregroundStyle(Palette.muted)
    }
}

struct Field<Content: View>: View {
    let label: String
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(label).font(.controlLabel).foregroundStyle(Palette.muted)
            content()
        }
    }
}
