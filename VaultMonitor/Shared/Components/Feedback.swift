import SwiftUI

struct Notice: View {
    let text: String
    var body: some View {
        HStack(alignment: .top, spacing: Spacing.control) {
            Image(systemName: "exclamationmark.triangle")
            Text(text).font(.callout).textSelection(.enabled).lineLimit(6).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }.foregroundStyle(Palette.amber).padding(13).panel(Palette.amber.opacity(0.065), radius: 10)
    }
}

struct StatusDot: View {
    var color: Color
    var body: some View {
        Circle().fill(color).frame(width: 9, height: 9)
    }
}

struct EmptyMessage: View {
    let icon, title, detail: String
    var body: some View {
        VStack(spacing: Spacing.row) {
            Glyph(name: icon, size: 50)
            Text(title).font(.title3.bold())
            Text(detail).foregroundStyle(Palette.muted).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 400)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).padding(Spacing.sheet)
    }
}
